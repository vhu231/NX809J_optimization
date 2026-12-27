#!/usr/bin/env python3
"""Offline extraction for the NX809J EA 11.0.12MR2 Google base APK. Python 3.11+."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile
import zlib


# This is intentionally not a generic super.img reader. Match the complete
# primary liblp header + tables before using the reviewed product_a extents.
LP_OFFSET = 12288
LP_BYTES = 256 + 1560
LP_SHA = "1b2cc9768a3a1cc78adfac6b8ec948bf815d17bdc196acc17d3d27c3214a113a"
SUPER_SIZE = 19327352832
PRODUCT_EXTENTS = (
    (307232768, 2151153664),
    (10248257536, 1572864),
    (10273947648, 150331392),
)
PRODUCT_SIZE = sum(length for _, length in PRODUCT_EXTENTS)
PRODUCT_SHA = "e24e69103fa2efb7d9a68e913251b9d58ceb79f165fb8523504f3081e9024225"
APK_SIZE = 297743474
APK_SHA = "1d76450fc418b3852610555cb9fb847b1ec91475495e23b4b3e53e6ab0afb65d"
ZIP_ENTRY = "view/apps/Velvet/Velvet.apk"


def verify(stream, size, sha, label):
    stream.seek(0, os.SEEK_END)
    if stream.tell() != size:
        raise ValueError(f"{label} size mismatch")
    stream.seek(0)
    if hashlib.file_digest(stream, "sha256").hexdigest() != sha:
        raise ValueError(f"{label} SHA-256 mismatch")
    stream.seek(0)


def copy_bytes(src, dst, size):
    while size:
        block = src.read(min(size, 4 * 1024 * 1024))
        if not block:
            raise ValueError("Truncated input")
        dst.write(block)
        size -= len(block)


def from_zip(src, dst):
    # Never unpack the archive or run installer scripts.
    with zipfile.ZipFile(src) as archive:
        entries = [i for i in archive.infolist() if i.filename == ZIP_ENTRY]
        if len(entries) != 1:
            raise ValueError("Expected one embedded Velvet.apk in a full local ZIP")
        entry = entries[0]
        if entry.flag_bits & 1 or entry.file_size != APK_SIZE:
            raise ValueError("Encrypted or incompatible APK entry")
        if entry.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
            raise ValueError("Unsupported ZIP compression")
        with archive.open(entry) as member:
            copy_bytes(member, dst, APK_SIZE)


def dump_product(product, dst, tool):
    verify(product, PRODUCT_SIZE, PRODUCT_SHA, "EA product_a")
    fd = product.fileno()
    command = [tool, "--cat", "--path=/priv-app/Velvet/Velvet.apk", f"/proc/self/fd/{fd}"]
    with subprocess.Popen(command, stdout=subprocess.PIPE, pass_fds=(fd,)) as process:
        try:
            copy_bytes(process.stdout, dst, APK_SIZE)
            if process.stdout.read(1):
                raise ValueError("Oversized dump.erofs output")
            if process.wait():
                raise ValueError("dump.erofs failed")
        except BaseException:
            if process.poll() is None:
                process.kill()
            raise


def extract(src, dst, tool):
    magic = src.read(4)
    if magic == b"PK\x03\x04":
        from_zip(src, dst)
        return
    if magic == b"\x3a\xff\x26\xed":
        raise ValueError("Android sparse image. Use the reviewed raw EA super.img")
    src.seek(1024)
    product = src.read(4) == b"\xe2\xe1\xf5\xe0"
    if not product:
        src.seek(LP_OFFSET)
        header = src.read(LP_BYTES)
        if os.fstat(src.fileno()).st_size != SUPER_SIZE or hashlib.sha256(header).hexdigest() != LP_SHA:
            raise ValueError("Not the reviewed EA super.img, product_a.erofs or a full module ZIP")
    if not sys.platform.startswith("linux") or not Path("/proc/self/fd").is_dir():
        raise ValueError("Image extraction requires Linux or WSL with /proc")
    binary = shutil.which(tool)
    if not binary:
        raise ValueError("Install dump.erofs with --cat support or provide --dump-erofs PATH")
    if product:
        dump_product(src, dst, binary)
    else:
        with tempfile.TemporaryFile() as image:
            for offset, size in PRODUCT_EXTENTS:
                src.seek(offset)
                copy_bytes(src, image, size)
            dump_product(image, dst, binary)


def save(source, output, tool="dump.erofs"):
    if not source.is_file():
        raise ValueError("Input must be a regular file")
    if not output.parent.is_dir():
        raise ValueError("The output directory must already exist")
    if os.path.lexists(output):
        raise FileExistsError("Output already exists")
    # Publish only verified bytes. Exclusive link (POSIX) and non-replacing
    # rename (Windows) also refuse an output created during extraction.
    with tempfile.TemporaryDirectory(dir=output.parent, prefix=".velvet-") as temp:
        staged = Path(temp) / "payload"
        with source.open("rb") as src, staged.open("x+b") as dst:
            extract(src, dst, tool)
            verify(dst, APK_SIZE, APK_SHA, "Velvet.apk")
        if os.name == "nt":
            os.rename(staged, output)
        else:
            os.link(staged, output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Raw EA super.img, product_a.erofs or full local ZIP")
    parser.add_argument("output", type=Path, help="New path for Velvet.apk")
    parser.add_argument("--dump-erofs", default="dump.erofs", help="Path to the Linux dump.erofs utility")
    args = parser.parse_args()
    try:
        save(args.source, args.output, args.dump_erofs)
    except FileExistsError:
        parser.exit(1, "Refusing to overwrite an existing output.\n")
    except OSError as error:
        parser.exit(1, f"File operation failed: {error.strerror or type(error).__name__}\n")
    except (ValueError, zipfile.BadZipFile, zlib.error, RuntimeError, EOFError) as error:
        parser.exit(1, f"Extraction failed: {error}\n")
    print(f"Velvet.apk verified: {APK_SIZE} bytes, SHA-256 {APK_SHA}")


if __name__ == "__main__":
    main()
