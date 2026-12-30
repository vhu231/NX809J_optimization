#!/system/bin/sh
# Stage a local, verified Google base APK. No APK or stock XML ships in this ZIP.
[ "$KSU" = true ] || abort "! KernelSU required"
[ "$BOOTMODE" = true ] || abort "! Install on the running phone through KernelSU"
[ "$KSU_LATE_LOAD" != 1 ] || abort "! Requires early KernelSU boot support"
[ "$(getprop ro.product.model)" = NX809J ] || abort "! Incorrect phone"
[ "$(getprop ro.vendor.mifavor.custom)" = home ] || abort "! CN firmware only"
[ "$(getprop ro.control_privapp_permissions)" = enforce ] || abort "! Unexpected permission policy"
[ "$(getenforce)" = Enforcing ] || abort "! Expected enforcing SELinux"
for target in /product/priv-app/Velvet /system/priv-app/Velvet /system_ext/priv-app/Velvet; do
  [ ! -e "$target" ] && [ ! -L "$target" ] || abort "! Velvet already mounted or installed. Disable the old module and reboot first"
done
[ ! -e /data/adb/metamodule ] && [ ! -L /data/adb/metamodule ] || abort "! Unexpected mount manager"
[ "$(am get-current-user)" = 0 ] || abort "! Must be installed for the owner"
bb=/data/adb/ksu/bin/busybox
[ -x "$bb" ] || abort "! KernelSU utilities missing"
case "$MODPATH" in
  /data/adb/modules_update/rm_gsa_voice) ;;
  *) abort "! Unexpected module path" ;;
esac
[ -d "$MODPATH" ] && [ "$("$bb" readlink -f "$MODPATH")" = "$MODPATH" ] || abort "! Invalid module directory"
[ -f "$MODPATH/skip_mount" ] && [ ! -e "$MODPATH/system" ] || abort "! Invalid module layout"
for script in pins.sh prepare.sh voice-policy.awk post-fs-data.sh boot-completed.sh; do
  [ -f "$MODPATH/$script" ] && [ ! -L "$MODPATH/$script" ] || abort "! Missing stage file $script"
done
. "$MODPATH/pins.sh" || abort "! Cannot read version pins"
select_firmware || abort "! Re-audit this firmware before installing"
check_file() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  got=$("$bb" sha256sum "$1") || return 1
  [ "$got" = "$2  $1" ]
}
xml=privapp-permissions-google-product.xml
stock=/product/etc/permissions/$xml
check_file "$stock" "$STOCK_SHA" || abort "! Device allowlist changed"
pkg=com.google.android.googlequicksearchbox
[ "$(pm list packages -3 --user 0 "$pkg")" = "package:$pkg" ] || abort "! Google is not the reviewed user installation"
paths=$(pm path --user 0 "$pkg") || abort "! Cannot query the Google package"
[ "$(echo "$paths" | grep -c '^package:')" = 4 ] || abort "! Google splits changed"
base=$(echo "$paths" | sed -n 's/^package:\(\/data\/app\/.*\/base\.apk\)$/\1/p')
[ -n "$base" ] || abort "! Missing user update"
for name in base.apk split_config.xxhdpi.apk split_lens_ondevice_engine_feature_module.apk split_lens_ondevice_engine_play_ml_module.apk; do
  file="${base%/*}/$name"
  echo "$paths" | grep -Fqx "package:$file" || abort "! Missing $name"
  case "$name" in
    base.apk) expected=$USER_SHA ;;
    split_config.xxhdpi.apk) expected=$DENSITY_SHA ;;
    split_lens_ondevice_engine_feature_module.apk) expected=$FEATURE_SHA ;;
    split_lens_ondevice_engine_play_ml_module.apk) expected=$ML_SHA ;;
  esac
  check_file "$file" "$expected" || abort "! $name changed, recheck signer and version"
done
[ "$(dumpsys package check-permission android.permission.RECORD_AUDIO "$pkg" 0)" = 0 ] || abort "! Google microphone permission unavailable"
ui_print "- Google app and firmware verified"
# Only the APK can be reused. Do not source old scripts or reuse the old XML.
base_input() {
  [ -f "$1" ] && [ ! -L "$1" ] &&
    [ "$("$bb" readlink -f "$1")" = "$1" ] &&
    [ "$("$bb" stat -c %s "$1")" = 297743474 ]
}
previous=/data/adb/modules/rm_gsa_voice
prior_apk="$previous/view/apps/Velvet/Velvet.apk"
if base_input "$prior_apk" &&
   [ -f "$previous/module.prop" ] && [ ! -L "$previous/module.prop" ] &&
   "$bb" grep -Fxq 'id=rm_gsa_voice' "$previous/module.prop" &&
   check_file "$prior_apk" "$EA_SHA"; then
  source_apk="$prior_apk"
  ui_print "- Reusing verified EA base APK from the previous module"
else
  source_apk=/data/media/0/Download/NX809J-Velvet.apk
  base_input "$source_apk" ||
    abort "! Place the required original EA base APK at Download/NX809J-Velvet.apk"
fi
view="$MODPATH/view"
"$bb" mkdir -m 0700 "$view" "$view/apps" "$view/apps/Velvet" "$view/policy" ||
  abort "! Cannot prepare a clean staging directory"
"$bb" awk -f "$MODPATH/voice-policy.awk" "$stock" > "$view/policy/$xml" ||
  abort "! Cannot generate the voice policy"
check_file "$view/policy/$xml" "$VOICE_SHA" || abort "! Voice policy mismatch"
# Bound the input read and verify the private copy, not just the external source.
"$bb" dd if="$source_apk" of="$view/apps/Velvet/Velvet.apk" bs=1048576 count=284 2>/dev/null ||
  abort "! Cannot stage Velvet.apk"
check_file "$view/apps/Velvet/Velvet.apk" "$EA_SHA" || abort "! Original EA APK SHA-256 mismatch"
for dir in "$view" "$view/apps" "$view/apps/Velvet" "$view/policy"; do
  set_perm "$dir" 0 0 0755 u:object_r:system_file:s0 || abort "! Cannot set directory permissions"
done
set_perm "$view/apps/Velvet/Velvet.apk" 0 0 0644 u:object_r:system_file:s0 &&
  set_perm "$view/policy/$xml" 0 0 0644 u:object_r:system_file:s0 &&
  set_perm "$MODPATH/post-fs-data.sh" 0 0 0755 &&
  set_perm "$MODPATH/boot-completed.sh" 0 0 0755 &&
  set_perm "$MODPATH/pins.sh" 0 0 0644 &&
  set_perm "$MODPATH/prepare.sh" 0 0 0644 || abort "! Cannot set module permissions"
ui_print "- No changes to the running Android session"
ui_print "- Local base APK and restricted policy verified. Reboot to activate."
