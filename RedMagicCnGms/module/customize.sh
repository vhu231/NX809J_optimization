#!/system/bin/sh
# The installer does not mount files or change the running Android session.
[ "$KSU" = true ] && [ "$BOOTMODE" = true ] || abort "! Install from KernelSU on a running phone"
[ "$KSU_LATE_LOAD" != 1 ] || abort "! Requires the early KernelSU boot stage"
[ -f "$MODPATH/skip_mount" ] && [ ! -e "$MODPATH/system" ] || abort "! Unexpected module layout"
for member in mounts.sh post-fs-data.sh boot-completed.sh; do
    [ -f "$MODPATH/$member" ] && [ ! -L "$MODPATH/$member" ] || abort "! Missing or invalid script $member"
done
D="$MODPATH"
. "$D/mounts.sh" || abort "! Could not load checks"
check_inputs || abort "! Unsafe to proceed ($stage). Check the CN NX809J 11.5.16 or 12.0.18 build, stock files and any active original Unlock CN GMS."
set_perm "$D/post-fs-data.sh" 0 0 0755 &&
set_perm "$D/boot-completed.sh" 0 0 0755 &&
set_perm "$D/mounts.sh" 0 0 0644 &&
set_perm "$D/payload" 0 0 0755 &&
set_perm "$D/payload/$SYS_FILE" 0 0 0644 &&
set_perm "$D/payload/$VND_FILE" 0 0 0644 || abort "! Failed to set module permissions"
ui_print "- Verified both CN Google declarations and the two replacement files"
ui_print "- KernelSU boot script only. No Meta Module needed"
ui_print "- Google services and Wallet compatibility may change"
ui_print "- A full reboot will activate all enabled pending modules"
