"""Check Magic Assistant drag-window declarations and DEX constants offline."""
import argparse
from collections import Counter
import hashlib
from pathlib import Path
import re
import struct
import zipfile

from check_systemui import declarations


PROVIDER = "Lcom/zte/aiassistant/provider/DragDropContentProvider;"
SERVICE = "Lcom/zte/aiassistant/service/FloatService;"
WINDOW = "Lcom/zte/aiassistant/ui/view/FloatingDragWindow;"
REQUIRED = {
    (PROVIDER, "call", "(Ljava/lang/String;Ljava/lang/String;Landroid/os/Bundle;)Landroid/os/Bundle;"),
    (SERVICE, "C", "(Landroid/content/Intent;)I"),
    (SERVICE, "onStartCommand", "(Landroid/content/Intent;II)I"),
    (WINDOW, "e", f"(){WINDOW}"),
}
CONSTANTS = {
    PROVIDER: {"ShowTransferStation", "clip_data"},
    SERVICE: {"com.zte.ai.chat.action.window_drag_feed"},
    WINDOW: {"createDragFeedView"},
}


def missing_constants(dex, owners):
    # Check exact string_ids in the DEX containing each declaration. All expected
    # literals are ASCII and shorter than 128 UTF-16 units (one-byte ULEB128).
    expected = {s for owner in owners for s in CONSTANTS[owner]}
    encoded = {bytes([len(s)]) + s.encode("ascii") + b"\0": s for s in expected}
    count, start = struct.unpack_from("<II", dex, 56)
    for offset, in struct.iter_unpack("<I", memoryview(dex)[start:start + 4 * count]):
        if dex[offset] < 128:
            item = dex[offset:offset + dex[offset] + 2]
            if item in encoded:
                expected.discard(encoded[item])
                if not expected:
                    break
    return expected


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    apk = parser.parse_args().apk
    hits = Counter()
    failed = False
    with zipfile.ZipFile(apk) as archive:
        for item in archive.infolist():
            if not re.fullmatch(r"classes[0-9]*\.dex", item.filename):
                continue
            dex = archive.read(item)
            matches = [d for d in declarations(dex, CONSTANTS) if d in REQUIRED]
            if not matches:
                continue
            hits.update(matches)
            for owner, name, desc in matches:
                print(f"{item.filename}: {owner}->{name}{desc}")
            for value in sorted(missing_constants(dex, {d[0] for d in matches})):
                print(f"{item.filename}: missing constant {value!r}")
                failed = True
    for declaration in sorted(REQUIRED):
        if hits[declaration] != 1:
            print(f"Expected one declaration, found {hits[declaration]}:", *declaration)
            failed = True
    if failed:
        raise SystemExit(1)
    with apk.open("rb") as stream:
        print("Magic Assistant SHA-256", hashlib.file_digest(stream, "sha256").hexdigest())
    print(f"Magic Assistant: {len(REQUIRED)} public method descriptors and their DEX constants match.")
    print("This checks declarations and string tables only, not control flow or runtime behavior.")


if __name__ == "__main__":
    main()
