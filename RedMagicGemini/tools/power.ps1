#requires -Version 7.2
<#
Use an ordinary ADB shell. This script never installs, restarts or enables a module.
Status is read-only. Enable and Restore require a reviewed CN build/SDK pair.
Restore accepts a same-build backup even after the wireless ADB address changes.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Device,
    [ValidateSet('Status','Enable','Restore')][string]$Action='Status',
    [string]$Backup = (Join-Path $PSScriptRoot '..\local\power-before.json')
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 3.0
$google='com.google.android.googlequicksearchbox'
$voice="$google/com.google.android.voiceinteraction.GsaVoiceInteractionService"
$keys=[ordered]@{
    'power_button_very_long_press'='1'
    'power_button_long_press'='5'
    'voice_assistant_powerkey_control_halo'='0'
}

function Read-DeviceShell([string]$Command) {
    $PSNativeCommandUseErrorActionPreference = $false
    $lines = & adb -s $Device shell $Command 2>&1
    $output = ($lines -join [Environment]::NewLine).Trim()
    if ($LASTEXITCODE -ne 0 -or $output -match 'SecurityException|Permission denied|Error while accessing|Failed to set') {
        throw "ADB command failed: $output"
    }
    return $output
}

function Get-KeyPrefix([string]$Name) {
    if (!$keys.Contains($Name)) { throw 'Unknown power key' }
    if ($Name -eq 'voice_assistant_powerkey_control_halo') { return 'settings --user 0' }
    return 'settings'
}

function Get-KeyNamespace([string]$Name) {
    if ($Name -eq 'voice_assistant_powerkey_control_halo') { return 'system' }
    return 'global'
}

function Get-PowerKey([string]$Name) {
    $v = Read-DeviceShell "$(Get-KeyPrefix $Name) get $(Get-KeyNamespace $Name) $Name"
    if ($v -cnotmatch '^(null|[0-9]{1,4})\z') { throw "Unexpected setting for $Name" }
    return $v
}

function Set-PowerKey([string]$Name,[string]$Value,[string]$Expected,
                      [System.Collections.Generic.List[string]]$Changes) {
    if ($Value -cnotmatch '^(null|[0-9]{1,4})\z') { throw 'Invalid backup value' }
    Confirm-CurrentDevice
    $live = Get-PowerKey $Name
    if ($live -ceq $Value) { return }
    if ($live -cne $Expected) { throw "$Name changed independently, left untouched" }
    $prefix = Get-KeyPrefix $Name
    $ns = Get-KeyNamespace $Name
    if ($null -ne $Changes) {
        if ((Read-DeviceShell 'cmd role get-role-holders --user 0 android.app.role.ASSISTANT') -cne $google) {
            throw 'Assistant selection changed during power setup'
        }
        $Changes.Add($Name)
    }
    if ($Value -eq 'null') {
        $null = Read-DeviceShell "$prefix delete $ns $Name"
    } else {
        $null = Read-DeviceShell "$prefix put $ns $Name $Value"
    }
    if ((Get-PowerKey $Name) -ne $Value) { throw "Write verification failed for $Name" }
    Write-Host "$Name=$Value"
}

function Restore-PowerKeys($Original,[string[]]$Names) {
    $problems = @()
    [array]::Reverse($Names)
    foreach ($name in $Names) {
        try {
            Set-PowerKey $name $Original[$name] $keys[$name]
        } catch { $problems += $_.Exception.Message }
    }
    if ($problems.Count) { throw ($problems -join [Environment]::NewLine) }
}

function Confirm-CurrentDevice {
    if ((Read-DeviceShell 'id -u') -ne '2000' -or
        (Read-DeviceShell 'getprop ro.product.model') -cne 'NX809J' -or
        (Read-DeviceShell 'am get-current-user') -ne '0') {
        throw 'Requires an ordinary ADB shell, model NX809J, owner user 0.'
    }
    if ($Action -eq 'Status') { return }
    if (!$firmware.ContainsKey($build) -or $firmware[$build] -cne $sdk -or
        (Read-DeviceShell 'getprop ro.vendor.mifavor.custom') -cne 'home' -or
        (Read-DeviceShell 'getprop ro.build.version.incremental') -cne $build -or
        (Read-DeviceShell 'getprop ro.build.version.sdk') -cne $sdk) {
        throw 'Power changes require the matching CN NX809J firmware and SDK (11.5.16 / 36 or 12.0.18 / 37).'
    }
}

$firmware = @{'20261020.085611'='36';'20261215.171119'='37'}
$build = Read-DeviceShell 'getprop ro.build.version.incremental'
$sdk = Read-DeviceShell 'getprop ro.build.version.sdk'
Confirm-CurrentDevice
$current = [ordered]@{}
foreach ($name in $keys.Keys) { $current[$name] = Get-PowerKey $name }
$original = $null
if ($Action -ne 'Status' -and (Test-Path -LiteralPath $Backup)) {
    $saved = Get-Content -Raw -LiteralPath $Backup | ConvertFrom-Json -AsHashtable
    # Legacy backups record only the build. Never apply their values across an OTA.
    if ($saved.model -cne 'NX809J' -or $saved.user -ne '0' -or $saved.build -cne $build -or
        ($saved.Contains('sdk') -and $saved.sdk -cne $sdk)) {
        throw 'This backup belongs to another user or firmware. No settings changed.'
    }
    $original = $saved.values
    foreach ($name in $keys.Keys) {
        if (!$original.Contains($name) -or $original[$name] -is [array] -or
            $original[$name] -cnotmatch '^(null|[0-9]{1,4})\z') {
            throw 'Incomplete backup'
        }
    }
}
if ($Action -eq 'Restore') {
    if (!$original) { throw 'Missing original values. Nothing changed.' }
    Restore-PowerKeys $original @($keys.Keys)
    Write-Host 'Power settings restored and read back. Assistant role left unchanged.'
    return
}

$systemUi = Read-DeviceShell 'pidof com.android.systemui'
if ($systemUi -notmatch '^[0-9]+$') { throw 'Expected one SystemUI process' }
$logs = Read-DeviceShell "logcat -b main -d --pid=$systemUi -s RMGemini:I | tail -n 12"
$role = Read-DeviceShell 'cmd role get-role-holders --user 0 android.app.role.ASSISTANT'
$active = Read-DeviceShell 'dumpsys voiceinteraction | grep -E "mComponent=|mBound=|No active implementation" | head -n 6'
$policy = Read-DeviceShell 'dumpsys window policy | grep -E "mLongPressOnPowerBehavior=|mVeryLongPressOnPowerBehavior="'
Write-Host "NX809J $build, SDK $sdk, SystemUI PID $systemUi"
Write-Host "Assistant role=$role"
Write-Host $active
Write-Host $policy
Write-Host ($current | ConvertTo-Json -Compress)
if ($logs) { Write-Host $logs }
if ($Action -eq 'Status') { return }

if ($role -cne $google -or (Read-DeviceShell 'settings --user 0 get secure assistant') -cne $voice -or
    (Read-DeviceShell 'settings --user 0 get secure voice_interaction_service') -cne $voice -or
    $active -cnotmatch ('mComponent=' + [regex]::Escape($voice) + '(?=\s|$)') -or !$active.Contains('mBound=true')) {
    throw 'Google is not the selected and bound voice service. No settings changed.'
}
# The CN user build can set log.tag=S. A log line also cannot prove that
# SystemUI reached the session after lock-task and launcher override checks.
$shown = Read-DeviceShell 'dumpsys voiceinteraction | grep -F "mShown=true" | head -n 1'
$floaty = Read-DeviceShell 'dumpsys window | grep -F "mCurrentFocus=" | grep -F "com.google.android.googlequicksearchbox/com.google.android.apps.search.assistant.surfaces.voice.robin.ui.floaty.activity.FloatyActivity" | head -n 1'
if (!$shown.Contains('mShown=true') -or !$floaty.Contains('robin.ui.floaty.activity.FloatyActivity')) {
    throw 'First open the Gemini assistant overlay with the system assist key. No settings changed.'
}
if ((Read-DeviceShell 'settings --user 0 get secure user_setup_complete') -ne '1' -or
    (Read-DeviceShell 'settings get global device_provisioned') -ne '1') {
    throw 'Initial setup incomplete'
}
if (!$original) {
    $original = $current
    if (@($keys.Keys | Where-Object { $current[$_] -ne $keys[$_] }).Count -eq 0) {
        Write-Host 'Power keys already configured. Keep the original backup; no new snapshot was created.'
    } else {
        $parent = Split-Path -Parent ([IO.Path]::GetFullPath($Backup))
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
        $snapshot = [ordered]@{model='NX809J';user='0';build=$build;sdk=$sdk;values=$original} | ConvertTo-Json
        New-Item -ItemType File -Path $Backup -Value $snapshot -ErrorAction Stop | Out-Null
        Write-Host "Original values saved in $Backup"
    }
}
foreach ($name in $keys.Keys) {
    if ($current[$name] -ne $original[$name] -and $current[$name] -ne $keys[$name]) {
        throw "$name changed independently. No settings changed."
    }
}
Confirm-CurrentDevice
$attempted = [System.Collections.Generic.List[string]]::new()
try {
    foreach ($name in $keys.Keys) {
        Set-PowerKey $name $keys[$name] $current[$name] $attempted
    }
    Start-Sleep -Milliseconds 500
    $policy = Read-DeviceShell 'dumpsys window policy | grep -E "mLongPressOnPowerBehavior=|mVeryLongPressOnPowerBehavior="'
    Write-Host $policy
    if (!$policy.Contains('mLongPressOnPowerBehavior=LONG_PRESS_POWER_ASSISTANT') -and
        !$policy.Contains('mLongPressOnPowerBehavior=LONG_PRESS_POWER_GO_TO_ASSISTANT')) { throw 'Assistant policy not active' }
    if (!$policy.Contains('mVeryLongPressOnPowerBehavior=VERY_LONG_PRESS_POWER_GLOBAL_ACTIONS')) { throw 'Power menu not active' }
} catch {
    $reason = $_.Exception.Message
    # A retry may start with some keys already configured. Leave those untouched.
    if ($attempted.Count) { Restore-PowerKeys $current $attempted.ToArray() }
    throw "Power setup failed. Any changes from this attempt were reverted. $reason"
}
