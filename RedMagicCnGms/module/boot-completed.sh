#!/system/bin/sh
cd "${0%/*}" || exit 0
D="$(pwd -P)"
[ "$D" = /data/adb/modules/rm_cngms_nx809j ] || exit 0
[ ! -e "$D/disable" ] && [ ! -e "$D/remove" ] && [ -f "$D/pending" ] || exit 0
[ "$(/system/bin/getprop sys.boot_completed)" = 1 ] && [ "$(cat "$D/last-stage")" = mounted ] || exit 0
/data/adb/ksu/bin/busybox rm -f "$D/pending" || exit 0
echo boot_completed > "$D/last-stage"
