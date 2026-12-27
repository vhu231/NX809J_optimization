#!/system/bin/sh
# Sourced by the boot hook and by an isolated, non-persistent rehearsal.
export LC_ALL=C
BB=/data/adb/ksu/bin/busybox
CT=u:object_r:system_file:s0
A=/product/priv-app
P=/product/etc/permissions
X=privapp-permissions-google-product.xml
AV="$D/view/apps"
PV="$D/view/policy"
T="$D/frame"
mounted_apps=0
mounted_policy=0
mounted_velvet=0
mounted_frame=0
mounted_src=0
stage=preflight
early_boot() {
    [ "$KSU_LATE_LOAD" != 1 ] && [ "$(/system/bin/getprop sys.boot_completed)" != 1 ] &&
    [ "$(/system/bin/getprop init.svc.zygote)" != running ]
}
hash_ok() {
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    value=$(/system/bin/sha256sum "$1") || return 1
    [ "$value" = "$2  $1" ]
}
label_ok() {
    [ ! -L "$1" ] && [ "$(/system/bin/stat -c '%a:%u:%g:%C' "$1")" = "$2:0:0:$CT" ]
}
# Count every original application file and directory, including the nested APKs.
original_apps() {
    "$BB" find "$A" | "$BB" grep -vE '^/product/priv-app/Velvet(/|$)' | "$BB" sort | "$BB" sha256sum
}
original_policy() {
    "$BB" sha256sum "$P"/*.xml | "$BB" grep -v '/privapp-permissions-google-product.xml$' | "$BB" sort | "$BB" sha256sum
}
original_tree() {
    [ "$(original_apps)" = "a4c9e0342761c51e88e5a4318480263d107221ef8d1cf27f04d8cbcfc783b09a  -" ] &&
    [ "$(original_policy)" = "d2552656589c040b570dfa08480d94a0fc463840f9a1cd32f5938c90fc7bf62c  -" ] &&
    [ "$("$BB" ls -1A "$P" | "$BB" sort | "$BB" sha256sum)" = "3cf9326aa3e2abfd8dac3550f8ab24d72a8145b2b65b365fa654140c8e2d9c8b  -" ]
}
pristine_mounts() {
    "$BB" awk '$5=="/product" && $6 ~ /^ro(,|$)/ {prod++}
        $5 ~ /^\/product\/(priv-app|etc)(\/|$)/ {nested++}
        END {exit !(prod==1 && !nested)}' /proc/self/mountinfo
}
mounted_ro() {
    "$BB" awk -v p="$1" -v fs="$2" '$5==p && $6 ~ /^ro(,|$)/ && index($0," - " fs " ") {n++}
        END {exit !(n==1)}' /proc/self/mountinfo
}
make_frame() {
    # This phone rejects F2FS with casefold support as an overlay lower layer.
    # Only one XML and empty directories go into tmpfs. Pin the APK read-only
    # through a bind mount before exposing it under the product partition.
    stage=frame
    if [ ! -e "$T" ]; then
        "$BB" mkdir -m 0700 "$T" || return 1
    fi
    [ -d "$T" ] && [ ! -L "$T" ] && [ -z "$("$BB" ls -1A "$T")" ] &&
    "$BB" awk -v t="$T" '$5==t {n++} END {exit(n!=0)}' /proc/self/mountinfo || return 1
    /system/bin/mount -t tmpfs -o nosuid,nodev,size=256k,mode=0755 tmpfs "$T" || return 1
    mounted_frame=1
    "$BB" mkdir -m 0755 "$T/apps" "$T/policy" "$T/bindsrc" "$T/apps/Velvet" &&
    "$BB" cp "$PV/$X" "$T/policy/$X" && "$BB" chmod 0644 "$T/policy/$X" &&
    /system/bin/chcon -R "$CT" "$T" &&
    label_ok "$T/policy/$X" 644 && label_ok "$T/apps" 755 &&
    label_ok "$T/apps/Velvet" 755 || return 1
    stage=readonly_source
    /system/bin/mount -o bind "$AV/Velvet" "$T/bindsrc" || return 1
    mounted_src=1
    "$BB" mount -o remount,bind,ro,nosuid,nodev,noatime none "$T/bindsrc" &&
    "$BB" mount -o remount,ro,nosuid,nodev none "$T" &&
    mounted_ro "$T/bindsrc" f2fs && mounted_ro "$T" tmpfs &&
    hash_ok "$T/policy/$X" "$VOICE_SHA"
}
drop_frame() {
    if [ "$mounted_src" = 1 ]; then
        /system/bin/umount "$T/bindsrc" || return 1
        mounted_src=0
    fi
    if [ "$mounted_frame" = 1 ]; then
        /system/bin/umount "$T" || return 1
        mounted_frame=0
    fi
}
preflight() {
    stage=firmware
    [ "$(/system/bin/id -u)" = 0 ] && [ -x "$BB" ] &&
    [ "$(/system/bin/getprop ro.product.model)" = NX809J ] &&
    [ "$(/system/bin/getprop ro.build.version.incremental)" = 20261020.085611 ] &&
    [ "$(/system/bin/getprop ro.vendor.mifavor.custom)" = home ] &&
    [ "$(/system/bin/getprop ro.control_privapp_permissions)" = enforce ] &&
    [ "$(/system/bin/getenforce)" = Enforcing ] || return 1
    stage=layout
    [ ! -e /data/adb/metamodule ] && [ ! -e "$A/Velvet" ] &&
    [ ! -e /system/priv-app/Velvet ] && [ ! -e /system_ext/priv-app/Velvet ] &&
    pristine_mounts && label_ok "$A" 755 && label_ok "$P" 755 &&
    label_ok "$P/$X" 644 && hash_ok "$P/$X" "$STOCK_SHA" && original_tree || return 1
    stage=module_tree
    [ -d "$D/view" ] && [ ! -L "$D/view" ] &&
    [ "$("$BB" ls -1A "$D/view")" = "$(printf 'apps\npolicy')" ] &&
    [ "$("$BB" ls -1A "$AV")" = Velvet ] &&
    [ "$("$BB" ls -1A "$AV/Velvet")" = Velvet.apk ] &&
    [ "$("$BB" ls -1A "$PV")" = "$X" ] || return 1
    stage=module_labels
    label_ok "$AV" 755 && label_ok "$AV/Velvet" 755 &&
    label_ok "$PV" 755 && label_ok "$AV/Velvet/Velvet.apk" 644 &&
    label_ok "$PV/$X" 644 || return 1
    stage=module_hash
    hash_ok "$PV/$X" "$VOICE_SHA" && hash_ok "$AV/Velvet/Velvet.apk" "$EA_SHA"
}
apply_view() {
    # First constrain the stock policy. Never add the APK on its own.
    make_frame || return 1
    stage=timing
    [ "$isolated_test" = 1 ] || early_boot || return 1
    stage=policy_mount
    /system/bin/mount -o bind "$T/policy/$X" "$P/$X" || return 1
    mounted_policy=1
    stage=policy_verify
    mounted_ro "$P/$X" tmpfs && label_ok "$P" 755 && label_ok "$P/$X" 644 &&
    hash_ok "$P/$X" "$VOICE_SHA" && original_tree || return 1
    stage=timing
    [ "$isolated_test" = 1 ] || early_boot || return 1
    stage=apps_mount
    /system/bin/mount -t overlay -o "ro,lowerdir=$T/apps:$A" overlay "$A" || return 1
    mounted_apps=1
    stage=velvet_mount
    mounted_ro "$A" overlay && label_ok "$A/Velvet" 755 &&
    /system/bin/mount -o bind "$T/bindsrc" "$A/Velvet" || return 1
    mounted_velvet=1
    stage=frame_cleanup
    drop_frame || return 1
    stage=apps_verify
    mounted_ro "$A" overlay && mounted_ro "$A/Velvet" f2fs &&
    label_ok "$A" 755 && label_ok "$A/Velvet" 755 &&
    label_ok "$A/Velvet/Velvet.apk" 644 && hash_ok "$A/Velvet/Velvet.apk" "$EA_SHA" &&
    mounted_ro "$P/$X" tmpfs && hash_ok "$P/$X" "$VOICE_SHA" && original_tree || return 1
    stage=mounted
}
undo_view() {
    if [ "$mounted_velvet" = 1 ]; then
        /system/bin/umount "$A/Velvet" || return 1
        mounted_velvet=0
    fi
    if [ "$mounted_apps" = 1 ]; then
        /system/bin/umount "$A" || return 1
        mounted_apps=0
    fi
    if [ "$mounted_policy" = 1 ]; then
        /system/bin/umount "$P/$X" || return 1
        mounted_policy=0
    fi
    drop_frame && pristine_mounts && [ ! -e "$A/Velvet" ] && hash_ok "$P/$X" "$STOCK_SHA"
}
