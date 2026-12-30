#requires -Version 7.2
<#
.SYNOPSIS
  Read-only checks for Hey Google on RedMagic NX809J. No voice data or app content.
.DESCRIPTION
  ADB shell only. No app launch, simulated inputs, recordings or settings changes.
  No need to pass a serial if just one NX809J is connected. Use -Device to select it.
  -Hardware also queries the public Qualcomm module properties, wakefulness,
  detector type and keyphrase enrollment availability. No models are extracted.
  The eligibility checks were reviewed on the Android 16 and 17 builds below.
#>
[CmdletBinding()]
param([string] $Device, [switch] $AsJson, [switch] $Hardware)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3
$adbPath=(Get-Command adb -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
if (!$Device) {
    $targets=@(& $adbPath devices -l | Where-Object {$_ -match '^\S+\s+device\s+.*\bmodel:NX809J\b'} | ForEach-Object {($_ -split '\s+')[0]})
    if ($targets.Count -ne 1) { throw 'Connect one NX809J or specify -Device explicitly.' }
    $Device=$targets[0]
}
if ($Device -notmatch '^[a-zA-Z0-9_.:\[\]-]+$') {throw 'Unexpected device identifier format.'}
function Read-HeyGoogleStatus([string]$Query) {
    # Decide what the exit code means here, including when the caller has enabled
    # PSNativeCommandUseErrorActionPreference. The assignment stays in function scope.
    $PSNativeCommandUseErrorActionPreference=$false
    $reply=& $adbPath -s $Device shell $Query 2>&1
    $status=$LASTEXITCODE
    $text=($reply -join [Environment]::NewLine).Trim()
    # pm has-feature returns exit 1 for a valid negative result.
    if ($status -eq 1 -and $Query -in @('pm has-feature android.hardware.ram.normal','pm has-feature android.hardware.ram.low',
        'pm has-feature cn.google.services','pm has-feature com.google.android.feature.services_updater') -and $text -ceq 'false') {
        return 'false'
    }
    if ($status -ne 0) {throw "Read failed ($status) for $Query. Check the ADB connection."}
    return $text
}
function Confirm-TargetPhone {
    if ((Read-HeyGoogleStatus 'getprop ro.product.model') -ne 'NX809J' -or
        (Read-HeyGoogleStatus 'id -u') -ne '2000' -or
        (Read-HeyGoogleStatus 'am get-current-user') -ne '0') {
        throw 'Designed for NX809J, user 0, unprivileged ADB shell only.'
    }
}
Confirm-TargetPhone
$bundle='com.google.android.googlequicksearchbox'
$voice="$bundle/com.google.android.voiceinteraction.GsaVoiceInteractionService"
$build=Read-HeyGoogleStatus 'getprop ro.build.version.incremental'
$sdk=Read-HeyGoogleStatus 'getprop ro.build.version.sdk'
$domestic=(Read-HeyGoogleStatus 'getprop ro.vendor.mifavor.custom') -ceq 'home'
$packageFields=(Read-HeyGoogleStatus "dumpsys package $bundle | grep -E '^    (versionName|pkgFlags)='") -split '\r?\n' |
    ForEach-Object { $_.Trim() }
$version=($packageFields | Where-Object { $_ -match '^versionName=' } | Select-Object -First 1) -replace '^versionName=',''
if ($version -notmatch '^\d[0-9A-Za-z._+-]+$') {throw 'Google app not found or version unavailable.'}
$userApp=(Read-HeyGoogleStatus "pm list packages --user 0 -3 $bundle") -eq "package:$bundle"
$systemApp=(Read-HeyGoogleStatus "pm list packages --user 0 -s $bundle") -eq "package:$bundle"
$role=(Read-HeyGoogleStatus 'cmd role get-role-holders --user 0 android.app.role.ASSISTANT') -eq $bundle
$assistant=(Read-HeyGoogleStatus 'settings --user 0 get secure assistant') -ceq $voice
$selection=Read-HeyGoogleStatus 'settings --user 0 get secure voice_interaction_service'
$selected=$selection -ceq $voice
$empty=$selection -cin @('','null')
$magic=(Read-HeyGoogleStatus 'pm list packages --user 0 -e com.zte.aiassistant') -cmatch '(?m)^package:com\.zte\.aiassistant\r?$'
$service=Read-HeyGoogleStatus 'dumpsys voiceinteraction | grep -E "mComponent=|mBound=.*mService=|Hotword detection service=|No Hotword detection connection|No active implementation|bound for HotwordDetectionService=|mPerformingSoftwareHotwordDetection="'
$normal=Read-HeyGoogleStatus 'pm has-feature android.hardware.ram.normal'
$low=Read-HeyGoogleStatus 'pm has-feature android.hardware.ram.low'
$features=[ordered]@{}
foreach ($key in @('cn.google.services','com.google.android.feature.services_updater')) {
    $actual=Read-HeyGoogleStatus "pm has-feature $key"
    if ($actual -notin @('true','false')) { throw "Unexpected feature result for $key." }
    $features[$key]=($actual -eq 'true')
}
$flags=$packageFields | Where-Object { $_ -match '^pkgFlags=' } | Select-Object -First 1
$paths=Read-HeyGoogleStatus "pm path --user 0 $bundle | grep -E '^package:/'"
$gsaService=$service.Contains("mComponent=$voice")
$hotwordBound=$null
$software=$null
if ($gsaService -and $service -match 'bound for HotwordDetectionService=(true|false)') {
    $hotwordBound=($Matches[1] -eq 'true')
} elseif ($gsaService -and $service.Contains('No Hotword detection connection')) {
    $hotwordBound=$false
}
if ($gsaService -and $service -match 'mPerformingSoftwareHotwordDetection=(true|false)') {
    $software=($Matches[1] -eq 'true')
}
$checks=[ordered]@{}
foreach ($name in @('RECORD_AUDIO','CAPTURE_AUDIO_HOTWORD','MANAGE_HOTWORD_DETECTION','MANAGE_VOICE_KEYPHRASES','MANAGE_SOUND_TRIGGER','SOUND_TRIGGER_RUN_IN_BATTERY_SAVER','WRITE_SETTINGS')) {
    $value=Read-HeyGoogleStatus "dumpsys package check-permission android.permission.$name $bundle 0"
    if ($value -notin @('0','-1')) { throw "Permission result unknown for $name. No changes made." }
    $checks[$name]=if ($value -eq '0') {'GRANTED'} else {'DENIED'}
}
$record=[ordered]@{
    model='NX809J'
    build=$build
    sdk=$sdk
    domesticFirmware=$domestic
    googleApp=$version
    matchedAuditVersion=($domestic -and (
        ($sdk -ceq '36' -and $build -ceq '20261020.085611' -and $version -ceq '17.86.10.ve.arm64') -or
        ($sdk -ceq '37' -and $build -ceq '20261215.171119' -and $version -ceq '17.88.13.ve.arm64')
    ))
    googleUserApp=$userApp
    googleSystemApp=$systemApp
    updatedSystemApp=($flags -match '\bUPDATED_SYSTEM_APP\b')
    activeUserApkCount=([regex]::Matches($paths,'(?m)^package:/data/app/')).Count
    googleAssistantRole=$role
    selectedGoogleAssistant=$assistant
    voiceServiceSelectionEmpty=$empty
    selectedGoogleVoiceService=$selected
    googleVoiceServiceBound=($gsaService -and $service.Contains('mBound=true mService=android.'))
    magicAssistantEnabled=$magic
    declaredGoogleHotwordService=($service -match 'Hotword detection service=com[.]google[.].*GsaHotwordDetectionService')
    googleHotwordServiceBound=$hotwordBound
    softwareHotwordDetectionActive=$software
    features=$features
    ramNormal=$normal
    ramLow=$low
    permissions=$checks
}
if ($Hardware) {
    # Allow changes in the dump format or missing services without reporting them
    # as an empty model architecture or zero matching enrollment components.
    $wake=Read-HeyGoogleStatus 'dumpsys power | grep -E "^  mWakefulness=" | head -1'
    $props=Read-HeyGoogleStatus 'dumpsys soundtrigger_middleware | grep -i "^Properties{implementor: QUALCOMM" | head -1'
    $enroll=Read-HeyGoogleStatus 'cmd package query-services --brief --user 0 --query-flags 65536 -a com.android.intent.action.MANAGE_VOICE_KEYPHRASES'
    $detail=[ordered]@{
        wakefulness=$null
        qualcommModuleVersion=$null
        supportedModelArch=$null
        enrollmentServiceCandidates=$null
        googleReportedNoEnrollmentApp=$null
        googleDetectorTypes=$null
    }
    if ($wake -match '^mWakefulness=(\w+)$') { $detail.wakefulness=$Matches[1] }
    if ($props -match '\bversion:\s*(\d+),') { $detail.qualcommModuleVersion=[int]$Matches[1] }
    if ($props -match 'supportedModelArch: (.*?), maxSoundModels:') {
        $detail.supportedModelArch=$Matches[1].Trim()
    }
    if ($enroll -ceq 'No services found') {
        $detail.enrollmentServiceCandidates=0
    } elseif ($enroll -match '^(\d+) services? found:') {
        $detail.enrollmentServiceCandidates=[int]$Matches[1]
    }
    if ($record.googleVoiceServiceBound) {
        $types=Read-HeyGoogleStatus 'dumpsys voiceinteraction | grep -E "mComponent=|DetectorType=" | head -16'
        if ($types.Contains("mComponent=$voice") -and $types -match '\bDetectorType=[a-zA-Z0-9_]+') {
            $detail.googleDetectorTypes=@([regex]::Matches($types,'\bDetectorType=([a-zA-Z0-9_]+)') |
                ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        }
        $errorSummary=Read-HeyGoogleStatus "dumpsys activity service $voice | grep -F 'KeyphraseEnrollmentInfo [' | grep -Fo 'No enrollment applications found' | head -1"
        if ($errorSummary -ceq 'No enrollment applications found') {
            $detail.googleReportedNoEnrollmentApp=$true
        }
    }
    $record['hardware']=$detail
}
if (!$record.matchedAuditVersion) {
    $result='Version changed or region not recognized. Reporting observations only. Recheck the eligibility logic.'
} elseif ($low -eq 'true') {
    $result='Low-RAM device flag fails the Google hotword device check.'
} elseif ($normal -ne 'true' -or $low -ne 'false') {
    $result='RAM class could not be confirmed. The permission results are independent.'
} elseif ($checks.CAPTURE_AUDIO_HOTWORD -eq 'DENIED') {
    $result='Google hotword device check fails. CAPTURE_AUDIO_HOTWORD denied.'
} elseif (!$record.googleVoiceServiceBound) {
    $result='The hotword device checks pass. No active Google voice binding was confirmed.'
} elseif ($hotwordBound -and $software) {
    $result='Hotword service bound and software detection active at this instant. Voice activation and Wallet status require separate checks.'
} else {
    $result='The low-RAM and hotword-permission checks pass. Software detection is not confirmed active at this instant.'
}
if ($role -and $assistant -and $empty -and $service.Contains('No active implementation')) {
    $result+=' Google remains selected as assistant but the voice interaction service is empty and inactive.'
}
Confirm-TargetPhone
$record['diagnosis']=$result
if ($AsJson) {
    $record | ConvertTo-Json -Depth 4
} else {
    [pscustomobject]$record | Format-List -Property * -ExcludeProperty permissions
    foreach ($p in $checks.GetEnumerator()) { Write-Output ("{0,-28} {1}" -f $p.Key,$p.Value) }
}
