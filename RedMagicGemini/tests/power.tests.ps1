#requires -Version 7.2
# Isolated transport double. The test serial is intentionally invalid even outside this scope.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
$rmTransport = @{}
$rmTransport.app = Join-Path $PSScriptRoot '..\tools\power.ps1'
$rmTransport.scratch = Join-Path ([IO.Path]::GetTempPath()) ("nx809j-power-test-" + [guid]::NewGuid().ToString('N'))
$rmTransport.files = [System.Collections.Generic.List[string]]::new()
$rmTransport.passed = 0
$rmTransport.google = 'com.google.android.googlequicksearchbox'
$rmTransport.service = "$($rmTransport.google)/com.google.android.voiceinteraction.GsaVoiceInteractionService"

function Reset-TransportFixture {
    $rmTransport.backupFile = Join-Path $rmTransport.scratch ([guid]::NewGuid().ToString('N') + '.json')
    $rmTransport.files.Add($rmTransport.backupFile)
    $rmTransport.store = @{
        power_button_very_long_press='null'
        power_button_long_press='1'
        voice_assistant_powerkey_control_halo='1'
    }
    $rmTransport.uid = '2000'
    $rmTransport.user = '0'
    $rmTransport.model = 'NX809J'
    $rmTransport.build = '20261020.085611'
    $rmTransport.sdk = '36'
    $rmTransport.region = 'home'
    $rmTransport.role = $rmTransport.google
    $rmTransport.shown = 'mShown=true'
    $rmTransport.focus = 'com.google.android.googlequicksearchbox/com.google.android.apps.search.assistant.surfaces.voice.robin.ui.floaty.activity.FloatyActivity'
    $rmTransport.failure = ''
    $rmTransport.writeLog = [System.Collections.Generic.List[string]]::new()
}

function Start-Sleep([int]$Milliseconds) {
    if ($Milliseconds -ne 500) { throw 'Unexpected delay' }
}

function Confirm-Expectation([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
    $rmTransport.passed++
}

function Invoke-PowerFixture([string]$Operation, [bool]$FailureExpected=$false) {
    $failed = $false
    try {
        & $rmTransport.app -Device '<NO-SUCH-DEVICE>' -Action $Operation -Backup $rmTransport.backupFile 6>$null
    } catch {
        if (!$FailureExpected -or $_.Exception.Message -match 'Unexpected transport|Unrecognised command|Wrong settings namespace|Unknown key|Unexpected delay') {
            throw
        }
        $failed = $true
    }
    Confirm-Expectation ($failed -eq $FailureExpected) "Unexpected outcome: $Operation"
}

function adb {
    if ($args.Count -ne 4 -or $args[0] -ne '-s' -or $args[1] -ne '<NO-SUCH-DEVICE>' -or $args[2] -ne 'shell') {
        throw 'Unexpected transport request'
    }
    $global:LASTEXITCODE = 0
    $command = [string]$args[3]
    switch -Regex ($command) {
        '^id -u$' { return $rmTransport.uid }
        '^getprop ro.product.model$' { return $rmTransport.model }
        '^am get-current-user$' { return $rmTransport.user }
        '^getprop ro.build.version.incremental$' { return $rmTransport.build }
        '^getprop ro.build.version.sdk$' { return $rmTransport.sdk }
        '^getprop ro.vendor.mifavor.custom$' { return $rmTransport.region }
        '^pidof com.android.systemui$' { return '3571' }
        '^logcat -b main -d --pid=3571 ' { return '' }
        '^cmd role get-role-holders' {
            if ($rmTransport.failure -eq 'role-race' -and $rmTransport.writeLog.Count -gt 0) { return 'other' }
            return $rmTransport.role
        }
        '^dumpsys voiceinteraction \| grep -F' { return $rmTransport.shown }
        '^dumpsys window \|' { return $rmTransport.focus }
        '^dumpsys voiceinteraction ' { return "mComponent=$($rmTransport.service) mBound=true" }
        '^settings --user 0 get secure (assistant|voice_interaction_service)$' { return $rmTransport.service }
        '^settings (--user 0 get secure user_setup_complete|get global device_provisioned)$' { return '1' }
        '^dumpsys window policy ' {
            if ($rmTransport.failure -eq 'policy') { return 'policy unchanged' }
            if ($rmTransport.failure -eq 'ota') {
                $rmTransport.build = '20261215.171119'
                $rmTransport.sdk = '37'
            }
            return 'mLongPressOnPowerBehavior=LONG_PRESS_POWER_ASSISTANT mVeryLongPressOnPowerBehavior=VERY_LONG_PRESS_POWER_GLOBAL_ACTIONS'
        }
        '^settings( --user 0)? (get|put|delete) (global|system) (\w+)( \d+)?$' {
            $actionName = $Matches[2]
            $keyName = $Matches[4]
            if (!$rmTransport.store.ContainsKey($keyName)) { throw "Unknown key $keyName" }
            if (($keyName -like '*halo') -ne ($Matches[3] -eq 'system' -and $Matches.ContainsKey(1))) {
                throw 'Wrong settings namespace'
            }
            if ($actionName -eq 'get') {
                if ($rmTransport.failure -eq 'race' -and $rmTransport.writeLog.Count -eq 1 -and
                    $keyName -eq 'power_button_long_press') { $rmTransport.store[$keyName] = '2' }
                return $rmTransport.store[$keyName]
            }
            if ($rmTransport.failure -eq $keyName) { throw 'Write rejected' }
            $rmTransport.writeLog.Add($keyName)
            $rmTransport.store[$keyName] = if ($actionName -eq 'delete') { 'null' } else { $Matches[5].Trim() }
            return
        }
        default { throw "Unrecognised command: $command" }
    }
}

function Confirm-OriginalValues {
    Confirm-Expectation ($rmTransport.store.power_button_long_press -eq '1' -and
        $rmTransport.store.power_button_very_long_press -eq 'null' -and
        $rmTransport.store.voice_assistant_powerkey_control_halo -eq '1') 'Original values not restored'
}

function Invoke-PowerTests {
    Reset-TransportFixture
    Invoke-PowerFixture Status
    Confirm-Expectation ($rmTransport.writeLog.Count -eq 0) 'Status must be read-only'
    Invoke-PowerFixture Restore $true
    Invoke-PowerFixture Enable
    Confirm-Expectation (($rmTransport.writeLog -join ',') -eq 'power_button_very_long_press,power_button_long_press,voice_assistant_powerkey_control_halo') 'Write order'
    Confirm-Expectation ($rmTransport.store.power_button_long_press -eq '5' -and $rmTransport.store.power_button_very_long_press -eq '1' -and $rmTransport.store.voice_assistant_powerkey_control_halo -eq '0') 'Power setup'
    Invoke-PowerFixture Enable
    Confirm-Expectation ($rmTransport.writeLog.Count -eq 3) 'Enable not idempotent'
    Invoke-PowerFixture Restore
    Confirm-OriginalValues
    Confirm-Expectation ($rmTransport.writeLog[3] -eq 'voice_assistant_powerkey_control_halo') 'Restore order'
    Invoke-PowerFixture Restore
    Confirm-Expectation ($rmTransport.writeLog.Count -eq 6) 'Restore not idempotent'
    foreach ($fault in @('power_button_very_long_press', 'power_button_long_press','voice_assistant_powerkey_control_halo','policy')) {
        Reset-TransportFixture
        $rmTransport.failure = $fault
        Invoke-PowerFixture Enable $true
        Confirm-OriginalValues
    }
    foreach ($condition in @('root','wrong-role','not-shown','chat-only')) {
        Reset-TransportFixture
        if ($condition -eq 'root') { $rmTransport.uid='0' }
        if ($condition -eq 'wrong-role') { $rmTransport.role='other' }
        if ($condition -eq 'not-shown') { $rmTransport.shown='' }
        if ($condition -eq 'chat-only') { $rmTransport.focus='robin.main.MainActivity' }
        Invoke-PowerFixture Enable $true
        Confirm-Expectation ($rmTransport.writeLog.Count -eq 0) 'Guard failed'
    }
    Reset-TransportFixture
    Invoke-PowerFixture Enable
    $rmTransport.store.power_button_long_press = '0'
    Invoke-PowerFixture Restore $true
    Confirm-Expectation ($rmTransport.store.power_button_long_press -eq '0') 'Independent setting overwritten'

    Reset-TransportFixture
    Invoke-PowerFixture Enable
    $saved = Get-Content -Raw -LiteralPath $rmTransport.backupFile | ConvertFrom-Json -AsHashtable
    $saved.Remove('sdk')
    $saved | ConvertTo-Json | Set-Content -LiteralPath $rmTransport.backupFile
    Invoke-PowerFixture Restore
    Confirm-OriginalValues
    Invoke-PowerFixture Enable
    $legacy = Get-Content -Raw -LiteralPath $rmTransport.backupFile
    $rmTransport.build='20261215.171119'
    $rmTransport.sdk='37'
    $rmTransport.writeLog.Clear()
    Invoke-PowerFixture Status
    Invoke-PowerFixture Restore $true
    Invoke-PowerFixture Enable $true
    Confirm-Expectation ($rmTransport.writeLog.Count -eq 0) 'Cross-firmware backup used'
    Confirm-Expectation ((Get-Content -Raw -LiteralPath $rmTransport.backupFile) -ceq $legacy) 'Legacy backup changed'

    Reset-TransportFixture
    $rmTransport.build='20261215.171119'
    $rmTransport.sdk='37'
    Invoke-PowerFixture Enable
    $saved = Get-Content -Raw -LiteralPath $rmTransport.backupFile | ConvertFrom-Json -AsHashtable
    Confirm-Expectation ($saved.sdk -eq '37' -and $saved.build -eq '20261215.171119') 'Missing backup version'
    $rmTransport.failure='policy'
    Invoke-PowerFixture Enable $true
    Confirm-Expectation ($rmTransport.writeLog.Count -eq 3) 'Failed retry reverted previous changes'
    $rmTransport.failure=''
    Invoke-PowerFixture Restore
    Confirm-OriginalValues
    Invoke-PowerFixture Enable
    $rmTransport.writeLog.Clear()
    $saved.sdk='36'
    $saved | ConvertTo-Json | Set-Content -LiteralPath $rmTransport.backupFile
    Invoke-PowerFixture Restore $true
    Confirm-Expectation ($rmTransport.writeLog.Count -eq 0) 'Wrong backup SDK accepted'
    $saved.sdk='37'
    $saved.values.voice_assistant_powerkey_control_halo=@('1')
    $saved | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $rmTransport.backupFile
    Invoke-PowerFixture Restore $true
    Confirm-Expectation ($rmTransport.writeLog.Count -eq 0) 'Malformed backup caused a partial restore'

    foreach ($bad in @('cross16','cross17','unknown','abroad','other-model','secondary')) {
        Reset-TransportFixture
        Invoke-PowerFixture Enable
        $rmTransport.writeLog.Clear()
        switch ($bad) {
            'cross16' { $rmTransport.sdk='37' }
            'cross17' { $rmTransport.build='20261215.171119' }
            'unknown' { $rmTransport.build='20261215.171120' }
            'abroad' { $rmTransport.region='abroad' }
            'other-model' { $rmTransport.model='NX000J' }
            'secondary' { $rmTransport.user='10' }
        }
        Invoke-PowerFixture Restore $true
        Invoke-PowerFixture Enable $true
        Confirm-Expectation ($rmTransport.writeLog.Count -eq 0) "Wrong target accepted $bad"
    }
    Reset-TransportFixture
    $rmTransport.failure='ota'
    Invoke-PowerFixture Enable $true
    Confirm-Expectation ($rmTransport.writeLog.Count -eq 0) 'Device changed during Enable'
    Reset-TransportFixture
    $rmTransport.failure='role-race'
    Invoke-PowerFixture Enable $true
    Confirm-OriginalValues
    Confirm-Expectation (($rmTransport.writeLog -join ',') -eq 'power_button_very_long_press,power_button_very_long_press') 'Wrong role rollback'
    Reset-TransportFixture
    $rmTransport.failure='race'
    Invoke-PowerFixture Enable $true
    Confirm-Expectation ($rmTransport.store.power_button_long_press -eq '2' -and
        $rmTransport.store.power_button_very_long_press -eq 'null') 'Concurrent change overwritten or rollback missed'
    Reset-TransportFixture
    $rmTransport.store.voice_assistant_powerkey_control_halo='0'
    $rmTransport.store.power_button_long_press='5'
    $rmTransport.store.power_button_very_long_press='1'
    Invoke-PowerFixture Enable
    Confirm-Expectation (!(Test-Path -LiteralPath $rmTransport.backupFile) -and
        $rmTransport.writeLog.Count -eq 0) 'Already configured keys saved as factory values'
    $rmTransport.failure='policy'
    Invoke-PowerFixture Enable $true
    Confirm-Expectation ($rmTransport.writeLog.Count -eq 0) 'Failed policy check changed unrelated keys'
    Write-Host "Power tests: $($rmTransport.passed) checks passed, no device access"
}

try {
    Invoke-PowerTests
} finally {
    foreach ($file in $rmTransport.files) {
        if (Test-Path -LiteralPath $file -PathType Leaf) { [IO.File]::Delete($file) }
    }
    if (Test-Path -LiteralPath $rmTransport.scratch) { [IO.Directory]::Delete($rmTransport.scratch) }
}
