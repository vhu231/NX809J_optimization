#requires -Version 7.2
<#
Manual recovery for a specific observed boot state. No daemon, no root, no
package changes. Leave any other default assistant or voice service untouched.
#>
[CmdletBinding()]
param([string]$Device)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0

if (!$Device) {
    $items = @(adb devices -l | ForEach-Object {
        if ($_ -match '^(\S+)\s+device\s+.*\bmodel:NX809J\b') { $Matches[1] }
    })
    if ($items.Count -ne 1) {
        throw '需要且仅需要一台在线的 NX809J。如有多台，请用 -Device 指定 ADB 地址。'
    }
    $Device = $items[0]
}

function Read-Phone([string]$Command) {
    $PSNativeCommandUseErrorActionPreference = $false
    $lines = & adb -s $Device shell $Command 2>&1
    $result = ($lines -join [Environment]::NewLine).Trim()
    if ($LASTEXITCODE -ne 0 -or $result -match 'SecurityException|Permission denied|Error while accessing|Failed to set') {
        throw "设备命令失败，$result"
    }
    return $result
}

$google = 'com.google.android.googlequicksearchbox'
$voice = "$google/com.google.android.voiceinteraction.GsaVoiceInteractionService"
$firmware = @{'20261020.085611'='36';'20261215.171119'='37'}
$build = Read-Phone 'getprop ro.build.version.incremental'
function Get-GoogleBindingState {
    $state = Read-Phone 'dumpsys voiceinteraction | grep -E "mComponent=|mBound=.*mService=|No active implementation" | head -n 6'
    if ($state -cmatch ('mComponent=' + [regex]::Escape($voice) + '(?=\s|$)')) {
        if ($state.Contains('mBound=true mService=android.')) { return 'Bound' }
        if ($state -cmatch 'mBound=false|mBound=true mService=null') { return 'Unbound' }
    } elseif ($state.Contains('No active implementation') -and $state -notmatch 'mComponent=|mBound=') {
        return 'Empty'
    }
    return 'Unknown'
}
function Confirm-GoogleChoice {
    if ((Read-Phone 'id -u') -ne '2000' -or
        (Read-Phone 'getprop ro.product.model') -cne 'NX809J' -or
        (Read-Phone 'getprop ro.vendor.mifavor.custom') -cne 'home' -or
        !$firmware.ContainsKey($build) -or
        (Read-Phone 'getprop ro.build.version.incremental') -cne $build -or
        (Read-Phone 'getprop ro.build.version.sdk') -cne $firmware[$build] -or
        (Read-Phone 'am get-current-user') -ne '0' -or
        (Read-Phone 'getprop sys.boot_completed') -ne '1' -or
        (Read-Phone 'am get-started-user-state 0') -cne 'RUNNING_UNLOCKED' -or
        (Read-Phone 'settings --user 0 get secure user_setup_complete') -ne '1' -or
        (Read-Phone 'settings get global device_provisioned') -ne '1') {
        throw '仅适用于国行 NX809J 11.5.16（API 36）或 12.0.18（API 37），请首次解锁主用户后使用普通 ADB shell。'
    }
    if ((Read-Phone 'cmd role get-role-holders --user 0 android.app.role.ASSISTANT') -cne $google -or
        (Read-Phone 'settings --user 0 get secure assistant') -cne $voice) {
        throw '默认助理已变化。保留当前选择，不写设置。'
    }
}

Confirm-GoogleChoice
$current = Read-Phone 'settings --user 0 get secure voice_interaction_service'
if ($current -ceq $voice -and (Get-GoogleBindingState) -eq 'Bound') {
    Write-Host 'Google 语音服务已绑定，无需修改。'
    return
}
if ($current -cnotin @('','null')) { throw '语音服务字段非空，不覆盖现有组件。' }
if ($current -ceq 'null' -and (Read-Phone "settings --user 0 list secure | grep '^voice_interaction_service=' | head -n 1")) {
    throw '语音服务字段存在非空值，保留现有设置。'
}
$available = Read-Phone "cmd package query-services --brief --user 0 -a android.service.voice.VoiceInteractionService -p $google"
if ($voice -cnotin ($available -split '\s+')) { throw 'Google 语音交互服务不可用，未修改。' }
if ((Get-GoogleBindingState) -ne 'Empty') {
    throw '当前服务状态与已知故障不一致，未修改。'
}
Confirm-GoogleChoice
if ((Read-Phone 'settings --user 0 get secure voice_interaction_service') -cne $current) {
    throw '检查过程中服务状态已改变，未修改。'
}
$null = Read-Phone "settings --user 0 put secure voice_interaction_service $voice"
for ($n=0; $n -lt 12; $n++) {
    Start-Sleep -Milliseconds 400
    if ((Read-Phone 'settings --user 0 get secure voice_interaction_service') -cne $voice) {
        throw '服务字段已被另行修改，保留新的选择。'
    }
    if ((Get-GoogleBindingState) -eq 'Bound') {
        Write-Host '已恢复 Google 语音服务绑定。请在解锁后长按电源键验证 Gemini 浮窗。'
        return
    }
}
# The user may have switched assistants while the service was connecting.
# Revert only a confirmed failure of this write, never another component.
Confirm-GoogleChoice
$state = Get-GoogleBindingState
if ((Read-Phone 'settings --user 0 get secure voice_interaction_service') -cne $voice) {
    throw '服务字段已被另行修改，保留新的选择。'
}
if ($state -eq 'Bound') {
    Write-Host '已确认 Google 语音服务绑定。'
    return
}
if ($state -notin @('Unbound','Empty')) {
    throw '无法确认当前服务状态，未再次写入。请检查 Google 应用和系统绑定。'
}
if ($current -ceq 'null') {
    $null = Read-Phone 'settings --user 0 delete secure voice_interaction_service'
} else {
    $null = Read-Phone "settings --user 0 put secure voice_interaction_service ''"
}
if ((Read-Phone 'settings --user 0 get secure voice_interaction_service') -cne $current) {
    throw '语音服务未绑定，原值回读未通过。请检查连接及当前设置。'
}
throw 'Google 语音服务未能绑定，已恢复本次修改前的语音服务原值。'
