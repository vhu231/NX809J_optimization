#requires -Version 7.2
<#
.SYNOPSIS
  Status only by default. Supply -Disable to request KernelSU disable only for
  the two supported modules. Never reboots, flashes, deletes, or enables anything.
  Does not depend on PackageManager or ActivityManager being up.
#>
[CmdletBinding()]
param([string]$Device, [switch]$Disable)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3
$adb = (Get-Command adb -CommandType Application | Select-Object -First 1).Source
$rows = @(& $adb devices -l)
if ($LASTEXITCODE -ne 0) { throw 'Cannot query ADB devices.' }
$available = @($rows | Where-Object { $_ -match '^\S+\s+device(\s|$)' })
if (!$Device) {
    $matching = @($available | Where-Object { $_ -match '\bmodel:NX809J\b' })
    if ($matching.Count -ne 1) { throw 'Connect exactly one authorized NX809J, or select an authorized device using -Device.' }
    $Device = ($matching[0] -split '\s+')[0]
}
if ($Device -notmatch '^[A-Za-z0-9:._\[\]-]+$' -or
    @($available | Where-Object { ($_ -split '\s+')[0] -ceq $Device }).Count -ne 1) {
    throw 'The selected device is not online and authorized.'
}
function Invoke-RescueAdbShell([string]$RemoteCommand) {
    $lines = @(& $adb -s $Device shell $RemoteCommand)
    if ($LASTEXITCODE -ne 0) {
        $status = $LASTEXITCODE
        $partial = @($lines | Where-Object { $_ -cmatch '^(rm_gsa_voice|rm_cngms_nx809j) (ABSENT|DISABLED|PENDING|NO_DISABLE_MARKER|NOT_CONFIRMED)$' })
        if ($partial.Count) { Write-Warning ('Partial results: ' + ($partial -join ', ')) }
        throw "ADB operation failed ($status). Check both module statuses before rebooting."
    }
    return ($lines -join [Environment]::NewLine).Trim()
}
# The model name alone does not distinguish CN and EA. Check the exact API / build
# pair before requesting root and once again inside the privileged command.
$guard = '[ "$(getprop ro.product.model)" = NX809J ] && [ "$(getprop ro.vendor.mifavor.custom)" = home ] || exit 30; ' +
    'case "$(getprop ro.build.version.sdk):$(getprop ro.build.version.incremental)" in 36:20261020.085611|37:20261215.171119) ;; *) exit 30 ;; esac; '
if ((Invoke-RescueAdbShell ($guard + 'id -u')) -ne '2000') { throw 'Need Android ADB shell on NX809J.' }
$mode = if ($Disable) { 'disable' } else { 'read' }
# Only fixed commands and identifiers go into this string. No device input
# is interpreted as shell code. Check BOTH module identities before any change.
$code = @'
[ "$(id -u)" = 0 ] || exit 31
[ -x /data/adb/ksud ] && [ -d /data/adb/modules ] || exit 32
for id in rm_gsa_voice rm_cngms_nx809j; do
    dir=/data/adb/modules/$id
    up=/data/adb/modules_update/$id
    [ ! -L "$dir" ] && [ ! -L "$up" ] || exit 33
    if [ ! -d "$dir" ] && [ -d "$up" ]; then exit 34; fi
    for p in "$dir" "$up"; do
        if [ -e "$p" ]; then
            [ -f "$p/module.prop" ] && [ ! -L "$p/module.prop" ] &&
                [ "$(grep -c "^id=" "$p/module.prop")" = 1 ] &&
                grep -Fxq "id=$id" "$p/module.prop" || exit 35
        fi
    done
done
failed=0
for id in rm_gsa_voice rm_cngms_nx809j; do
    dir=/data/adb/modules/$id
    if [ ! -d "$dir" ]; then
        echo "$id ABSENT"
        continue
    fi
    if [ "$mode" = disable ] && [ ! -f "$dir/disable" ]; then
        /data/adb/ksud module disable "$id" || failed=1
    fi
    if [ -f "$dir/disable" ]; then
        echo "$id DISABLED"
    elif [ "$mode" = disable ]; then
        echo "$id NOT_CONFIRMED"
        failed=1
    elif [ -f "$dir/update" ]; then
        echo "$id PENDING"
    else
        echo "$id NO_DISABLE_MARKER"
    fi
done
exit "$failed"
'@
$code = $code.Replace("`r", '')
if ($code.Contains("'")) { throw 'Unexpected quoting in recovery script.' }
$remote = $guard + "su -c 'mode=$mode`n$guard`n$code'"
Write-Host "NX809J CN | mode=$mode | no reboot"
$result = Invoke-RescueAdbShell $remote
foreach ($id in @('rm_gsa_voice','rm_cngms_nx809j')) {
    $entries = @($result -split '\r?\n' | Where-Object { $_ -cmatch "^$id " })
    $allowed = if ($Disable) { 'DISABLED|ABSENT' } else { 'DISABLED|ABSENT|PENDING|NO_DISABLE_MARKER' }
    if ($entries.Count -ne 1 -or $entries[0] -cnotmatch "^$id ($allowed)$") {
        throw "Cannot verify $id. No reboot was requested."
    }
    Write-Output $entries[0]
}
if ($Disable) {
    Write-Output 'Both modules are disabled or absent. Perform a full restart manually when ready.'
}
