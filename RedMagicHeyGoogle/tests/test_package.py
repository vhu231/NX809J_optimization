"""Offline checks for the release ZIP. Run build.py first."""
import hashlib
from pathlib import Path
import re
from stat import S_IFMT, S_IFREG
import unittest
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
ZIP = ROOT / "dist/RedMagic-HeyGoogle-NX809J-1.0.1-KSU.zip"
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
        pins = self.entries["pins.sh"].decode("ascii").splitlines()
        self.assertEqual(pins[0], "#!/system/bin/sh")
        self.assertEqual(len(pins), 8)
        for line in pins[1:]:
            self.assertRegex(line, r"^[A-Z]+_SHA=[a-f0-9]{64}$")
        known = dict(line.split("=",1) for line in pins[1:])
        self.assertEqual(known["EA_SHA"], "1d76450fc418b3852610555cb9fb847b1ec91475495e23b4b3e53e6ab0afb65d")
        self.assertEqual(known["VOICE_SHA"], "8dfb6628ae7d7e5df2a6daf261d8f33b8e1db4054e6122fdfc7982e51199a279")
        self.assertEqual(known["STOCK_SHA"], "d7906d707bfceec5331a8477dd56ef58c2a1937787c40dd8cc84cacce744c415")
        self.assertEqual(len(set(known.values())), 7)

    def test_no_extra_payloads_or_network(self):
        for body in self.entries.values():
            text = body.decode("utf-8")
            self.assertNotRegex(text, r"https?://|\b(?:curl|wget|resetprop|setenforce|magiskpolicy)\b")
            self.assertNotIn("\x00", text)
        self.assertNotIn(b"/data/media/", self.entries["prepare.sh"])
        self.assertNotIn(b"/data/media/", self.entries["post-fs-data.sh"])

    def test_lifecycle(self):
        self.assertIn(b"id=rm_gsa_voice\n", self.entries["module.prop"])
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

    def test_platform_boundary(self):
        installer = self.entries["customize.sh"].decode()
        for term in ("20261020.085611", "NX809J", "KSU_LATE_LOAD", "Enforcing", "BOOTMODE",
                     "ro.control_privapp_permissions", "/data/adb/metamodule",
                     'check_file "$view/apps/Velvet/Velvet.apk" "$EA_SHA"',
                     'check_file "$view/policy/$xml" "$VOICE_SHA"'):
            self.assertIn(term, installer)
        self.assertFalse(re.search(r"(?m)^\s*(?:mount|umount|reboot|su|pm\s+install)\b", installer))


if __name__ == "__main__":
    unittest.main()
