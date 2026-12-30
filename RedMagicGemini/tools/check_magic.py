"""Check Magic Assistant drag-window declarations and DEX constants offline."""
import argparse
import hashlib
from pathlib import Path
import struct
import zipfile

from check_systemui import check_apk


PROVIDER = "Lcom/zte/aiassistant/provider/DragDropContentProvider;"
SERVICE = "Lcom/zte/aiassistant/service/FloatService;"
WINDOW16 = "Lcom/zte/aiassistant/ui/view/FloatingDragWindow;"
WINDOW17 = "Lcom/zte/aiassistant/floatWindow/FloatingDragWindow;"
COMMON = {
    (PROVIDER, "call", "(Ljava/lang/String;Ljava/lang/String;Landroid/os/Bundle;)Landroid/os/Bundle;"),
    (SERVICE, "onStartCommand", "(Landroid/content/Intent;II)I"),
}
PROFILES = {
    16: COMMON | {
        (SERVICE, "C", "(Landroid/content/Intent;)I"),
        (WINDOW16, "e", f"(){WINDOW16}"),
    },
    17: COMMON | {
        (SERVICE, "N", "(Landroid/content/Intent;)I"),
        (WINDOW17, "i", f"(){WINDOW17}"),
    },
}
CONSTANTS = {
    PROVIDER: {"ShowTransferStation", "clip_data"},
    SERVICE: {"com.zte.ai.chat.action.window_drag_feed"},
    WINDOW16: {"createDragFeedView"},
    WINDOW17: {"createDragFeedView"},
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
    try:
        version = check_apk(apk, PROFILES, missing_constants)
    except (OSError, ValueError, IndexError, struct.error, zipfile.BadZipFile) as exc:
        parser.error(str(exc))
    for owner, name, desc in sorted(PROFILES[version]):
        print(f"{owner}->{name}{desc}")
    with apk.open("rb") as stream:
        print("Magic Assistant SHA-256", hashlib.file_digest(stream, "sha256").hexdigest())
    print(f"Magic Assistant: Android {version} interface, {len(PROFILES[version])} public methods and DEX constants match.")
    print("This checks declarations and string tables only, not control flow or runtime behavior.")


if __name__ == "__main__":
    main()
