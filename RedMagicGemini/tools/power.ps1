#requires -Version 7.2
<#
Use an ordinary ADB shell. This script never installs, restarts or enables a module.
Status is read-only. Enable is specific to the reviewed NX809J build. Restore uses
the recorded values, even after a reboot changes the wireless ADB address.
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
    if ($v -notmatch '^(null|[0-9]{1,4})$') { throw "Unexpected setting for $Name" }
    return $v
}

function Set-PowerKey([string]$Name,[string]$Value) {
    if ($Value -notmatch '^(null|[0-9]{1,4})$') { throw 'Invalid backup value' }
    if ((Get-PowerKey $Name) -eq $Value) { return }
    $prefix = Get-KeyPrefix $Name
    $ns = Get-KeyNamespace $Name
    if ($Value -eq 'null') {
        $null = Read-DeviceShell "$prefix delete $ns $Name"
    } else {
        $null = Read-DeviceShell "$prefix put $ns $Name $Value"
    }
    if ((Get-PowerKey $Name) -ne $Value) { throw "Write verification failed for $Name" }
    Write-Host "$Name=$Value"
}

function Restore-PowerKeys($Original) {
    $problems = @()
    $rev = @($keys.Keys)
    [array]::Reverse($rev)
    foreach ($name in $rev) {
        try {
            $live = Get-PowerKey $name
            if ($live -ne $keys[$name] -and $live -ne $Original[$name]) {
                throw "$name changed independently, left untouched"
            }
            Set-PowerKey $name $Original[$name]
        } catch { $problems += $_.Exception.Message }
    }
    if ($problems.Count) { throw ($problems -join [Environment]::NewLine) }
}

function Confirm-CurrentDevice {
    if ((Read-DeviceShell 'id -u') -ne '2000' -or
        (Read-DeviceShell 'getprop ro.product.model') -ne 'NX809J' -or
        (Read-DeviceShell 'am get-current-user') -ne '0') {
        throw 'Requires an ordinary ADB shell, model NX809J, owner user 0.'
    }
}

Confirm-CurrentDevice
$build = Read-DeviceShell 'getprop ro.build.version.incremental'
$current = [ordered]@{}
foreach ($name in $keys.Keys) { $current[$name] = Get-PowerKey $name }
$original = $null
if (Test-Path -LiteralPath $Backup) {
    $saved = Get-Content -Raw -LiteralPath $Backup | ConvertFrom-Json -AsHashtable
    if ($saved.model -ne 'NX809J' -or $saved.user -ne '0' -or $saved.build -ne $build) {
        throw 'This backup belongs to another user or firmware. No settings changed.'
    }
    $original = $saved.values
    foreach ($name in $keys.Keys) {
        if (!$original.Contains($name) -or $original[$name] -notmatch '^(null|[0-9]{1,4})$') {
            throw 'Incomplete backup'
        }
    }
}
if ($Action -eq 'Restore') {
    if (!$original) { throw 'Missing original values. Nothing changed.' }
    Restore-PowerKeys $original
    Write-Host 'Power settings restored and read back. Assistant role left unchanged.'
    return
}

$systemUi = Read-DeviceShell 'pidof com.android.systemui'
if ($systemUi -notmatch '^[0-9]+$') { throw 'Expected one SystemUI process' }
$logs = Read-DeviceShell "logcat -b main -d --pid=$systemUi -s RMGemini:I | tail -n 12"
$role = Read-DeviceShell 'cmd role get-role-holders --user 0 android.app.role.ASSISTANT'
$active = Read-DeviceShell 'dumpsys voiceinteraction | grep -E "mComponent=|mBound=|No active implementation" | head -n 6'
$policy = Read-DeviceShell 'dumpsys window policy | grep -E "mLongPressOnPowerBehavior=|mVeryLongPressOnPowerBehavior="'
Write-Host "NX809J $build, SystemUI PID $systemUi"
Write-Host "Assistant role=$role"
Write-Host $active
Write-Host $policy
Write-Host ($current | ConvertTo-Json -Compress)
if ($logs) { Write-Host $logs }
if ($Action -eq 'Status') { return }

if ($build -ne '20261020.085611' -or (Read-DeviceShell 'getprop ro.vendor.mifavor.custom') -ne 'home') {
    throw 'Power changes only reviewed for RedMagicOS 11.5.16 CN.'
}
if ($role -ne $google -or (Read-DeviceShell 'settings --user 0 get secure assistant') -ne $voice -or
    (Read-DeviceShell 'settings --user 0 get secure voice_interaction_service') -ne $voice -or
    !$active.Contains("mComponent=$voice") -or !$active.Contains('mBound=true')) {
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
    $parent = Split-Path -Parent ([IO.Path]::GetFullPath($Backup))
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    $snapshot = [ordered]@{model='NX809J';user='0';build=$build;values=$original} | ConvertTo-Json
    New-Item -ItemType File -Path $Backup -Value $snapshot -ErrorAction Stop | Out-Null
    Write-Host "Original values saved in $Backup"
}
foreach ($name in $keys.Keys) {
    if ($current[$name] -ne $original[$name] -and $current[$name] -ne $keys[$name]) {
        throw "$name changed independently. No settings changed."
    }
}
Confirm-CurrentDevice
try {
    foreach ($name in $keys.Keys) { Set-PowerKey $name $keys[$name] }
    Start-Sleep -Milliseconds 500
    $policy = Read-DeviceShell 'dumpsys window policy | grep -E "mLongPressOnPowerBehavior=|mVeryLongPressOnPowerBehavior="'
    Write-Host $policy
    if (!$policy.Contains('mLongPressOnPowerBehavior=LONG_PRESS_POWER_ASSISTANT') -and
        !$policy.Contains('mLongPressOnPowerBehavior=LONG_PRESS_POWER_GO_TO_ASSISTANT')) { throw 'Assistant policy not active' }
    if (!$policy.Contains('mVeryLongPressOnPowerBehavior=VERY_LONG_PRESS_POWER_GLOBAL_ACTIONS')) { throw 'Power menu not active' }
} catch {
    $reason = $_.Exception.Message
    Restore-PowerKeys $original
    throw "Power changes reverted: $reason"
}
