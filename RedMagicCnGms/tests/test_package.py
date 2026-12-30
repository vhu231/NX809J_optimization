"""Offline acceptance tests. Neither ZIP is extracted or executed.

Run after building with python -B -m unittest discover -s tests.
Set UNLOCK_CN_GMS_ORIGINAL to also verify an upstream v3.9 archive.
"""

import hashlib
import os
from pathlib import Path
import re
import runpy
import shlex
import stat
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]
BUILDER = runpy.run_path(str(ROOT / "build.py"))
PACKAGE = ROOT / "dist/Unlock-CN-GMS-3.9-rm2-NX809J-KSU-standalone.zip"
ORIGINAL_SHA = "82930844abcb3b8f735bf83da8c07d86c41c0180b57a68dc4a6bf6e542b000dd"
STOCK_SHA = "2fb97a36831b8d03c598e5f4e7851942b859acab616a5c5afa0ee336ce6f04e6"
RESULT_SHA = "c86bc59e61a82fa972c79ad290b65b4bcf0a29911e9294da5131ba78e0830621"
TARGETS = ("/system/etc/permissions/services.cn.google.xml",
           "/vendor/etc/permissions/cn.google.services.xml")
FEATURES = ("cn.google.services", "com.google.android.feature.services_updater")
BOOT = {"post-fs-data.sh", "boot-completed.sh"}
SCRIPTS = BOOT | {"customize.sh", "mounts.sh"}
TEXT = SCRIPTS | {"module.prop"}
EXPECTED = TEXT | {"skip_mount"} | {"payload/" + Path(t).name for t in TARGETS}


def stock(target):
    return (ROOT / "fixtures" / Path(target).name).read_bytes()


def reference_output(raw):
    # These are the two fixed v3.9 patterns on the two pinned, ASCII-only files.
    # Mirror the unescaped periods in the original without invoking a shell.
    lines = raw.splitlines(keepends=True)
    for pattern in (rb"cn.google.services", rb"services_updater"):
        lines = [line for line in lines if not re.search(pattern, line)]
    return b"".join(lines)


class SourceTests(unittest.TestCase):
    def test_offline_build_and_optional_reference(self):
        self.assertEqual(BUILDER["OUTPUT"], PACKAGE)
        self.assertEqual(BUILDER["SOURCE_SHA"], ORIGINAL_SHA)
        with patch.dict(os.environ, {"UNLOCK_CN_GMS_ORIGINAL": str(PACKAGE)}):
            with self.assertRaisesRegex(ValueError, "Different source ZIP"):
                BUILDER["build"]()
        self.assertCountEqual(BUILDER["collect"](), EXPECTED)
        # Run the additional archive checks only when explicitly requested.
        original = os.environ.get("UNLOCK_CN_GMS_ORIGINAL")
        if original:
            source_file = Path(original)
            BUILDER["check_reference"](source_file)
            self.assertEqual(hashlib.sha256(source_file.read_bytes()).hexdigest(), ORIGINAL_SHA)
            with ZipFile(source_file) as source:
                self.assertIsNone(source.testzip())
                install = source.read("customize.sh").decode().splitlines()
                for path in TARGETS:
                    self.assertIn(path, install)
                self.assertEqual([line.strip() for line in install[58:60]], [
                    "sed -i '/cn.google.services/d' $target",
                    "sed -i '/services_updater/d' $target",
                ])

    def test_factory_features_and_only_two_removed_lines(self):
        for target in TARGETS:
            with self.subTest(target=target):
                raw = stock(target)
                self.assertEqual(len(raw), 255)
                self.assertEqual(hashlib.sha256(raw).hexdigest(), STOCK_SHA)
                root = ET.fromstring(raw)
                self.assertEqual(root.tag, "permissions")
                self.assertEqual([(el.tag, el.attrib) for el in root],
                                 [("feature", {"name": name}) for name in FEATURES])
                lines = raw.splitlines(keepends=True)
                self.assertEqual(reference_output(raw), b"".join(lines[:3] + lines[5:]))
                with self.assertRaisesRegex(ValueError, "Unreviewed factory XML"):
                    BUILDER["transform"](raw + b"\n")


class PackageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.zip = ZipFile(PACKAGE)
        cls.addClassCleanup(cls.zip.close)

    def test_exact_root_entries_and_crc(self):
        # Count as well as compare names, so duplicate and shadow members fail.
        self.assertCountEqual(self.zip.namelist(), EXPECTED)
        self.assertIsNone(self.zip.testzip())
        self.assertEqual(self.zip.read("skip_mount"), b"")

    def test_digest_file(self):
        digest = hashlib.sha256(PACKAGE.read_bytes()).hexdigest()
        self.assertEqual(PACKAGE.with_suffix(".zip.sha256").read_bytes(),
                         f"{digest}  {PACKAGE.name}\n".encode("ascii"))

    def test_paths_types_and_permissions(self):
        for entry in self.zip.infolist():
            name = entry.filename
            with self.subTest(name=name):
                self.assertIn(name, EXPECTED)
                self.assertEqual(entry.orig_filename, name)
                self.assertFalse(entry.is_dir() or entry.flag_bits & 1)
                mode = entry.external_attr >> 16
                self.assertTrue(stat.S_ISREG(mode))
                self.assertIn(stat.S_IMODE(mode), (0o644, 0o755))
                if name in BOOT:
                    self.assertTrue(mode & stat.S_IXUSR)

    def test_packaged_text_matches_sources(self):
        for name in sorted(TEXT):
            with self.subTest(name=name):
                content = self.zip.read(name)
                content.decode("utf-8")
                self.assertNotIn(b"\x00", content)
                self.assertNotIn(b"\r", content)
                self.assertFalse(content.startswith(b"\xef\xbb\xbf"))
                self.assertEqual(content, (ROOT / "module" / name).read_bytes().replace(b"\r\n", b"\n"))
                if name in SCRIPTS:
                    self.assertTrue(content.startswith(b"#!/system/bin/sh\n"))

    def test_unique_module_identity(self):
        props = {}
        for line in self.zip.read("module.prop").decode().splitlines():
            if not line or line.startswith("#"):
                continue
            name, value = line.split("=", 1)
            self.assertNotIn(name, props)
            props[name] = value.strip()
        self.assertEqual(props["id"], "rm_cngms_nx809j")
        self.assertIn("fei-ke", props["author"])
        self.assertEqual(props["version"], "3.9-rm2")
        self.assertEqual(props["versionCode"], "2")
        for field in ("name", "version", "author", "description"):
            self.assertTrue(props[field])

    def test_installer_and_boot_separation(self):
        installer = self.zip.read("customize.sh").decode()
        self.assertIn('"$KSU" = true', installer)
        self.assertIn('"$BOOTMODE" = true', installer)
        self.assertIn('"$KSU_LATE_LOAD" != 1', installer)
        self.assertRegex(installer, r"(?m)^check_inputs \|\| abort ")
        self.assertNotRegex(installer, r"(?m)^\s*(?:/system/bin/)?(?:mount|mount_pair)\b")
        for hook in BOOT:
            source = self.zip.read(hook).decode()
            self.assertIn("/data/adb/modules/rm_cngms_nx809j", source)
            for guard in ('"$D/disable"', '"$D/remove"', '"$D/pending"'):
                self.assertIn(guard, source)
        early = self.zip.read("post-fs-data.sh").decode()
        self.assertLess(early.index("early_boot || exit"), early.index("if mount_pair;"))
        self.assertLess(early.index("check_inputs;"), early.index("if mount_pair;"))
        self.assertIn("elif rollback_pair;", early)

    def test_firmware_pairs_checked_at_install_and_boot(self):
        mounts = self.zip.read("mounts.sh").decode()
        self.assertIn('$(/system/bin/getprop ro.product.model)" = NX809J', mounts)
        self.assertIn('$(/system/bin/getprop ro.vendor.mifavor.custom)" = home', mounts)
        self.assertIn('$(/system/bin/getprop ro.build.version.sdk):'
                      '$(/system/bin/getprop ro.build.version.incremental)', mounts)
        self.assertIn("36:20261020.085611|37:20261215.171119) return 0 ;;", mounts)
        self.assertIn("*) return 1 ;;", mounts)
        self.assertIn("supported_firmware &&", mounts.split("check_inputs() {", 1)[1])
        for name in ("customize.sh", "post-fs-data.sh"):
            self.assertIn("check_inputs", self.zip.read(name).decode())

    def test_xml_exactly_matches_previous_module(self):
        for target in TARGETS:
            with self.subTest(target=target):
                actual = self.zip.read("payload/" + Path(target).name)
                self.assertEqual(actual, reference_output(stock(target)))
                self.assertEqual(len(actual), 154)
                self.assertEqual(hashlib.sha256(actual).hexdigest(), RESULT_SHA)
                root = ET.fromstring(actual)
                self.assertEqual(root.tag, "permissions")
                self.assertEqual(root.attrib, {})
                self.assertEqual(list(root), [])

    def test_only_two_file_mounts_and_local_scratch(self):
        mounts = []
        for name in sorted(SCRIPTS):
            for line in self.zip.read(name).decode().splitlines():
                if line.lstrip().startswith("#"):
                    continue
                match = re.search(r"(?:^|/|\s)mount\s+", line)
                if match:
                    mounts.append(shlex.split(re.split(r"&&|\|\|", line[match.end():], maxsplit=1)[0]))
        self.assertEqual(len(mounts), 4)
        scratch, readonly, *binds = mounts
        self.assertEqual(scratch[:2], ["-t", "tmpfs"])
        self.assertEqual(scratch[-2:], ["tmpfs", "$T"])
        self.assertEqual(readonly[0], "-o")
        self.assertTrue({"remount", "ro"} <= set(readonly[1].split(",")))
        self.assertEqual(readonly[-2:], ["none", "$T"])
        self.assertEqual(binds, [
            ["-o", "bind", "$T/$SYS_FILE", "$SYS"],
            ["-o", "bind", "$T/$VND_FILE", "$VND"],
        ])
        source = self.zip.read("mounts.sh").decode().splitlines()
        self.assertIn('T="$D/scratch"', source)
        for key, target in zip(("SYS", "VND"), TARGETS):
            self.assertIn(f"{key}={target}", source)
            self.assertIn(f"{key}_FILE={Path(target).name}", source)

    def test_offline_scope_and_guard_markers(self):
        # These are packaging checks. Runtime boot and rollback need separate tests.
        scripts = "\n".join(
            line for name in sorted(SCRIPTS)
            for line in self.zip.read(name).decode().splitlines()
            if not line.lstrip().startswith("#")
        )
        for token in ("NX809J", "20261020.085611", "20261215.171119", "com.fei_ke.unlockcngms", STOCK_SHA, RESULT_SHA,
                      "u:object_r:system_file:s0", "u:object_r:vendor_configs_file:s0",
                      "sys.boot_completed", "init.svc.zygote", "ro.vendor.mifavor.custom", "Enforcing"):
            with self.subTest(token=token):
                self.assertIn(token, scripts)
        self.assertRegex(scripts, r"\bumount\b")
        self.assertNotRegex(scripts, r"\b(?:setenforce|resetprop|setprop|overlayfs)\b|(?:-t\s+overlay)\b")
        self.assertNotRegex(scripts, r"com\.zte\.aiassistant|\b(?:settings|pm|cmd|am|appops)\b")


if __name__ == "__main__":
    unittest.main()
