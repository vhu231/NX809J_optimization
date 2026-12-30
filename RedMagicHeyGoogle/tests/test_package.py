"""Offline checks for the release ZIP. Run build.py first."""
import hashlib
from pathlib import Path
import re
from stat import S_IFMT, S_IFREG
import unittest
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
ZIP = ROOT / "dist/RedMagic-HeyGoogle-NX809J-1.1.0-KSU.zip"
FILES = {"customize.sh", "module.prop", "pins.sh", "post-fs-data.sh", "boot-completed.sh",
         "voice-policy.awk", "skip_mount", "prepare.sh", "verify-view.sh"}


class Module(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with ZipFile(ZIP) as z:
            cls.names = z.namelist()
            cls.entries = {i.filename: z.read(i) for i in z.infolist()}
            cls.modes = {i.filename: i.external_attr >> 16 for i in z.infolist()}

    def test_layout(self):
        self.assertCountEqual(self.names, FILES)
        self.assertEqual(self.entries["skip_mount"], b"")
        self.assertLess(ZIP.stat().st_size, 32768)
        for name, mode in self.modes.items():
            self.assertEqual(S_IFMT(mode), S_IFREG)
            self.assertEqual(mode & 0o777, 0o755 if name in ("post-fs-data.sh","boot-completed.sh") else 0o644)

    def test_sources(self):
        for name in FILES - {"skip_mount"}:
            self.assertEqual((ROOT / "module" / name).read_bytes().replace(b"\r\n", b"\n"),
                             self.entries[name])
        digest = hashlib.sha256(ZIP.read_bytes()).hexdigest()
        self.assertEqual(ZIP.with_suffix(".zip.sha256").read_text(), f"{digest}  {ZIP.name}\n")

    def test_pins(self):
        pins = self.entries["pins.sh"].decode("ascii")
        self.assertTrue(pins.startswith("#!/system/bin/sh\n"))
        self.assertIn("EA_SHA=1d76450fc418b3852610555cb9fb847b1ec91475495e23b4b3e53e6ab0afb65d\n", pins)
        pairs = re.findall(r"^ +([0-9:.]+)\)\n(.*?)^ +;;$", pins, re.M | re.S)
        self.assertEqual([p for p,_ in pairs], ["36:20261020.085611", "37:20261215.171119"])
        profiles = [dict(re.findall(r"^ +([A-Z]+_SHA)=([a-f0-9]{64})$", block, re.M))
                    for _,block in pairs]
        for known in profiles:
            self.assertEqual(set(known), {"APPS_SHA", "STOCK_SHA", "VOICE_SHA", "USER_SHA",
                                          "DENSITY_SHA", "FEATURE_SHA", "ML_SHA"})
        self.assertEqual(len({h for profile in profiles for h in profile.values()}), 14)
        self.assertEqual(profiles[0]["VOICE_SHA"], "8dfb6628ae7d7e5df2a6daf261d8f33b8e1db4054e6122fdfc7982e51199a279")
        self.assertEqual(profiles[0]["STOCK_SHA"], "d7906d707bfceec5331a8477dd56ef58c2a1937787c40dd8cc84cacce744c415")
        self.assertEqual(profiles[1]["VOICE_SHA"], "1d33589d2b5bbc2a0145ddd834c4a461cd393892004c6d8f5098e5af7f855c85")
        self.assertEqual(profiles[1]["STOCK_SHA"], "edebffe08db1b7190ded6d2b5126b53f25e297e190a41eeb9e44b7cb7b4856c7")
        self.assertEqual(profiles[0]["APPS_SHA"], "a4c9e0342761c51e88e5a4318480263d107221ef8d1cf27f04d8cbcfc783b09a")
        self.assertEqual(profiles[1]["APPS_SHA"], "b02f59b1c72dadc36d2e61fa7086f2f8580f06933b7422677f208bfc521239ef")

    def test_no_extra_payloads_or_network(self):
        for body in self.entries.values():
            text = body.decode("utf-8")
            self.assertNotRegex(text, r"https?://|\b(?:curl|wget|resetprop|setenforce|magiskpolicy)\b")
            self.assertNotIn("\x00", text)
        self.assertNotIn(b"/data/media/", self.entries["prepare.sh"])
        self.assertNotIn(b"/data/media/", self.entries["post-fs-data.sh"])
        for name, body in self.entries.items():
            if name.endswith(".sh"):
                self.assertNotIn(b"com.zte.aiassistant", body)
                self.assertNotRegex(body, rb"\b(pm (disable|enable|clear)|settings (put|delete)|appops set)\b")

    def test_lifecycle(self):
        self.assertIn(b"id=rm_gsa_voice\n", self.entries["module.prop"])
        self.assertIn(b"\nversion=1.1.0\nversionCode=3\n", self.entries["module.prop"])
        boot = self.entries["post-fs-data.sh"].decode()
        self.assertLess(boot.index("previous_boot_incomplete"), boot.index("preflight"))
        self.assertLess(boot.index(': > "$D/pending"'), boot.index("if apply_view"))
        self.assertIn("elif undo_view", boot)
        self.assertIn('rm -f "$D/pending"', self.entries["boot-completed.sh"].decode())
        stage = self.entries["prepare.sh"].decode()
        self.assertLess(stage.index("stage=policy_verify"), stage.index("stage=apps_mount"))
        self.assertIn('hash_ok "$A/Velvet/Velvet.apk" "$EA_SHA"', stage)
        self.assertIn('hash_ok "$P/$X" "$VOICE_SHA"', stage)
        self.assertIn('mounted_ro "$A" overlay', stage)
        self.assertIn('select_firmware &&', stage)
        self.assertIn('"$(original_apps)" = "$APPS_SHA  -"', stage)
        self.assertIn('stage=firmware', stage)

    def test_previous_copy_verification(self):
        installer = self.entries["customize.sh"].decode()
        self.assertIn("previous=/data/adb/modules/rm_gsa_voice\n", installer)
        self.assertIn('readlink -f "$1"', installer)
        self.assertLess(installer.index('check_file "$prior_apk" "$EA_SHA"'),
                        installer.index('source_apk="$prior_apk"'))
        self.assertLess(installer.index('dd if="$source_apk"'),
                        installer.index('check_file "$view/apps/Velvet/Velvet.apk" "$EA_SHA"'))

    def test_platform_boundary(self):
        installer = self.entries["customize.sh"].decode()
        for term in ("select_firmware || abort", "NX809J", "KSU_LATE_LOAD", "Enforcing", "BOOTMODE",
                     "ro.control_privapp_permissions", "/data/adb/metamodule",
                     'check_file "$view/apps/Velvet/Velvet.apk" "$EA_SHA"',
                     'check_file "$view/policy/$xml" "$VOICE_SHA"'):
            self.assertIn(term, installer)
        self.assertFalse(re.search(r"(?m)^\s*(?:mount|umount|reboot|su|pm\s+install)\b", installer))


if __name__ == "__main__":
    unittest.main()
