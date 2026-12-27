#requires -Version 7.2
# Offline smoke tests. Never resolves or contacts a real adb executable.
$ErrorActionPreference='Stop'
Set-StrictMode -Version 3
$src=Get-Content -LiteralPath (Join-Path $PSScriptRoot '../tools/Check-HeyGoogle.ps1') -Raw
$cmdLine=@($src -split '\r?\n' | Where-Object { $_.StartsWith('$adbPath=(Get-Command adb ') })
if ($cmdLine.Count -ne 1) { throw 'Expected one ADB resolver.' }
$mock=$src.Replace($cmdLine[0],'$adbPath="Invoke-TestShell"')
$run=[scriptblock]::Create($mock)
$directAdb=$run.Ast.FindAll({param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in ('adb','adb.exe')},$true)
if ($mock.Contains('Get-Command adb') -or $directAdb.Count) { throw 'Test isolation failed.' }
$g='com.google.android.googlequicksearchbox'
$v="$g/com.google.android.voiceinteraction.GsaVoiceInteractionService"
function Invoke-TestShell {
    $global:LASTEXITCODE=0
    if ($args.Count -ne 4 -or $args[1] -ne 'OfflineTest' -or $args[2] -ne 'shell') {throw 'Unexpected arguments'}
    $q=$args[3]
    if ($variant -eq 'offline' -and $q -match '^dumpsys soundtrigger_middleware') {
        $global:LASTEXITCODE=1
        return 'adb.exe: device offline'
    }
    switch -Regex ($q) {
        '^id -u$' { if ($variant -eq 'root') {return '0'}; return '2000' }
        '^am get-current-user$' {return '0'}
        '^getprop ro.product.model$' {return 'NX809J'}
        '^getprop ro.build.version.incremental$' {if ($variant -eq 'ota') {return 'changed'}; return '20261020.085611'}
        '^dumpsys package com.google.*grep' {return @('versionName=17.86.10.ve.arm64','pkgFlags=[ SYSTEM UPDATED_SYSTEM_APP ]')}
        '^pm list packages --user 0 -3 ' {return ''}
        '^pm list packages --user 0 -s ' {return "package:$g"}
        '^cmd role get-role-holders ' {return $g}
        '^settings --user 0 get secure voice_interaction_service$' {return $v}
        '^dumpsys voiceinteraction ' {
            if ($variant -eq 'inactive') { return 'No active implementation' }
            $sw=if ($variant -eq 'sleep') {'false'} else {'true'}
            if ($variant -eq 'unknown') { return @("mComponent=$v",'mBound=true mService=android.service.voice','NewDetectorField=unknown') }
            $det=if ($variant -eq 'supported') {'trusted_hotword_dsp'} else {'trusted_hotword_software'}
            return @("mComponent=$v",'mBound=true mService=android.service.voice','bound for HotwordDetectionService=true',"DetectorType=$det","mPerformingSoftwareHotwordDetection=$sw")
        }
        '^pm has-feature android.hardware.ram.normal$' {return 'true'}
        '^pm has-feature ' { $global:LASTEXITCODE=1; return 'false' }
        '^pm path --user 0 ' { return ,("package:/data/app/test.apk"+[Environment]::NewLine)*4 }
        '^dumpsys package check-permission ' {if ($variant -eq 'denied' -and $q -match 'CAPTURE_AUDIO_HOTWORD') {return '-1'}; return '0'}
        '^dumpsys power ' {if ($variant -eq 'sleep') {return '  mWakefulness=Dozing'}; return '  mWakefulness=Awake'}
        '^dumpsys soundtrigger_middleware ' {
            if ($variant -eq 'unknown') {return ''}
            $arch=if ($variant -eq 'supported') {'42, test-hardware'} else {''}
            return "Properties{implementor: QUALCOMM Technologies, Inc, description: Sound Trigger HAL, version: 42, uuid: test, supportedModelArch: $arch, maxSoundModels: 8}"
        }
        '^cmd package query-services --brief --user 0 --query-flags 65536 -a com.android.intent.action.MANAGE_VOICE_KEYPHRASES$' {
            if ($variant -eq 'unknown') {return 'format changed'}
            if ($variant -eq 'supported') {return '1 service found:'}
            return 'No services found'
        }
        '^dumpsys activity service com.google.' {
            if ($variant -eq 'inactive') { throw 'Service is inactive' }
            if ($variant -in 'unknown','supported') {return ''}
            return 'No enrollment applications found'
        }
        default {throw "Unsupported operation $q"}
    }
}
foreach ($variant in 'awake','sleep','unknown','supported','inactive','denied','ota','root','legacy','offline') {
    try {
        $output=& $run -Device OfflineTest -Hardware:($variant -ne 'legacy') -AsJson | ConvertFrom-Json
    } catch {
        if ($variant -eq 'root' -and $_.Exception.Message -match 'unprivileged') {continue}
        if ($variant -eq 'offline' -and $_.Exception.Message -match 'Read failed \(1\).*soundtrigger_middleware') {continue}
        throw
    }
    if ($output.features.'cn.google.services' -or $output.features.'com.google.android.feature.services_updater' -or $output.activeUserApkCount -ne 4) {throw 'Base checks failed'}
    $hw=if ($variant -ne 'legacy') {$output.hardware}
    $ok=switch($variant){
        'awake' {$hw.wakefulness -eq 'Awake' -and $hw.qualcommModuleVersion -eq 42 -and $null -ne $hw.supportedModelArch -and $hw.supportedModelArch -ceq '' -and $hw.enrollmentServiceCandidates -eq 0 -and $hw.googleReportedNoEnrollmentApp -and $hw.googleDetectorTypes -contains 'trusted_hotword_software'}
        'sleep' {$hw.wakefulness -eq 'Dozing' -and $output.softwareHotwordDetectionActive -eq $false}
        'unknown' {$null -eq $hw.qualcommModuleVersion -and $null -eq $hw.supportedModelArch -and $null -eq $hw.enrollmentServiceCandidates -and $null -eq $hw.googleReportedNoEnrollmentApp -and $null -eq $hw.googleDetectorTypes}
        'supported' {$hw.supportedModelArch -eq '42, test-hardware' -and $hw.enrollmentServiceCandidates -eq 1 -and $hw.googleDetectorTypes -contains 'trusted_hotword_dsp'}
        'inactive' {$null -eq $hw.googleReportedNoEnrollmentApp -and $null -eq $hw.googleDetectorTypes}
        'offline' {$false}
        'denied' {$output.diagnosis -match 'CAPTURE_AUDIO_HOTWORD denied'}
        'ota' {!$output.matchedAuditVersion -and $output.diagnosis -match 'Version changed'}
        'root' {$false}
        'legacy' {$output.PSObject.Properties.Name -notcontains 'hardware'}
    }
    if (!$ok) {throw "Failure in $variant"}
}
'PASS 10 offline diagnostic scenarios'
