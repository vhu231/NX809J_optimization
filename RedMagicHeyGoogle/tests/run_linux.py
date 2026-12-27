"""Test the packaged installer inside a temporary rootless chroot on Linux.

The default uses no APK. Provide all three local inputs to test the positive
path with exact official files. Android/KernelSU commands are simulated.
The packaged shell code, XML transformation and SHA-256 pins run unmodified.
No live mounts, APK execution or ADB access.
"""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZipFile

HERE = Path(__file__).resolve().parents[1]
ZIP = HERE / "dist/RedMagic-HeyGoogle-NX809J-1.0.1-KSU.zip"
STAGE = "/data/adb/modules_update/rm_gsa_voice"
ACTIVE = "/data/adb/modules/rm_gsa_voice"
BB = "/data/adb/ksu/bin/busybox"
STOCK = "/product/etc/permissions/privapp-permissions-google-product.xml"
INCOMING = "/data/media/0/Download/NX809J-Velvet.apk"
UPDATES = ("base.apk", "split_config.xxhdpi.apk","split_lens_ondevice_engine_feature_module.apk",
           "split_lens_ondevice_engine_play_ml_module.apk")


def require(ok, why):
    if not ok:
        raise RuntimeError(why)


def sha(file):
    with file.open("rb") as src:
        return hashlib.file_digest(src, "sha256").hexdigest()


def main(args):
    require(os.getuid() != 0, "Use an ordinary Linux account with user namespaces enabled")
    require(all((args.stock, args.velvet, args.splits)) or not any((args.stock, args.velvet, args.splits)),
            "Specify --stock, --velvet and --splits together")
    busybox = Path("/usr/bin/busybox")
    require(busybox.is_file(), "Install static BusyBox")
    with tempfile.TemporaryDirectory(prefix="nx809j-stage-") as tmp:
        root = Path(tmp)

        def path(where):
            require(where.startswith("/") and ".." not in Path(where).parts, "Invalid fixture path")
            return root / where[1:]

        def write(where, data, mode=0o644):
            target = path(where)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            target.chmod(mode)

        def command(name, text):
            write("/system/bin/" + name, ("#!/bin/sh\n" + text + "\n").encode(), 0o755)

        write(BB, busybox.read_bytes(), 0o755)
        write("/dev/null", b"")
        path("/bin").mkdir()
        for app in ("sh","cat","sed","grep","chmod"):
            path("/bin/" + app).symlink_to(BB)
        with ZipFile(ZIP) as z:
            require(len(z.namelist()) == 9 and z.testzip() is None, "Invalid module")
            for name in z.namelist():
                require("/" not in name and ".." not in name, "Unexpected ZIP path")
                write(STAGE + "/" + name, z.read(name))
        command("getprop", """
case "$1" in
  ro.product.model) echo NX809J ;;
  ro.build.version.incremental) echo "${BUILD_TEST:-20261020.085611}" ;;
  ro.vendor.mifavor.custom) echo home ;;
  ro.control_privapp_permissions) echo enforce ;;
  sys.boot_completed) echo "${COMPLETE:-0}" ;;
  init.svc.zygote) echo stopped ;;
esac""")
        command("getenforce", 'echo "${SE_MODE:-Enforcing}"')
        command("am", 'echo "${USER_TEST:-0}"')
        command("pm", """
case "$1" in
  list) echo package:com.google.android.googlequicksearchbox ;;
  path) cat /packages ;;
  *) exit 9 ;;
esac""")
        command("dumpsys", 'echo "${MIC_TEST:-0}"')
        write("/install", b"""
abort() { echo "$1"; exit 41; }
ui_print() { echo "$1"; }
set_perm() { [ "$FAIL_PERM" != "$1" ] && chmod "$4" "$1"; }
. /data/adb/modules_update/rm_gsa_voice/customize.sh
""")
        write(STOCK, b"<permissions/>\n")
        paths = ["/data/app/google-test/" + name for name in UPDATES]
        write("/packages", "".join("package:" + name + "\n" for name in paths).encode())
        calls = 0

        def run(script="/install", error=None, **opts):
            nonlocal calls
            env = {"PATH":"/bin:/system/bin","BOOTMODE":"true","KSU":"true","MODPATH":STAGE,**opts}
            r = subprocess.run(["/usr/bin/unshare","--user","--map-root-user",
                                "/usr/sbin/chroot",str(root),BB,"ash",script],
                               env=env, capture_output=True,text=True,timeout=90)
            require(r.returncode == (41 if error else 0) and (not error or error in r.stdout),
                    f"Failed test {error!r}: {r.returncode} {r.stdout} {r.stderr}")
            calls += 1

        for opts,error in [
                ({"KSU":"false"},"KernelSU required"),({"BOOTMODE":"false"},"running phone"),
                ({"KSU_LATE_LOAD":"1"},"early KernelSU"),({"BUILD_TEST":"other"},"Re-audit"),
                ({"SE_MODE":"Permissive"},"enforcing SELinux"),({"USER_TEST":"10"},"owner"),
                ({"MODPATH":ACTIVE},"Unexpected module path"),({},"Device allowlist changed")]:
            run(error=error,**opts)
        path("/data/adb/metamodule").symlink_to("/missing")
        run(error="Unexpected mount manager")
        path("/data/adb/metamodule").unlink()
        require(not path(STAGE+"/view").exists(), "Preflight wrote a view")
        if args.stock:
            shutil.copyfile(args.stock,path(STOCK))
            for name, dest in zip(UPDATES, paths):
                path(dest).parent.mkdir(parents=True,exist_ok=True)
                shutil.copyfile(args.splits/name,path(dest))
            run(error="Place the required")
            path(INCOMING).parent.mkdir(parents=True)
            path(INCOMING).symlink_to("/missing")
            run(error="Place the required")
            path(INCOMING).unlink()
            with path(INCOMING).open("wb") as bad:
                bad.truncate(297743474)
            run(error="SHA-256 mismatch")
            stage = path(STAGE+"/view")
            shutil.rmtree(stage)
            shutil.copyfile(args.velvet, path(INCOMING))
            run(error="Cannot set directory permissions",FAIL_PERM=STAGE+"/view/apps")
            shutil.rmtree(stage)
            run()
            require(sha(stage/"apps/Velvet/Velvet.apk")==sha(args.velvet), "Velvet mismatch")
            require(sha(stage/"policy"/Path(STOCK).name) ==
                    "8dfb6628ae7d7e5df2a6daf261d8f33b8e1db4054e6122fdfc7982e51199a279", "policy mismatch")
            require(sha(path(STOCK))==sha(args.stock), "stock changed")
            require((path(STAGE+"/post-fs-data.sh").stat().st_mode & 0o777)==0o755, "boot mode")
            run(error="clean staging directory")
        path(ACTIVE).parent.mkdir(parents=True,exist_ok=True)
        path(STAGE).rename(path(ACTIVE))
        write(ACTIVE+"/pending", b"")
        write(ACTIVE+"/last-stage", b"mounted\n")
        run(ACTIVE+"/boot-completed.sh", COMPLETE="0")
        require(path(ACTIVE+"/pending").exists(), "Cleared pending too early")
        run(ACTIVE+"/boot-completed.sh", COMPLETE="1")
        require(not path(ACTIVE+"/pending").exists(), "Boot marker remains")
        write(ACTIVE+"/pending", b"")
        run(ACTIVE+"/post-fs-data.sh")
        require(path(ACTIVE+"/disable").is_file() and not path(ACTIVE+"/pending").exists(),
                "Did not disable after incomplete boot")
        print("PASS",calls,"isolated runs. Full local inputs:",bool(args.stock))


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--stock", type=Path, help="Unmodified product Google permissions XML")
    p.add_argument("--velvet", type=Path, help="Unmodified original EA Velvet.apk")
    p.add_argument("--splits", type=Path, help="Directory with four matching Google app APKs")
    main(p.parse_args())
