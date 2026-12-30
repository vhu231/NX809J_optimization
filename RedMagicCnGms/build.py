"""Deterministic KernelSU ZIP build. No commands from the original archive run."""
import hashlib
import os
from pathlib import Path
from stat import S_IFREG
import xml.etree.ElementTree as ET
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parent
OUTPUT = ROOT / "dist/Unlock-CN-GMS-3.9-rm2-NX809J-KSU-standalone.zip"
SOURCE_SHA = "82930844abcb3b8f735bf83da8c07d86c41c0180b57a68dc4a6bf6e542b000dd"
STOCK_SHA = "2fb97a36831b8d03c598e5f4e7851942b859acab616a5c5afa0ee336ce6f04e6"
OUTPUT_SHA = "c86bc59e61a82fa972c79ad290b65b4bcf0a29911e9294da5131ba78e0830621"
BOOT = ("post-fs-data.sh", "boot-completed.sh")
FILES = ("services.cn.google.xml", "cn.google.services.xml")
FEATURES = ("cn.google.services", "com.google.android.feature.services_updater")


def sha(blob):
    return hashlib.sha256(blob).hexdigest()


def check(test, msg):
    if not test:
        raise ValueError(msg)


def transform(data):
    check(sha(data) == STOCK_SHA, "Unreviewed factory XML")
    root = ET.fromstring(data)
    check(root.tag == "permissions" and
          [(child.tag, child.attrib) for child in root] ==
          [("feature", {"name": f}) for f in FEATURES], "Unexpected features")
    # Remove just the two complete elements from the pinned factory files.
    lines = {f'<feature name="{f}" />\n'.encode("ascii") for f in FEATURES}
    result = b"".join(row for row in data.splitlines(keepends=True) if row not in lines)
    check(sha(result) == OUTPUT_SHA and len(ET.fromstring(result)) == 0,
          "Output differs from the audited v3.9 result")
    return result


def check_reference(archive):
    """Verify an optional v3.9 archive without extracting or running it."""
    check(sha(archive.read_bytes()) == SOURCE_SHA, "Different source ZIP")
    with ZipFile(archive) as z:
        check(z.testzip() is None, "Corrupt source ZIP")
        lines = z.read("customize.sh").decode("utf8").splitlines()
        check(all(path in lines for path in ("/system/etc/permissions/services.cn.google.xml",
                                            "/vendor/etc/permissions/cn.google.services.xml")),
              "Original targets differ")
        check([s.strip() for s in lines[58:60]] == ["sed -i '/cn.google.services/d' $target",
                                                     "sed -i '/services_updater/d' $target"],
              "Original rules differ")


def collect():
    entries = {}
    for name in ("module.prop", "customize.sh", "mounts.sh", *BOOT):
        data = (ROOT / "module" / name).read_bytes().replace(b"\r\n", b"\n")
        check(not any(c in data for c in (b"\x00", b"\r", b"\xef\xbb\xbf")), name)
        check(data.endswith(b"\n") and
              (not name.endswith(".sh") or data.startswith(b"#!/system/bin/sh\n")), name)
        entries[name] = data
    entries["skip_mount"] = b""
    for name in FILES:
        entries["payload/" + name] = transform((ROOT / "fixtures" / name).read_bytes())
    return entries


def build():
    reference = os.environ.get("UNLOCK_CN_GMS_ORIGINAL")
    if reference:
        check_reference(Path(reference))
    entries = collect()
    OUTPUT.parent.mkdir(exist_ok=True)
    tmp = OUTPUT.with_suffix(".zip.partial")
    with ZipFile(tmp, "w") as z:
        for name, data in entries.items():
            info = ZipInfo(name, (2026, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (S_IFREG | (0o755 if name in BOOT else 0o644)) << 16
            z.writestr(info, data, compress_type=ZIP_DEFLATED, compresslevel=9)
    with ZipFile(tmp) as z:
        check(z.testzip() is None and z.namelist() == list(entries), "Bad ZIP structure")
        for name, data in entries.items():
            check(z.read(name) == data, "Corrupt entry " + name)
    tmp.replace(OUTPUT)
    digest = sha(OUTPUT.read_bytes())
    OUTPUT.with_suffix(".zip.sha256").write_text(f"{digest}  {OUTPUT.name}\n",
                                                 encoding="ascii", newline="\n")
    print(OUTPUT.name, OUTPUT.stat().st_size, "bytes", digest)


if __name__ == "__main__":
    build()
