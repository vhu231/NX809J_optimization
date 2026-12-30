"""Linux-only integration smoke test. Runs the packaged hooks under rootless
unshare/chroot with real tmpfs and bind mounts. Android properties, labels and
the KernelSU installer API are simulated. The original ZIP is never run.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile

HERE = Path(__file__).resolve().parents[1]
DIST = HERE / "dist/Unlock-CN-GMS-3.9-rm2-NX809J-KSU-standalone.zip"
PROFILES = (("36", "20261020.085611"), ("37", "20261215.171119"))
MOD = "/data/adb/modules/rm_cngms_nx809j"
SYS = "/system/etc/permissions/services.cn.google.xml"
VND = "/vendor/etc/permissions/cn.google.services.xml"
BB = "/data/adb/ksu/bin/busybox"


def require(ok, msg):
    if not ok:
        raise RuntimeError(msg)


def run(*args, **opts):
    return subprocess.run(args, check=True, **opts)


def driver():
    require(os.getuid() != 0, "Run with a normal Linux account")
    for sdk, build in PROFILES:
        with tempfile.TemporaryDirectory(prefix="redmagic-cngms-") as tmp:
            run("unshare", "--user", "--map-root-user", "--mount", "--propagation",
                "private", "--pid", "--fork", "--mount-proc", sys.executable,
                str(Path(__file__).resolve()), tmp, os.readlink("/proc/self/ns/mnt"), sdk, build)


def isolated():
    root = Path(sys.argv[1])
    sdk, build = sys.argv[3:5]
    require((sdk, build) in PROFILES, "unknown test profile")
    print("Testing CN NX809J SDK", sdk, "build", build)
    require(os.getuid() == 0 and os.getpid() == 1 and
            os.readlink("/proc/self/ns/mnt") != sys.argv[2], "missing isolation")
    require(root.parent == Path(tempfile.gettempdir()) and
            root.name.startswith("redmagic-cngms-") and not any(root.iterdir()), "test path")
    run("mount", "-t", "tmpfs", "-o", "mode=0755,size=12m", "tmpfs", root)

    def loc(path):
        return root / path.lstrip("/")

    def put(path, data, mode=0o644):
        out = loc(path)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(data)
        out.chmod(mode)

    def executable(name, body):
        put("/system/bin/" + name, ("#!/bin/sh\n" + body + "\n").encode(), 0o755)

    for d in ("/proc", "/bin", "/dev", "/system/bin", "/data/adb/ksu/bin"):
        loc(d).mkdir(parents=True, exist_ok=True)
    run("mount", "-t", "proc", "proc", loc("/proc"))
    shutil.copy2("/usr/bin/busybox", loc(BB))
    for app in ("sh", "cat", "busybox", "chmod"):
        loc("/bin/" + app).symlink_to(BB)
    put("/dev/null", b"")
    for target in (SYS, VND):
        put(target, (HERE / "fixtures" / Path(target).name).read_bytes())
    with ZipFile(DIST) as z:
        for item in z.infolist():
            require(not item.filename.startswith("/") and ".." not in item.filename, "zip path")
            put(MOD + "/" + item.filename, z.read(item), (item.external_attr >> 16) & 0o777)

    executable("getprop", """
case "$1" in
ro.product.model) echo "$MODEL_TEST" ;;
ro.build.version.incremental) echo "$BUILD_TEST" ;;
ro.build.version.sdk) echo "$SDK_TEST" ;;
ro.vendor.mifavor.custom) echo "$REGION_TEST" ;;
ro.control_privapp_permissions) echo enforce ;;
sys.boot_completed) echo "${COMPLETE:-0}" ;;
init.svc.zygote) echo "${ZYGOTE:-stopped}" ;;
esac""")
    executable("getenforce", 'echo Enforcing')
    executable("stat", """
case "$3" in
*/services.cn.google.xml) ctx=system_file ;;
*/cn.google.services.xml) ctx=vendor_configs_file ;;
*) exit 3 ;;
esac
busybox stat -c "%a:%u:%g:u:object_r:$ctx:s0" "$3" """)
    executable("chcon", """
case "$1,$2" in
u:object_r:system_file:s0,*/services.cn.google.xml) exit 0 ;;
u:object_r:vendor_configs_file:s0,*/cn.google.services.xml) [ "$FAIL" != label ] ;;
*) exit 1 ;;
esac""")
    executable("mount", """
if [ "$FAIL" = vendor ] && [ "$4" = /vendor/etc/permissions/cn.google.services.xml ]; then exit 17; fi
exec busybox mount "$@" """)
    executable("umount", """
if [ "$FAIL" = cleanup ] && [ ! -e /once ] && [ "$1" = "$DIR/scratch" ]; then
   echo fail > /once
   exit 20
fi
exec busybox umount "$@" """)
    put("/install", b"""
abort() { echo "$1"; exit 41; }
ui_print() { echo "$1"; }
set_perm() { [ "$FAIL" != chmod ] && chmod "$4" "$1"; }
. "$MODPATH/customize.sh"
""")
    hook = MOD + "/post-fs-data.sh"

    def execute(name, expected=0, **more):
        env = {"PATH": "/bin:/system/bin", "DIR": MOD, "MODPATH": MOD,
               "BOOTMODE": "true", "KSU": "true", "MODEL_TEST": "NX809J", "REGION_TEST": "home",
               "SDK_TEST": sdk, "BUILD_TEST": build, **more}
        result = subprocess.run(["/usr/sbin/chroot", root, BB, "ash", name],
                                env=env, text=True, capture_output=True)
        require(result.returncode == expected, (name, result, more))
        if result.stderr:
            print(result.stderr.strip())

    def mounted(target):
        # /proc here is the namespace root's, outside of the nested chroot.
        return [line.split()[5] for line in Path("/proc/self/mountinfo").read_text().splitlines()
                if line.split()[4] == str(loc(target))]

    def stock():
        for target in (SYS, VND):
            require(loc(target).read_bytes() == (HERE / "fixtures" / Path(target).name).read_bytes(),
                    "stock bytes " + target)
            require(not mounted(target), "still mounted " + target)
        require(not mounted(MOD + "/scratch"), "scratch still mounted")

    def stage(value):
        current = loc(MOD + "/last-stage").read_text().strip()
        require(current == value, (value, current))
        print("PASS", current)

    other_build = next(code for api, code in PROFILES if api != sdk)
    bad_firmware = ({"BUILD_TEST": other_build}, {"BUILD_TEST": build + "0"},
                    {"BUILD_TEST": ""}, {"SDK_TEST": ""}, {"SDK_TEST": "38"},
                    {"MODEL_TEST": "NX809J-EEA"}, {"REGION_TEST": "abroad"})
    for args in bad_firmware:
        execute("/install", 41, **args)
        execute(hook, **args)
        stage("skipped_firmware")
        require(not loc(MOD + "/pending").exists(), "unexpected pending marker")
        loc(MOD + "/last-stage").unlink()
        stock()
    print("PASS installer and early boot reject", len(bad_firmware), "mismatched profiles")
    for args in ({"FAIL": "chmod"}, {"KSU": "false"}, {"KSU_LATE_LOAD": "1"}):
        execute("/install", 41, **args)
    content = loc(hook).read_bytes()
    loc(hook).unlink()
    execute("/install", 41)
    put(hook, content, 0o755)
    execute("/install")
    stock()
    print("PASS installer and four additional rejection cases")
    for args in ({"ZYGOTE": "running"}, {"COMPLETE": "1"}, {"KSU_LATE_LOAD": "1"}):
        execute(hook, **args)
        stock()
        require(not loc(MOD + "/last-stage").exists(), "unexpected live action")
    print("PASS live Android and late-load guards")
    put("/data/adb/modules/com.fei_ke.unlockcngms/module.prop", b"id=old\n")
    execute("/install", 41)
    execute(hook)
    stage("skipped_conflict")
    put("/data/adb/modules/com.fei_ke.unlockcngms/disable", b"")
    saved = loc(VND).read_bytes()
    put(VND, saved + b"\n")
    execute("/install", 41)
    execute(hook)
    stage("skipped_stock")
    put(VND, saved)
    replacement = MOD + "/payload/" + Path(SYS).name
    saved = loc(replacement).read_bytes()
    put(replacement, saved + b"\n")
    execute("/install", 41)
    execute(hook)
    stage("skipped_payload")
    stock()
    put(replacement, saved)
    for failure, code in (("label", "labels"), ("vendor", "vendor"), ("cleanup", "verify")):
        execute(hook, FAIL=failure)
        stage("reverted_" + code)
        stock()
        require(not loc(MOD + "/pending").exists(), "stale boot marker")
    put(MOD + "/pending", b"")
    execute(hook)
    stage("previous_boot_incomplete")
    require(loc(MOD + "/disable").exists() and not loc(MOD + "/pending").exists(), "self-disable")
    execute(hook)
    stock()
    loc(MOD + "/disable").unlink()
    execute(hook)
    stage("mounted")
    require(loc(MOD + "/pending").exists() and not mounted(MOD + "/scratch"), "boot markers")
    for target in (SYS, VND):
        flags = mounted(target)
        require(len(flags) == 1 and "ro" in flags[0].split(","), (target, flags))
        require(loc(target).read_bytes() == loc(MOD + "/payload/" + Path(target).name).read_bytes(),
                "replacement bytes")
        print("PASS", target, flags[0])
    execute(MOD + "/boot-completed.sh", COMPLETE="1")
    stage("boot_completed")
    require(not loc(MOD + "/pending").exists(), "unexpected marker after completion")
    for target in (VND, SYS):
        run("umount", loc(target))
    stock()
    print("PASS factory bytes restored, all test mounts confined to private namespace")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        driver()
    else:
        isolated()
