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
    if ($args.Count -ne 4 -or $args[0] -ne '-s' -or $args[1] -ne 'OfflineTest' -or $args[2] -ne 'shell') {throw 'Unexpected arguments'}
    $q=$args[3]
    if ($q -match '\b(su|put|delete|enable|disable-user|force-stop|install|uninstall|reboot|keyevent|float_super_drag_total_switch)\b') {throw 'Unexpected state change or drag access'}
    if ($variant -eq 'offline' -and $q -match '^dumpsys soundtrigger_middleware') {
        $global:LASTEXITCODE=1
        return 'adb.exe: device offline'
    }
    switch -Regex ($q) {
        '^id -u$' { if ($variant -eq 'root') {return '0'}; return '2000' }
        '^am get-current-user$' {if ($variant -eq 'guest') {return '12'}; return '0'}
        '^getprop ro.product.model$' {if ($variant -eq 'otherPhone') {return 'other'}; return 'NX809J'}
        '^getprop ro.vendor.mifavor.custom$' {if ($variant -eq 'ea') {return 'abroad'}; return 'home'}
        '^getprop ro.build.version.sdk$' {
            if ($variant -eq 'newBuildOldSdk') {return '36'}
            if ($newFirmware -or $variant -eq 'oldBuildNewSdk') {return '37'}
            return '36'
        }
        '^getprop ro.build.version.incremental$' {
            if ($variant -eq 'ota') {return 'changed'}
            if ($newFirmware) {return '20261215.171119'}
            return '20261020.085611'
        }
        '^dumpsys package com.google.*grep' {
            $app=if (($newFirmware -and $variant -ne 'newBuildOldApp') -or $variant -eq 'oldBuildNewApp') {'17.88.13.ve.arm64'} else {'17.86.10.ve.arm64'}
            $pkgFlags=if ($unmounted) {'[ HAS_CODE ]'} else {'[ SYSTEM UPDATED_SYSTEM_APP ]'}
            return @("versionName=$app","pkgFlags=$pkgFlags")
        }
        '^pm list packages --user 0 -e com\.zte\.aiassistant$' {
            if ($variant -eq 'magicOff') {return 'package:com.zte.aiassistant.overlay.redmagic'}
            return @('package:com.zte.aiassistant.overlay.redmagic','package:com.zte.aiassistant')
        }
        '^pm list packages --user 0 -3 ' {if ($unmounted) {return "package:$g"}; return ''}
        '^pm list packages --user 0 -s ' {if ($unmounted) {return ''}; return "package:$g"}
        '^cmd role get-role-holders ' {if ($variant -eq 'otherRole') {return 'other.package'}; return $g}
        '^settings --user 0 get secure assistant$' {if ($variant -eq 'otherAssistant') {return 'other.package/.Voice'}; return $v}
        '^settings --user 0 get secure voice_interaction_service$' {
            if ($noSelection) {return ''}
            if ($variant -eq 'removed') {return 'null'}
            if ($variant -eq 'otherService') {return 'other.package/.Voice'}
            return $v
        }
        '^dumpsys voiceinteraction ' {
            if ($noSelection -or $variant -in 'inactive','removed','otherService') { return '(No active implementation)' }
            if ($variant -eq 'rebound') {return @("mComponent=$v",'mBound=true mService=android.service.voice','Hotword detection service=com.google.android.apps.gsa.hotword.hotworddetectionservice.GsaHotwordDetectionService','No Hotword detection connection')}
            $sw=if ($variant -eq 'sleep') {'false'} else {'true'}
            if ($variant -eq 'unknown') { return @("mComponent=$v",'mBound=true mService=android.service.voice','NewDetectorField=unknown') }
            $det=if ($variant -eq 'supported') {'trusted_hotword_dsp'} else {'trusted_hotword_software'}
            return @("mComponent=$v",'mBound=true mService=android.service.voice','bound for HotwordDetectionService=true',"DetectorType=$det","mPerformingSoftwareHotwordDetection=$sw")
        }
        '^pm has-feature android.hardware.ram.normal$' {return 'true'}
        '^pm has-feature (cn\.google\.services|com\.google\.android\.feature\.services_updater)$' {
            if ($unmounted) {return 'true'}
            $global:LASTEXITCODE=1
            return 'false'
        }
        '^pm has-feature ' { $global:LASTEXITCODE=1; return 'false' }
        '^pm path --user 0 ' { return ,("package:/data/app/test.apk"+[Environment]::NewLine)*4 }
        '^dumpsys package check-permission ' {
            if ($variant -eq 'denied' -and $q -match 'CAPTURE_AUDIO_HOTWORD') {return '-1'}
            if ($unmounted -and $q -notmatch 'RECORD_AUDIO') {return '-1'}
            return '0'
        }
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
$cases='awake','sleep','unknown','supported','inactive','denied','ota','root','legacy','offline',
    'android17','afterOta','rebound','oldBuildNewApp','newBuildOldApp','newBuildOldSdk','oldBuildNewSdk',
    'ea','otherPhone','guest','magicOff','otherAssistant','otherService','otherRole','removed'
foreach ($variant in $cases) {
    $newFirmware=$variant -in 'android17','afterOta','rebound','newBuildOldApp','newBuildOldSdk','ea',
        'magicOff','otherAssistant','otherService','otherRole','removed'
    $unmounted=$variant -in 'afterOta','rebound'
    $noSelection=$variant -in 'afterOta','otherAssistant','otherRole'
    try {
        $output=& $run -Device OfflineTest -Hardware:($variant -ne 'legacy') -AsJson | ConvertFrom-Json
    } catch {
        if ($variant -in 'root','otherPhone','guest' -and $_.Exception.Message -match 'unprivileged') {continue}
        if ($variant -eq 'offline' -and $_.Exception.Message -match 'Read failed \(1\).*soundtrigger_middleware') {continue}
        throw
    }
    if ($output.features.'cn.google.services' -ne $unmounted -or $output.features.'com.google.android.feature.services_updater' -ne $unmounted -or
        $output.googleUserApp -ne $unmounted -or $output.googleSystemApp -eq $unmounted -or $output.updatedSystemApp -eq $unmounted -or
        $output.activeUserApkCount -ne 4 -or $output.magicAssistantEnabled -ne ($variant -ne 'magicOff')) {throw "Base checks failed for $variant"}
    $unrecognized=$variant -in 'ota','oldBuildNewApp','newBuildOldApp','oldBuildNewSdk','newBuildOldSdk','ea'
    if ($output.matchedAuditVersion -eq $unrecognized -or ($output.diagnosis -match 'Version changed') -ne $unrecognized) {throw "Unexpected version match for $variant"}
    if (($output.diagnosis -match 'voice interaction service is empty and inactive') -ne ($variant -in 'afterOta','removed')) {throw "Wrong binding report for $variant"}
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
        'android17' {$output.sdk -ceq '37' -and $output.googleApp -ceq '17.88.13.ve.arm64' -and $output.domesticFirmware -and $output.googleVoiceServiceBound -and $output.googleHotwordServiceBound -and $output.softwareHotwordDetectionActive}
        'afterOta' {$output.googleAssistantRole -and $output.selectedGoogleAssistant -and $output.voiceServiceSelectionEmpty -and !$output.selectedGoogleVoiceService -and !$output.googleVoiceServiceBound -and $null -eq $output.googleHotwordServiceBound -and $output.diagnosis -match 'CAPTURE_AUDIO_HOTWORD denied'}
        'rebound' {$output.googleVoiceServiceBound -and $output.declaredGoogleHotwordService -and $false -eq $output.googleHotwordServiceBound -and $null -eq $output.softwareHotwordDetectionActive -and $output.diagnosis -match 'CAPTURE_AUDIO_HOTWORD denied'}
        'oldBuildNewApp' {!$output.matchedAuditVersion}
        'newBuildOldApp' {!$output.matchedAuditVersion}
        'newBuildOldSdk' {!$output.matchedAuditVersion}
        'oldBuildNewSdk' {!$output.matchedAuditVersion}
        'ea' {!$output.domesticFirmware}
        'otherPhone' {$false}
        'guest' {$false}
        'magicOff' {!$output.magicAssistantEnabled}
        'otherAssistant' {!$output.selectedGoogleAssistant -and $output.voiceServiceSelectionEmpty}
        'otherRole' {!$output.googleAssistantRole -and $output.voiceServiceSelectionEmpty}
        'otherService' {!$output.selectedGoogleVoiceService -and !$output.voiceServiceSelectionEmpty}
        'removed' {$output.voiceServiceSelectionEmpty -and !$output.googleVoiceServiceBound}
        'root' {$false}
        'legacy' {$output.PSObject.Properties.Name -notcontains 'hardware'}
    }
    if (!$ok) {throw "Failure in $variant"}
}
"PASS $($cases.Count) offline diagnostic scenarios"
