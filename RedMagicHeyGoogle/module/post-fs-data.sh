#!/system/bin/sh
# Only the early KernelSU boot stage may touch the live mount namespace.
cd "${0%/*}" || exit 0
D="$(pwd -P)"
[ "$D" = /data/adb/modules/rm_gsa_voice ] || exit 0
[ ! -e "$D/remove" ] && [ ! -e "$D/disable" ] || exit 0
[ "$KSU_LATE_LOAD" != 1 ] || exit 0
[ "$(/system/bin/getprop sys.boot_completed)" != 1 ] || exit 0
[ "$(/system/bin/getprop init.svc.zygote)" != running ] || exit 0
umask 077
if [ -e "$D/pending" ]; then
    echo 'previous_boot_incomplete' > "$D/last-stage"
    : > "$D/disable" && /data/adb/ksu/bin/busybox rm -f "$D/pending"
    exit 0
fi
. "$D/pins.sh" || exit 0
. "$D/prepare.sh" || exit 0
isolated_test=0
if ! preflight; then
    echo "skipped_$stage" > "$D/last-stage"
    exit 0
fi
echo 'preflight_ok' > "$D/last-stage" || exit 0
: > "$D/pending" || exit 0
if apply_view; then
    echo 'mounted' > "$D/last-stage"
elif undo_view; then
    echo "reverted_$stage" > "$D/last-stage"
    "$BB" rm -f "$D/pending"
else
    echo "rollback_incomplete_$stage" > "$D/last-stage"
    : > "$D/disable"
fi
exit 0
