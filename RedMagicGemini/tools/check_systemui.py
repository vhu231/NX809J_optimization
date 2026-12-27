"""Check SystemUI declarations directly in DEX. Never copies APK contents to disk."""
from pathlib import Path
import argparse
import hashlib
import re
import struct
import zipfile


COMP = "Landroid/content/ComponentName;"
BUNDLE = "Landroid/os/Bundle;"
NAVI = "Lcom/zte/feature/navigationbar/NavigationBarZte;"
CIRCLE = "Lcom/zte/feature/navigationbar/CircleToSearch;"
ADAPT = "Lcom/zte/adapt/mifavor/navbar/AssistManagerAdapt;"
BASE = "Lcom/zte/base/ClassAdaptor;"
MANAGER = "Lcom/android/systemui/assist/AssistManager;"

REQUIRED = {
    "Lcom/android/systemui/SystemUIApplication;": {"onCreate": "()V"},
    ADAPT: {
        "getAssistInfoForUser": f"({COMP}){COMP}",
        "handleStartAssist": f"({BUNDLE}Landroid/content/Context;)Z",
        "navigationBarZte": NAVI,
    },
    BASE: {
        "getOwner": "()Ljava/lang/Object;",
        "enabled": "()Z",
        "mfvAbroadEnabled": "()Z",
    },
    MANAGER: {
        "getAssistInfoForUser": f"(I){COMP}",
        "getAssistInfo": f"(){COMP}",
        "getVoiceInteractorComponentName": f"(){COMP}",
        "isDeviceProvisioned": "()Z",
        "startAssist": f"({BUNDLE})V",
        "startVoiceInteractor": f"({BUNDLE})V",
    },
    NAVI: {"isHomeHandleTriggerAssistantEnable": "()Z", "circleToSearch": CIRCLE},
    CIRCLE: {"circleToSearchFeatureEnable": "Z"},
}


def declarations(dex, owners=REQUIRED):
    if not dex.startswith(b"dex\n"):
        raise ValueError("expected Android DEX")

    def uint(offset):
        return struct.unpack_from("<I", dex, offset)[0]

    def uleb(offset):
        result = 0
        for shift in range(0, 35, 7):
            part = dex[offset]
            result |= (part & 127) << shift
            offset += 1
            if part < 128:
                return result, offset
        raise ValueError("invalid ULEB128")

    def string(index):
        _, start = uleb(uint(uint(60) + index * 4))
        return dex[start:dex.index(b"\0", start)].decode("utf8", "replace")

    def type_name(index):
        return string(uint(uint(68) + index * 4))

    def prototype(index):
        _, ret, params = struct.unpack_from("<III", dex, uint(76) + 12 * index)
        args = () if not params else struct.unpack_from("<%dH" % uint(params), dex, params + 4)
        return "(" + "".join(map(type_name, args)) + ")" + type_name(ret)

    for i in range(uint(96)):
        definition = uint(100) + 32 * i
        owner = type_name(uint(definition))
        if owner not in owners:
            continue
        if owner == ADAPT and type_name(uint(definition + 8)) != BASE:
            raise ValueError("AssistManagerAdapt superclass changed")
        offset = uint(definition + 24)
        if not offset:
            continue
        sizes = []
        for _ in range(4):
            count, offset = uleb(offset)
            sizes.append(count)
        for group, count in enumerate(sizes):
            index = 0
            for _ in range(count):
                delta, offset = uleb(offset)
                flags, offset = uleb(offset)
                index += delta
                method = group >= 2
                if method:
                    _, offset = uleb(offset)
                if not flags & 1 or flags & 8:  # public instance members only
                    continue
                table = uint(92 if method else 84)
                _, descriptor, name = struct.unpack_from("<HHI", dex, table + 8 * index)
                yield owner, string(name), prototype(descriptor) if method else type_name(descriptor)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("systemui", type=Path)
    apk = parser.parse_args().systemui
    required = {(c, name, desc) for c, members in REQUIRED.items() for name, desc in members.items()}
    missing = required.copy()
    with zipfile.ZipFile(apk) as archive:
        for item in archive.namelist():
            if re.fullmatch(r"classes[0-9]*\.dex", item):
                missing.difference_update(declarations(archive.read(item)))
    if missing:
        for symbol in sorted(missing):
            print("Missing or changed:", *symbol)
        raise SystemExit(1)
    with apk.open("rb") as stream:
        print("SystemUI SHA-256", hashlib.file_digest(stream, "sha256").hexdigest())
    print(f"SystemUI: {len(required)} public field and method descriptors match.")
    print("This check verifies declarations, not runtime behavior.")


if __name__ == "__main__":
    main()
