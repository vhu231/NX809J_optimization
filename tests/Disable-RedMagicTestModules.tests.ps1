#requires -Version 7.2
# This test only runs an in-memory copy pointed at a mock shell.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3
$source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../tools/Disable-RedMagicTestModules.ps1') -Raw
$resolve = @($source -split '\r?\n' | Where-Object { $_.StartsWith('$adb = (Get-Command adb ') })
if ($resolve.Count -ne 1) { throw 'Missing ADB resolver.' }
$mock = $source.Replace($resolve[0], '$adb = "Invoke-RescueTestShell"')
$code = [scriptblock]::Create($mock)
$commands = $code.Ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in ('adb','adb.exe','su','ksud')
},$true)
if ($commands.Count -ne 0 -or $mock.Contains('Get-Command adb')) { throw 'Test isolation failed.' }

function Invoke-RescueTestShell {
    $global:LASTEXITCODE = 0
    if (($args -join ' ') -ceq 'devices -l') {
        'List of devices attached'
        'Spare device model:other'
        'Lost offline model:NX809J'
        'NotReady unauthorized model:NX809J'
        if ($scenario -ne 'offline') { 'TestPhone device product:NX809J model:NX809J' }
        if ($scenario -in ('ambiguous', 'choose')) { 'TestSecond device model:NX809J' }
        return
    }
    if ($args.Count -ne 4 -or $args[0] -ne '-s' -or $args[1] -ne 'TestPhone' -or $args[2] -ne 'shell') {
        throw 'Incorrect device or operation.'
    }
    $remote = $args[3]
    # Match the exact shell guard that will be evaluated twice, including the guard
    # inside su. The mock only accepts the two intended CN firmware combinations.
    $guard='[ "$(getprop ro.product.model)" = NX809J ] && [ "$(getprop ro.vendor.mifavor.custom)" = home ] || exit 30; ' +
        'case "$(getprop ro.build.version.sdk):$(getprop ro.build.version.incremental)" in 36:20261020.085611|37:20261215.171119) ;; *) exit 30 ;; esac; '
    if (!$remote.StartsWith($guard)) {throw 'Missing exact device and firmware check.'}
    if ($remote.EndsWith('id -u')) {
        if ($remote -cne ($guard+'id -u')) {throw 'Unexpected preflight.'}
        $allowedPairs=([regex]::Match($remote,' in ([\d.:|]+)\) ;;').Groups[1].Value -split '\|')
        if ($model -cne 'NX809J' -or $region -cne 'home' -or $apiBuild -cnotin $allowedPairs) {
            $global:LASTEXITCODE = 30
            return
        }
        if ($scenario -eq 'wrongUser') { return '0' }
        return '2000'
    }
    $state.calls++
    if (!$remote.StartsWith($guard+"su -c 'mode=$expectedMode"+"`n"+$guard) -or
        !$remote.Contains('if [ "$mode" = disable ] && [ ! -f "$dir/disable" ]; then') -or
        !$remote.Contains('/data/adb/ksud module disable "$id"') -or
        [regex]::Matches($remote,'for id in rm_gsa_voice rm_cngms_nx809j; do').Count -ne 2 -or
        $remote -match '\b(reboot|rm|mount|umount|flash|enable|settings|pm|am|install|uninstall)\b|com\.zte\.aiassistant|float_super_drag_total_switch') {
        throw 'Unexpected privileged command.'
    }
    switch ($scenario) {
        'badMetadata' { $global:LASTEXITCODE = 35; return }
        'changedAfterPreflight' { $global:LASTEXITCODE = 30; return }
        'read' { return @('rm_gsa_voice NO_DISABLE_MARKER','rm_cngms_nx809j PENDING') }
        'android17Read' { return @('rm_gsa_voice NO_DISABLE_MARKER','rm_cngms_nx809j PENDING') }
        'absent' { return @('rm_gsa_voice ABSENT','rm_cngms_nx809j ABSENT') }
        'truncated' { return 'rm_gsa_voice DISABLED' }
        'ambiguousState' { return @('rm_gsa_voice NO_DISABLE_MARKER','rm_gsa_voice DISABLED','rm_cngms_nx809j DISABLED') }
        'unconfirmed' { return @('rm_gsa_voice DISABLED','rm_cngms_nx809j NOT_CONFIRMED') }
        'partial' {
            $global:LASTEXITCODE = 1
            return @('rm_gsa_voice DISABLED','rm_cngms_nx809j NOT_CONFIRMED','UNEXPECTED_STDOUT')
        }
        default { return @('UNEXPECTED_STDOUT','rm_gsa_voice DISABLED','rm_cngms_nx809j DISABLED') }
    }
}

$cases = [ordered]@{
    read=''; choose=''; absent=''; disable=''
    offline='Connect exactly one'; ambiguous='Connect exactly one'
    unauthorized='not online and authorized'; malformed='not online and authorized'
    mismatch='failed \(30\)'; wrongUser='Need Android ADB shell'
    badMetadata='failed \(35\)'; truncated='Cannot verify'; ambiguousState='Cannot verify'
    unconfirmed='Cannot verify'; partial='failed \(1\)'
    android17Read=''; android17Disable=''
    oldSdkNewBuild='failed \(30\)'; newSdkOldBuild='failed \(30\)'
    differentRegion='failed \(30\)'; differentModel='failed \(30\)'; truncatedBuild='failed \(30\)'
    changedAfterPreflight='failed \(30\)'
}
foreach ($scenario in $cases.Keys) {
    $state = @{calls=0}
    $arguments = @{}
    $expectedMode = 'read'
    $model=if ($scenario -eq 'differentModel') {'OTHER'} else {'NX809J'}
    $region=if ($scenario -eq 'differentRegion') {'abroad'} else {'home'}
    $apiBuild=switch ($scenario) {
        'mismatch' {'37:20261215.171120'}
        'oldSdkNewBuild' {'36:20261215.171119'}
        'newSdkOldBuild' {'37:20261020.085611'}
        'truncatedBuild' {'37:20261215'}
        default { if ($scenario -in 'android17Read','android17Disable','changedAfterPreflight','differentModel','differentRegion') {'37:20261215.171119'} else {'36:20261020.085611'} }
    }
    if ($scenario -in ('disable','absent','badMetadata','unconfirmed','partial','mismatch','wrongUser','ambiguousState',
        'android17Disable','oldSdkNewBuild','newSdkOldBuild','differentRegion','differentModel','truncatedBuild','changedAfterPreflight')) {
        $arguments.Disable = $true
        $expectedMode = 'disable'
    }
    if ($scenario -eq 'choose') { $arguments.Device = 'TestPhone' }
    if ($scenario -eq 'unauthorized') { $arguments.Device = 'NotReady' }
    if ($scenario -eq 'malformed') { $arguments.Device = 'bad;device' }
    $lines = @()
    $warnings = @()
    $caught = ''
    try {
        $lines = @(& $code @arguments -WarningVariable warnings -WarningAction SilentlyContinue 6>$null)
    } catch {
        $caught = $_.Exception.Message
    }
    if ($cases[$scenario]) {
        if ($caught -notmatch $cases[$scenario]) { throw "Unexpected outcome in $scenario. $caught" }
    } elseif ($caught -or $lines.Count -lt 2 -or ($lines -join ' ') -match 'UNEXPECTED_STDOUT') {
        throw "Unexpected output in $scenario. $caught"
    }
    if ($scenario -eq 'partial' -and (($warnings -join ' ') -notmatch 'rm_gsa_voice DISABLED' -or
        ($warnings -join ' ') -match 'UNEXPECTED_STDOUT')) { throw 'Missing or unfiltered partial status.' }
    $expectedCalls = if ($scenario -in ('offline','ambiguous','unauthorized','malformed','mismatch','wrongUser',
        'oldSdkNewBuild','newSdkOldBuild','differentRegion','differentModel','truncatedBuild')) {0} else {1}
    if ($state.calls -ne $expectedCalls) { throw "Unexpected number of privileged command attempts in $scenario." }
}
"PASS $($cases.Count) offline recovery scenarios"
