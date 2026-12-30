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
import xml.etree.ElementTree as ET
from zipfile import ZipFile

HERE = Path(__file__).resolve().parents[1]
ZIP = HERE / "dist/RedMagic-HeyGoogle-NX809J-1.1.0-KSU.zip"
STAGE = "/data/adb/modules_update/rm_gsa_voice"
ACTIVE = "/data/adb/modules/rm_gsa_voice"
BB = "/data/adb/ksu/bin/busybox"
STOCK = "/product/etc/permissions/privapp-permissions-google-product.xml"
INCOMING = "/data/media/0/Download/NX809J-Velvet.apk"
PREVIOUS = ACTIVE + "/view/apps/Velvet/Velvet.apk"
VERSIONS = {
    "36": ("20261020.085611",
           "d7906d707bfceec5331a8477dd56ef58c2a1937787c40dd8cc84cacce744c415",
           "8dfb6628ae7d7e5df2a6daf261d8f33b8e1db4054e6122fdfc7982e51199a279"),
    "37": ("20261215.171119",
           "edebffe08db1b7190ded6d2b5126b53f25e297e190a41eeb9e44b7cb7b4856c7",
           "1d33589d2b5bbc2a0145ddd834c4a461cd393892004c6d8f5098e5af7f855c85")
}
UPDATES = ("base.apk", "split_config.xxhdpi.apk","split_lens_ondevice_engine_feature_module.apk",
           "split_lens_ondevice_engine_play_ml_module.apk")


def require(ok, why):
    if not ok:
        raise RuntimeError(why)


def sha(file):
    with file.open("rb") as src:
        return hashlib.file_digest(src, "sha256").hexdigest()


def check_policy(stock, policy):
    def packages(file):
        return {p.attrib["package"]: [(item.tag, item.attrib["name"]) for item in p]
                for p in ET.parse(file).findall("privapp-permissions")}

    orig, staged = packages(stock), packages(policy)
    google = "com.google.android.googlequicksearchbox"
    require(orig.keys() == staged.keys() and [p for p in orig if orig[p] != staged[p]] == [google],
            "The policy must only change Google")
    kept = {"android.permission." + k for k in ("CAPTURE_AUDIO_HOTWORD", "MANAGE_SOUND_TRIGGER",
                                                "MANAGE_VOICE_KEYPHRASES", "SOUND_TRIGGER_RUN_IN_BATTERY_SAVER")}
    expected = [("permission" if name in kept else "deny-permission", name) for _, name in orig[google]]
    require(staged[google] == expected and len(expected) == 28, "Unexpected permission changes")


def main(args):
    require(os.getuid() != 0, "Use an ordinary Linux account with user namespaces enabled")
    require(all((args.stock, args.velvet, args.splits)) or not any((args.stock, args.velvet, args.splits)),
            "Specify --stock, --velvet and --splits together")
    busybox = Path("/usr/bin/busybox")
    require(busybox.is_file(), "Install static BusyBox")
    sdk = "36"
    if args.stock:
        digest = sha(args.stock)
        sdk = next((n for n, (_, h, _) in VERSIONS.items() if digest == h), None)
        require(sdk, "Unrecognized stock XML")
    build, _, voice_sha = VERSIONS[sdk]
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
  ro.build.version.sdk) echo "$SDK_TEST" ;;
  ro.build.version.incremental) echo "${BUILD_TEST:-20261020.085611}" ;;
  ro.vendor.mifavor.custom) echo home ;;
  ro.control_privapp_permissions) echo enforce ;;
  sys.boot_completed) echo "${COMPLETE:-0}" ;;
  init.svc.zygote) echo "$ZYGOTE_TEST" ;;
esac""")
        command("getenforce", 'echo "${SE_MODE:-Enforcing}"')
        path("/system/bin/id").symlink_to(BB)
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
            env = {"PATH":"/bin:/system/bin","BOOTMODE":"true","KSU":"true","MODPATH":STAGE,
                   "BUILD_TEST":build, "SDK_TEST":sdk, "ZYGOTE_TEST":"stopped", **opts}
            r = subprocess.run(["/usr/bin/unshare","--user","--map-root-user",
                                "/usr/sbin/chroot",str(root),BB,"ash",script],
                               env=env, capture_output=True,text=True,timeout=90)
            require(r.returncode == (41 if error else 0) and (not error or error in r.stdout),
                    f"Failed test {error!r}: {r.returncode} {r.stdout} {r.stderr}")
            calls += 1
            return r.stdout

        for opts,error in [
                ({"KSU":"false"},"KernelSU required"),({"BOOTMODE":"false"},"running phone"),
                ({"KSU_LATE_LOAD":"1"},"early KernelSU"),({"BUILD_TEST":"other"},"Re-audit"),
                ({"SE_MODE":"Permissive"},"enforcing SELinux"),({"USER_TEST":"10"},"owner"),
                ({"MODPATH":ACTIVE},"Unexpected module path"),({},"Device allowlist changed")]:
            run(error=error,**opts)
        path("/data/adb/metamodule").symlink_to("/missing")
        run(error="Unexpected mount manager")
        path("/data/adb/metamodule").unlink()
        for api, (version, _, _) in VERSIONS.items():
            run(error="Device allowlist changed", SDK_TEST=api, BUILD_TEST=version)
            run(error="Re-audit", SDK_TEST="37" if api == "36" else "36", BUILD_TEST=version)
        path("/product/priv-app/Velvet").mkdir(parents=True)
        run(error="Velvet already mounted")
        path("/product/priv-app/Velvet").rmdir()
        require(not path(STAGE+"/view").exists(), "Preflight wrote a view")
        if args.stock:
            shutil.copyfile(args.stock,path(STOCK))
            other = "37" if sdk == "36" else "36"
            run(error="Device allowlist changed", SDK_TEST=other, BUILD_TEST=VERSIONS[other][0])
            run(error="base.apk changed")
            for name, dest in zip(UPDATES, paths):
                path(dest).parent.mkdir(parents=True,exist_ok=True)
                shutil.copyfile(args.splits/name,path(dest))
            run(error="microphone permission",MIC_TEST="-1")
            with path(paths[1]).open("ab") as bad:
                bad.write(b"\0")
            run(error="split_config.xxhdpi.apk changed")
            shutil.copyfile(args.splits/UPDATES[1],path(paths[1]))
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
            # A damaged installed base must fall back to the local download.
            write(ACTIVE+"/module.prop", b"id=rm_gsa_voice\nversion=1.0.0\n")
            write(PREVIOUS, b"")
            with path(PREVIOUS).open("wb") as bad:
                bad.truncate(297743474)
            require("Reusing verified" not in run(), "Invalid old base selected")
            require(sha(stage/"apps/Velvet/Velvet.apk")==sha(args.velvet), "Velvet mismatch")
            require(sha(stage/"policy"/Path(STOCK).name) == voice_sha, "policy mismatch")
            check_policy(path(STOCK), stage/"policy"/Path(STOCK).name)
            require(sha(path(STOCK))==sha(args.stock), "stock changed")
            require((path(STAGE+"/post-fs-data.sh").stat().st_mode & 0o777)==0o755, "boot mode")
            run(error="clean staging directory")
            shutil.rmtree(stage)
            # Even a genuine APK under a symlinked ancestor cannot be reused.
            prior_dir = path(PREVIOUS).parent
            prior_dir.rename(root/"old")
            path(INCOMING).replace(root/"old"/"Velvet.apk")
            prior_dir.symlink_to("/old")
            run(error="Place the required")
            prior_dir.unlink()
            (root/"old").rename(prior_dir)
            write(ACTIVE+"/module.prop", b"id=other\n")
            run(error="Place the required")
            write(ACTIVE+"/module.prop", b"id=rm_gsa_voice\nversion=1.0.0\n")
            write(ACTIVE+"/view/policy/"+Path(STOCK).name, b"stale policy")
            require("Reusing verified" in run(), "Verified upgrade source was not selected")
            require(sha(stage/"apps/Velvet/Velvet.apk") == sha(args.velvet) == sha(path(PREVIOUS)),
                    "Upgrade APK mismatch")
            require(sha(stage/"policy"/Path(STOCK).name) == voice_sha, "Didn't regenerate policy")
            require(not path(INCOMING).exists(), "Installer modified the Downloads directory")
            shutil.rmtree(path(ACTIVE))
        path(ACTIVE).parent.mkdir(parents=True,exist_ok=True)
        path(STAGE).rename(path(ACTIVE))
        last = path(ACTIVE+"/last-stage")
        boot = ACTIVE+"/post-fs-data.sh"
        for opts in ({"COMPLETE":"1"}, {"KSU_LATE_LOAD":"1"}, {"ZYGOTE_TEST":"running"}):
            run(boot, **opts)
            require(not last.exists(), "Touched a live or late-load boot")
        for api, (version, _, _) in VERSIONS.items():
            run(boot, SDK_TEST="37" if api == "36" else "36", BUILD_TEST=version)
            require(last.read_text().strip() == "skipped_firmware", "Crossed SDK and build accepted")
            run(boot, SDK_TEST=api, BUILD_TEST=version)
            require(last.read_text().strip() == "skipped_layout", "Unexpected preflight result")
        require(not path(ACTIVE+"/pending").exists(), "Created a marker on rejected firmware")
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
        print("PASS",calls,"isolated runs. Full local inputs:", "SDK "+sdk if args.stock else "none")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--stock", type=Path, help="Unmodified product Google permissions XML")
    p.add_argument("--velvet", type=Path, help="Unmodified original EA Velvet.apk")
    p.add_argument("--splits", type=Path, help="Directory with four matching Google app APKs")
    main(p.parse_args())
