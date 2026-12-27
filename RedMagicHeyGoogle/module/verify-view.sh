#!/system/bin/sh
# Never test in the live namespace. The parent confirms its original view separately.
cd "${0%/*}" || exit 10
D="$(pwd -P)"
case "$D" in
    /data/adb/rm_gsa_voice_check_*/module|/data/adb/modules_update/rm_gsa_voice|/data/adb/modules/rm_gsa_voice) ;;
    *) echo 'unknown stage'; exit 11 ;;
esac
BB=/data/adb/ksu/bin/busybox
[ "$(/system/bin/getprop sys.boot_completed)" = 1 ] || exit 12
self=$("$BB" readlink /proc/self/ns/mnt) || exit 13
init=$("$BB" readlink /proc/1/ns/mnt) || exit 14
[ -n "$self" ] && [ -n "$init" ] && [ "$self" != "$init" ] || exit 15
"$BB" awk '$5=="/product" || $5=="/data" || $5 ~ /^\/data\/adb(\/|$)/ {
    if ($7!="-") unsafe++
    if ($5=="/data") data++
    if ($5=="/product") prod++
} END {exit !(prod==1 && data==1 && !unsafe)}' /proc/self/mountinfo || exit 16
. "$D/pins.sh" || exit 17
. "$D/prepare.sh" || exit 18
isolated_test=1
preflight || { echo "failed: $stage"; exit 19; }
echo 'private namespace and preflight OK'
if apply_view; then
    echo 'policy and APK read-only, labels and stock inventory OK'
    undo_view && original_tree || { echo 'unmount or original inventory failed'; exit 20; }
    echo 'original view restored OK'
else
    echo "failed: $stage"
    undo_view || echo 'unmount failed inside private namespace'
    exit 21
fi
