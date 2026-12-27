#!/system/bin/sh
# A successful Android boot is enough to clear the one-boot safety marker.
cd "${0%/*}" || exit 0
D="$(pwd -P)"
[ "$D" = /data/adb/modules/rm_gsa_voice ] || exit 0
[ -f "$D/pending" ] || exit 0
[ ! -e "$D/disable" ] && [ "$(cat "$D/last-stage")" = mounted ] || exit 0
[ "$(/system/bin/getprop sys.boot_completed)" = 1 ] || exit 0
/data/adb/ksu/bin/busybox rm -f "$D/pending" || exit 0
echo 'boot_completed' > "$D/last-stage"
