#!/system/bin/sh
# Sourced only by the installer and the module's early boot script.
BB=/data/adb/ksu/bin/busybox
SYS=/system/etc/permissions/services.cn.google.xml
VND=/vendor/etc/permissions/cn.google.services.xml
SYS_FILE=services.cn.google.xml
VND_FILE=cn.google.services.xml
SYS_CTX=u:object_r:system_file:s0
VND_CTX=u:object_r:vendor_configs_file:s0
ORIGINAL=2fb97a36831b8d03c598e5f4e7851942b859acab616a5c5afa0ee336ce6f04e6
REPLACEMENT=c86bc59e61a82fa972c79ad290b65b4bcf0a29911e9294da5131ba78e0830621
T="$D/scratch"
scratch_mounted=0
sys_mounted=0
vnd_mounted=0
stage=init

early_boot() {
    [ "$KSU_LATE_LOAD" != 1 ] &&
    [ "$(/system/bin/getprop sys.boot_completed)" != 1 ] &&
    [ "$(/system/bin/getprop init.svc.zygote)" != running ] &&
    [ "$(/system/bin/getprop init.svc.zygote_secondary)" != running ]
}
digest_ok() {
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    sum=$("$BB" sha256sum "$1") || return 1
    [ "$sum" = "$2  $1" ]
}
file_ok() {
    digest_ok "$1" "$2" &&
    [ "$(/system/bin/stat -c '%a:%u:%g:%C' "$1")" = "644:0:0:$3" ]
}
not_mounted() {
    "$BB" awk -v file="$1" '$5==file {n++} END {exit (n!=0)}' /proc/self/mountinfo
}
readonly_tmpfs() {
    "$BB" awk -v file="$1" '$5==file && $6 ~ /^ro(,|$)/ && / - tmpfs / {n++}
        END {exit !(n==1)}' /proc/self/mountinfo
}
stock_pair() {
    not_mounted "$SYS" && not_mounted "$VND" &&
    file_ok "$SYS" "$ORIGINAL" "$SYS_CTX" &&
    file_ok "$VND" "$ORIGINAL" "$VND_CTX"
}
supported_firmware() {
    # These exact SDK/build pairs share the same two reviewed XML files.
    case "$(/system/bin/getprop ro.build.version.sdk):$(/system/bin/getprop ro.build.version.incremental)" in
        36:20261020.085611|37:20261215.171119) return 0 ;;
        *) return 1 ;;
    esac
}
check_inputs() {
    stage=firmware
    [ -x "$BB" ] && [ "$("$BB" id -u)" = 0 ] &&
    [ "$(/system/bin/getprop ro.product.model)" = NX809J ] &&
    supported_firmware &&
    [ "$(/system/bin/getprop ro.vendor.mifavor.custom)" = home ] &&
    [ "$(/system/bin/getprop ro.control_privapp_permissions)" = enforce ] &&
    [ "$(/system/bin/getenforce)" = Enforcing ] || return 1
    stage=conflict
    for previous in /data/adb/modules/com.fei_ke.unlockcngms /data/adb/modules_update/com.fei_ke.unlockcngms; do
        [ ! -e "$previous" ] || [ -e "$previous/disable" ] || return 1
    done
    stage=stock
    [ "$("$BB" readlink -f "$SYS")" = "$SYS" ] &&
    [ "$("$BB" readlink -f "$VND")" = "$VND" ] && stock_pair || return 1
    stage=payload
    [ -d "$D/payload" ] && [ ! -L "$D/payload" ] &&
    digest_ok "$D/payload/$SYS_FILE" "$REPLACEMENT" &&
    digest_ok "$D/payload/$VND_FILE" "$REPLACEMENT"
}
prepare_scratch() {
    stage=scratch
    if [ ! -e "$T" ]; then
        "$BB" mkdir -m 0700 "$T" || return 1
    fi
    [ -d "$T" ] && [ ! -L "$T" ] && not_mounted "$T" &&
    [ -z "$("$BB" ls -1A "$T")" ] || return 1
    # Only a private module directory gets a new filesystem. Never remount a
    # phone partition. Both file binds inherit read-only from the same tmpfs.
    /system/bin/mount -t tmpfs -o size=64k,mode=0700,nosuid,nodev,noexec tmpfs "$T" || return 1
    scratch_mounted=1
    stage=labels
    "$BB" cp "$D/payload/$SYS_FILE" "$T/$SYS_FILE" &&
    "$BB" cp "$D/payload/$VND_FILE" "$T/$VND_FILE" &&
    "$BB" chmod 0644 "$T/$SYS_FILE" "$T/$VND_FILE" &&
    /system/bin/chcon "$SYS_CTX" "$T/$SYS_FILE" &&
    /system/bin/chcon "$VND_CTX" "$T/$VND_FILE" &&
    file_ok "$T/$SYS_FILE" "$REPLACEMENT" "$SYS_CTX" &&
    file_ok "$T/$VND_FILE" "$REPLACEMENT" "$VND_CTX" || return 1
    stage=read_only
    "$BB" mount -o remount,ro,nosuid,nodev,noexec none "$T" && readonly_tmpfs "$T"
}
drop_scratch() {
    if [ "$scratch_mounted" = 1 ]; then
        /system/bin/umount "$T" || return 1
        scratch_mounted=0
    fi
}
mount_pair() {
    prepare_scratch || return 1
    stage=timing
    early_boot && stock_pair || return 1
    stage=system
    /system/bin/mount -o bind "$T/$SYS_FILE" "$SYS" || return 1
    sys_mounted=1
    readonly_tmpfs "$SYS" && file_ok "$SYS" "$REPLACEMENT" "$SYS_CTX" || return 1
    stage=vendor
    early_boot && not_mounted "$VND" &&
    /system/bin/mount -o bind "$T/$VND_FILE" "$VND" || return 1
    vnd_mounted=1
    stage=verify
    drop_scratch && readonly_tmpfs "$SYS" && readonly_tmpfs "$VND" &&
    file_ok "$SYS" "$REPLACEMENT" "$SYS_CTX" &&
    file_ok "$VND" "$REPLACEMENT" "$VND_CTX"
}
rollback_pair() {
    # Remove only successful binds from this attempt, in reverse order.
    failed=0
    if [ "$vnd_mounted" = 1 ]; then
        /system/bin/umount "$VND" || failed=1
    fi
    if [ "$sys_mounted" = 1 ]; then
        /system/bin/umount "$SYS" || failed=1
    fi
    drop_scratch || failed=1
    [ "$failed" = 0 ] && stock_pair
}
