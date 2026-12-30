#requires -Version 7.2
# Isolated transport double. No physical device is ever selected.
$ErrorActionPreference='Stop'
Set-StrictMode -Version 3.0
$mockGemini = @{
    choice='com.google.android.googlequicksearchbox'
    service='com.google.android.googlequicksearchbox/com.google.android.voiceinteraction.GsaVoiceInteractionService'
    count=0
}

function Start-Sleep([int]$Milliseconds) {
    if ($Milliseconds -ne 400) { throw 'Unexpected delay' }
    $mockGemini.polls++
}

function adb {
    $global:LASTEXITCODE=0
    $case=$mockGemini.test
    if (($args -join ' ') -eq 'devices -l') {
        'unrelated device product:other model:other'
        '<FAKE> device product:NX809J model:NX809J device:NX809J'
        if ($case -eq 'multiple') { '<FAKE2> device product:NX809J model:NX809J device:NX809J' }
        return
    }
    if ($args.Count -ne 4 -or $args[0] -ne '-s' -or $args[1] -ne '<FAKE>' -or $args[2] -ne 'shell') {
        throw 'Wrong serial'
    }
    $written = $mockGemini.writes -gt 0
    switch -Regex ($args[3]) {
        '^id -u$' { if ($case -eq 'root') { return '0' }; return '2000' }
        '^getprop ro.product.model$' { if ($case -eq 'model') { return 'NX000J' }; return 'NX809J' }
        '^am get-current-user$' { if ($case -eq 'profile') { return '10' }; return '0' }
        '^getprop ro.build.version.incremental$' {
            if ($case -eq 'unknown' -or ($written -and $case -eq 'changed-build')) { return '20261020.085612' }
            return $mockGemini.build
        }
        '^getprop ro.build.version.sdk$' {
            if ($case -eq 'crossed') { return $(if ($mockGemini.sdk -eq '36') { '37' } else { '36' }) }
            return $mockGemini.sdk
        }
        '^getprop ro.vendor.mifavor.custom$' { if ($case -eq 'region') { return 'abroad' }; return 'home' }
        '^getprop sys.boot_completed$' { if ($case -eq 'boot') { return '0' }; return '1' }
        '^am get-started-user-state 0$' { if ($case -eq 'locked') { return 'RUNNING_LOCKED' }; return 'RUNNING_UNLOCKED' }
        '^settings --user 0 get secure user_setup_complete$' { if ($case -eq 'setup') { return '0' }; return '1' }
        '^settings get global device_provisioned$' { if ($case -eq 'unprovisioned') { return '0' }; return '1' }
        '^cmd role get-role-holders --user 0 android.app.role.ASSISTANT$' {
            if ($case -eq 'other' -or ($written -and $case -eq 'changed-role')) { return 'another.assistant' }
            return $mockGemini.choice
        }
        '^settings --user 0 get secure assistant$' {
            if ($case -eq 'different-assistant' -or ($written -and $case -eq 'changed-assistant')) { return 'example/Another' }
            return $mockGemini.service
        }
        '^settings --user 0 get secure voice_interaction_service$' {
            if ($case -eq 'changed-service' -and $written) { $mockGemini.value='example/Another' }
            if ($case -eq 'offline' -and $written) { $global:LASTEXITCODE=1; return 'device offline' }
            return $mockGemini.value
        }
        "^settings --user 0 list secure \| grep '\^voice_interaction_service=' \| head -n 1$" {
            if ($case -eq 'literal-null') { return 'voice_interaction_service=null' }
            return ''
        }
        '^cmd package query-services' {
            if ($case -eq 'missing') { return '' }
            if ($case -eq 'similar') { return "$($mockGemini.service)Other" }
            if ($case -eq 'before-write') { $mockGemini.value='example/Another' }
            return "    $($mockGemini.service)"
        }
        '^dumpsys voiceinteraction' {
            $bound="mComponent=$($mockGemini.service) mBound=true mService=android.service.voice.IVoiceInteractionService"
            if ($case -eq 'active') { return $bound }
            if ($mockGemini.value -eq $mockGemini.service) {
                if ($case -in 'empty','null','bound' -or ($case -eq 'late' -and $mockGemini.polls -ge 8)) {
                    return $bound
                }
                if ($case -eq 'unknown-state') { return 'Unreadable status' }
                if ($case -eq 'other-active') { return 'mComponent=example/Another mBound=true mService=android.service.voice.Other' }
                if ($case -eq 'no-implementation') { return '(No active implementation)' }
                return "mComponent=$($mockGemini.service) mBound=false mService=null"
            }
            return '(No active implementation)'
        }
        '^settings --user 0 put secure voice_interaction_service ' {
            if ($args[3] -ceq "settings --user 0 put secure voice_interaction_service $($mockGemini.service)") {
                if ($case -eq 'rejected') { $global:LASTEXITCODE=1; return 'Permission denied' }
                $mockGemini.value=$mockGemini.service
                $mockGemini.writes++
                return
            }
            if ($args[3] -cne "settings --user 0 put secure voice_interaction_service ''") {
                throw 'Wrong component'
            }
            $mockGemini.rollbacks++
            if ($case -ne 'rollback-failed') { $mockGemini.value='' }
            return
        }
        '^settings --user 0 delete secure voice_interaction_service$' {
            $mockGemini.value='null'
            $mockGemini.rollbacks++
            return
        }
        default { throw "Unexpected command $($args[3])" }
    }
}

$scenarios = @(
    'empty','null','bound','late','foreign','other','missing','multiple','similar',
    'different-assistant','literal-null','active','before-write','rejected',
    'root','model','region','profile','boot','locked','setup','unprovisioned','unknown','crossed',
    'empty-timeout','null-timeout','no-implementation','rollback-failed',
    'changed-role','changed-assistant','changed-service','changed-build','unknown-state','other-active','offline'
)
foreach ($sdk in '36','37') {
    $mockGemini.sdk=$sdk
    $mockGemini.build=if ($sdk -eq '36') { '20261020.085611' } else { '20261215.171119' }
    foreach ($scenario in $scenarios) {
        $mockGemini.test=$scenario
        $mockGemini.writes=0
        $mockGemini.rollbacks=0
        $mockGemini.polls=0
        $mockGemini.value=switch ($scenario) {
            'bound' { $mockGemini.service }
            'foreign' { 'example/Another' }
            {$_ -in 'null','null-timeout','literal-null'} { 'null' }
            default { '' }
        }
        $initial = $mockGemini.value
        $context = "SDK $sdk / $scenario"
        $failure = $null
        try { & "$PSScriptRoot\..\tools\repair.ps1" 6>$null } catch {
            $failure=$_.Exception.Message
            if ($failure -match 'Unexpected command|Wrong component|Wrong serial|Unexpected delay') { throw }
        }
        $success = $scenario -in 'empty','null','bound','late'
        if ($success -ne ($null -eq $failure)) { throw "Wrong result $context - $failure" }
        $rollback = $scenario -in 'empty-timeout','null-timeout','no-implementation','rollback-failed'
        $write = $rollback -or $scenario -in 'empty','null','late','changed-role','changed-assistant','changed-service',
            'changed-build','unknown-state','other-active','offline'
        if ($mockGemini.writes -ne [int]$write -or $mockGemini.rollbacks -ne [int]$rollback) {
            throw "Wrong writes $context - $failure"
        }
        $expected = if ($scenario -in 'before-write','changed-service') { 'example/Another' }
                    elseif ($scenario -in 'rollback-failed','bound' -or ($write -and !$rollback)) { $mockGemini.service }
                    else { $initial }
        if ($mockGemini.value -cne $expected) { throw "Wrong final selection $context" }
        if ($scenario -eq 'rollback-failed' -and $failure -notmatch '回读未通过') { throw 'Rollback failure not detected' }
        $mockGemini.count++
    }
}
Write-Host "Recovery tests: $($mockGemini.count) scenarios passed, no device access"
