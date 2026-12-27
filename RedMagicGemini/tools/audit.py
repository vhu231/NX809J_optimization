"""Check this module's final APK. Static inspection only, never runs APK code."""

import argparse
from pathlib import Path
import re
import struct
import subprocess
import sys
from zipfile import BadZipFile, ZipFile


PACKAGE = "dev.nx809j.gemini"
ENTRY = PACKAGE + ".GeminiModule"
SCOPES = {"com.android.systemui", "com.zte.aiassistant"}
BASE = "Lio/github/libxposed/api/XposedModule;"
META = "META-INF/xposed/"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check_archive(apk):
    with ZipFile(apk) as z:
        names = [i.filename for i in z.infolist() if not i.is_dir()]
        require(len(names) == len({n.casefold() for n in names}), "duplicate ZIP entry")
        expected = {META + n for n in ("module.prop", "java_init.list", "scope.list")}
        require({n for n in names if n.lower().startswith(META.lower())} == expected,
                "missing or unexpected META-INF/xposed file")
        require("AndroidManifest.xml" in names and "classes.dex" in names,
                "missing AndroidManifest.xml or classes.dex")
        for name in names:
            lower = name.lower()
            require("\\" not in name and not {"", ".", ".."}.intersection(name.split("/")),
                    f"ambiguous ZIP path: {name}")
            require(not re.search(r"(^|/)xposed_init(?:[./]|$)", lower),
                    f"legacy Xposed entry: {name}")
            if name == "classes.dex":
                continue
            require(not lower.endswith((".dex", ".so", ".jar", ".class")),
                    f"unexpected executable payload: {name}")
            with z.open(name) as f:
                require(f.read(4) not in (b"dex\n", b"cdex", b"\x7fELF"),
                        f"unexpected DEX or ELF payload: {name}")

        def lines(name):
            return [s.strip() for s in z.read(META + name).decode("utf-8").splitlines()
                    if s.strip() and not s.lstrip().startswith(("#", "!"))]

        props = {}
        for line in lines("module.prop"):
            key, sep, value = line.partition("=")
            key = key.strip()
            require(sep and re.fullmatch(r"[A-Za-z0-9_.-]+", key)
                    and key not in props and "\\" not in value,
                    f"invalid or duplicate module.prop key: {key!r}")
            props[key] = value.strip()
        for key, value in (("minApiVersion", "102"), ("targetApiVersion", "102"),
                           ("staticScope", "true")):
            require(props.get(key) == value, f"expected {key}={value}, got {props.get(key)!r}")
        require(lines("java_init.list") == [ENTRY], f"expected exactly one entry: {ENTRY}")
        scopes = lines("scope.list")
        expected_scopes = ", ".join(sorted(SCOPES))
        require(len(scopes) == len(SCOPES) and set(scopes) == SCOPES,
                f"expected each scope exactly once: {expected_scopes}, got {scopes!r}")
        print(f"[OK] libxposed min=102 target=102 staticScope=true scope={expected_scopes}")
        print("[OK] One classes.dex, no legacy entry, extra DEX or native library")
        return z.read("classes.dex")


def check_manifest(apk, aapt2):
    def dump(*args):
        p = subprocess.run([str(aapt2), "dump", *args, str(apk)],
                           capture_output=True, text=True, encoding="utf-8",
                           errors="replace", timeout=60)
        require(p.returncode == 0 and p.stdout.strip(),
                f"aapt2 dump {args[0]} failed: {p.stderr.strip() or p.stdout.strip()}")
        return p.stdout

    badging = dump("badging")
    package = re.findall(r"^package:\s+name='([^']+)'", badging, re.M)
    require(package == [PACKAGE], f"unexpected APK package: {package!r}")
    tree = dump("xmltree", "--file", "AndroidManifest.xml")
    tags = re.findall(r"^\s*E:\s+([^\s(]+)", tree, re.M)
    require(tags.count("manifest") == 1 and tags.count("application") == 1,
            "cannot verify manifest and application in aapt2 XML tree")
    forbidden = {"activity", "activity-alias", "service", "receiver", "provider",
                 "instrumentation", "permission", "permission-tree", "permission-group"}
    for tag in tags:
        require(tag not in forbidden and not tag.startswith("uses-permission"),
                f"unexpected manifest element: {tag}")
    require(not re.search(r"^\s*uses-(?:implied-)?permission", badging, re.M),
            "permission reported by aapt2 badging")
    require(not re.search(r'["\']xposed(?:module|minversion|description|scope)["\']',
                          tree, re.I), "legacy Xposed manifest metadata")
    print(f"[OK] {PACKAGE}, no permissions or application components")


def check_dex(data):
    # Read tables from the DEX header. A type reference alone is not a definition.
    require(len(data) >= 112 and re.fullmatch(rb"dex\n0(?:3[5789]|4[01])\0", data[:8]),
            "unsupported DEX magic")
    size, header_size, endian = struct.unpack_from("<III", data, 32)
    require(size == len(data) and endian == 0x12345678, "invalid DEX size or byte order")
    if data[4:7] == b"041":
        require(header_size == 120 and struct.unpack_from("<II", data, 112) == (size, 0),
                "expected a single DEX in the v041 container")
    else:
        require(header_size == 112, "invalid DEX header size")

    def table(header_offset, fmt):
        count, offset = struct.unpack_from("<II", data, header_offset)
        record = struct.Struct("<" + fmt)
        end = offset + count * record.size
        require(not count or (header_size <= offset and end <= size),
                f"invalid DEX table at header offset {header_offset}")
        return record.iter_unpack(memoryview(data)[offset:end])

    def string_at(offset):
        # Skip utf16_size (ULEB128) and read the zero-terminated MUTF-8 data.
        for i in range(5):
            if data[offset + i] < 128:
                start = offset + i + 1
                raw = data[start:data.index(b"\0", start)]
                return raw.replace(b"\xc0\x80", b"\0").decode("utf-8", "surrogatepass")
        raise ValueError("invalid DEX string length")

    strings = [string_at(s) for s, in table(56, "I")]
    types = [strings[s] for s, in table(64, "I")]
    prefix = "L" + PACKAGE.replace(".", "/") + "/"
    entry = "L" + ENTRY.replace(".", "/") + ";"
    defined = set()
    for cls, flags, base, *_ in table(96, "8I"):
        name = types[cls]
        require(name.startswith(prefix) and name.endswith(";"),
                f"foreign class definition (API, AndroidX or other dependency): {name}")
        require(name not in defined, f"duplicate DEX class: {name}")
        defined.add(name)
        if name == entry:
            require(base != 0xFFFFFFFF and types[base] == BASE, f"{ENTRY} must extend {BASE}")
            require(flags & 1 and not flags & 0x600, f"{ENTRY} must be public and concrete")
    require(entry in defined, f"missing DEX class definition: {ENTRY}")
    print(f"[OK] {ENTRY} extends XposedModule, all {len(defined)} classes in {PACKAGE}")

    # Resolving SystemUI classes through its existing class loader is expected.
    # Reject process launch, native loading and loaders for external bytecode.
    blocked = {
        "Ljava/lang/Runtime;": {"exec", "load", "load0", "loadLibrary", "loadLibrary0"},
        "Ljava/lang/System;": {"load", "loadLibrary"},
        "Ljava/lang/ClassLoader;": {"defineClass"},
        "Landroid/system/Os;": {"execv", "execve", "execvp"},
        "Ldalvik/system/BaseDexClassLoader;": {"<init>", "addDexPath", "addNativePath"},
    }
    for cls, _, method in table(88, "HHI"):
        owner, name = types[cls], strings[method]
        require(name not in blocked.get(owner, ()), f"forbidden method reference: {owner}->{name}")
    loaders = re.compile(r"(?:dalvik[./]system[./](?:DexClassLoader|PathClassLoader|"
                         r"InMemoryDexClassLoader|DelegateLastClassLoader|DexFile)|"
                         r"java[./](?:net[./]URLClassLoader|lang[./]ProcessBuilder))\b")
    command = re.compile(r"(?:^|[\s;&|])(?:/[^\s]*/)?(?:adb(?:\.exe)?|su)(?:\s|$)", re.I)
    for s in strings:
        require(not loaders.search(s), f"process or dynamic loader reference: {s[:120]!r}")
        require(not command.search(s), f"adb/su command string: {s[:120]!r}")
    print("[OK] No flagged process, adb/su or dynamic loading references")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("aapt2", type=Path)
    args = parser.parse_args()
    try:
        apk = args.apk.resolve(strict=True)
        aapt2 = args.aapt2.resolve(strict=True)
        dex = check_archive(apk)
        check_manifest(apk, aapt2)
        check_dex(dex)
    except (OSError, ValueError, IndexError, KeyError, BadZipFile, struct.error,
            RuntimeError, subprocess.SubprocessError) as exc:
        print(f"[FAIL] {exc}", file=sys.stderr)
        return 1
    print(f"[PASS] Static APK audit: {apk.name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
