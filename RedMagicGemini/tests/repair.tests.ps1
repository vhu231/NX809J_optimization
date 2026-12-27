#requires -Version 7.2
$ErrorActionPreference='Stop'
Set-StrictMode -Version 3.0
$mockGemini = @{
    choice='com.google.android.googlequicksearchbox'
    service='com.google.android.googlequicksearchbox/com.google.android.voiceinteraction.GsaVoiceInteractionService'
    count=0
}

function adb {
    $global:LASTEXITCODE=0
    if (($args -join ' ') -eq 'devices -l') {
        'unrelated device product:other model:other'
        '<FAKE> device product:NX809J model:NX809J device:NX809J'
        if ($mockGemini.test -eq 'multiple') { '<FAKE2> device product:NX809J model:NX809J device:NX809J' }
        return
    }
    if ($args.Count -ne 4 -or $args[1] -ne '<FAKE>' -or $args[2] -ne 'shell') { throw 'Wrong serial' }
    switch -Regex ($args[3]) {
        '^id -u' { return '2000' }
        '^getprop ro.product.model' { return 'NX809J' }
        '^am get-current-user' { return '0' }
        '^getprop ro.build.version.incremental' { return '20261020.085611' }
        '^getprop sys.boot_completed' { return '1' }
        '^cmd role' { if ($mockGemini.test -eq 'other') { return 'another.assistant' }; return $mockGemini.choice }
        '^settings --user 0 get secure assistant' { return $mockGemini.service }
        '^settings --user 0 get secure voice_interaction_service' { return $mockGemini.value }
        '^cmd package query-services' { if ($mockGemini.test -eq 'missing') {return ''}; return $mockGemini.service }
        '^dumpsys voiceinteraction' {
            if ($mockGemini.value -eq $mockGemini.service) { return "mComponent=$($mockGemini.service) mBound=true mService=android.service.voice.IVoiceInteractionService" }
            return '(No active implementation)'
        }
        '^settings --user 0 put secure voice_interaction_service ' {
            if ($args[3] -ne "settings --user 0 put secure voice_interaction_service $($mockGemini.service)") {throw 'Wrong component'}
            $mockGemini.value=$mockGemini.service
            $mockGemini.writes++
            return
        }
        default { throw 'Unexpected command' }
    }
}
foreach ($scenario in 'empty','null','bound','foreign','other','missing','multiple') {
    $mockGemini.test=$scenario
    $mockGemini.writes=0
    $mockGemini.value=switch ($scenario) {
        'bound' { $mockGemini.service }
        'null' { 'null' }
        'foreign' { 'other/VoiceService' }
        default { '' }
    }
    $failed=$false
    try { & "$PSScriptRoot\..\tools\repair.ps1" 6>$null } catch {
        $failed=$true
        if ($scenario -in 'empty','null','bound') { throw }
    }
    if ($failed -ne ($scenario -in 'foreign','other','missing','multiple')) { throw "Wrong result $scenario" }
    if ($mockGemini.writes -ne [int]($scenario -in 'empty','null')) { throw "Unsafe change $scenario" }
    $mockGemini.count++
}
Write-Host "Recovery tests: $($mockGemini.count) scenarios passed, no device access"
