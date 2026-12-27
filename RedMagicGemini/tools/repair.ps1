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
    $lines = & adb -s $Device shell $Command 2>&1
    $result = ($lines -join [Environment]::NewLine).Trim()
    if ($LASTEXITCODE -ne 0 -or $result -match 'SecurityException|Permission denied|Error while accessing|Failed to set') {
        throw "设备命令失败，$result"
    }
    return $result
}

$google = 'com.google.android.googlequicksearchbox'
$voice = "$google/com.google.android.voiceinteraction.GsaVoiceInteractionService"
function Test-GoogleBinding {
    $state = Read-Phone 'dumpsys voiceinteraction | grep -E "mComponent=|mBound=.*mService=|No active implementation" | head -n 6'
    return ($state.Contains("mComponent=$voice") -and $state.Contains('mBound=true mService=android.'))
}
function Confirm-GoogleChoice {
    if ((Read-Phone 'id -u') -ne '2000' -or
        (Read-Phone 'getprop ro.product.model') -ne 'NX809J' -or
        (Read-Phone 'getprop ro.build.version.incremental') -ne '20261020.085611' -or
        (Read-Phone 'am get-current-user') -ne '0' -or
        (Read-Phone 'getprop sys.boot_completed') -ne '1') {
        throw '仅适用于已启动的国行 NX809J 11.5.16、主用户和普通 ADB shell。'
    }
    if ((Read-Phone 'cmd role get-role-holders --user 0 android.app.role.ASSISTANT') -ne $google -or
        (Read-Phone 'settings --user 0 get secure assistant') -ne $voice) {
        throw '默认助理已变化。保留当前选择，不写设置。'
    }
}

Confirm-GoogleChoice
$current = Read-Phone 'settings --user 0 get secure voice_interaction_service'
if ($current -eq $voice -and (Test-GoogleBinding)) {
    Write-Host 'Google 语音服务已绑定，无需修改。'
    return
}
if ($current -notin @('','null')) { throw '语音服务字段非空，不覆盖现有组件。' }
$available = Read-Phone "cmd package query-services --brief --user 0 -a android.service.voice.VoiceInteractionService -p $google"
if (!$available.Contains($voice)) { throw 'Google 语音交互服务不可用，未修改。' }
if ((Read-Phone 'dumpsys voiceinteraction | grep -F "No active implementation" | head -n 1') -notmatch 'No active implementation') {
    throw '当前服务状态与已知故障不一致，未修改。'
}
Confirm-GoogleChoice
if ((Read-Phone 'settings --user 0 get secure voice_interaction_service') -ne $current) {
    throw '检查过程中服务状态已改变，未修改。'
}
$null = Read-Phone "settings --user 0 put secure voice_interaction_service $voice"
for ($n=0; $n -lt 6; $n++) {
    Start-Sleep -Milliseconds 400
    if ((Read-Phone 'settings --user 0 get secure voice_interaction_service') -eq $voice -and
        (Test-GoogleBinding)) {
        Write-Host '已恢复 Google 语音服务绑定。请在解锁后长按电源键验证 Gemini 浮窗。'
        return
    }
}
throw '已尝试恢复，但系统还没有确认绑定。按键和默认助理未更改，请先检查 Google 应用状态。'
