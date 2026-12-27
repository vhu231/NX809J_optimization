#!/system/bin/sh
cd "${0%/*}" || exit 0
D="$(pwd -P)"
[ "$D" = /data/adb/modules/rm_cngms_nx809j ] || exit 0
[ ! -e "$D/disable" ] && [ ! -e "$D/remove" ] || exit 0
. "$D/mounts.sh" || exit 0
early_boot || exit 0
umask 077
if [ -e "$D/pending" ]; then
    # No boot-completed callback last time. Skip and disable only our module.
    echo previous_boot_incomplete > "$D/last-stage"
    : > "$D/disable" && "$BB" rm -f "$D/pending"
    exit 0
fi
if ! check_inputs; then
    echo "skipped_$stage" > "$D/last-stage"
    exit 0
fi
echo checked > "$D/last-stage" || exit 0
: > "$D/pending" || exit 0
if mount_pair; then
    echo mounted > "$D/last-stage"
elif rollback_pair; then
    echo "reverted_$stage" > "$D/last-stage"
    "$BB" rm -f "$D/pending"
else
    echo "rollback_incomplete_$stage" > "$D/last-stage"
    : > "$D/disable" && "$BB" rm -f "$D/pending"
fi
exit 0
