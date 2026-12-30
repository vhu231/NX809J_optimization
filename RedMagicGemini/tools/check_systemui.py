"""Identify the Android 16 or 17 SystemUI interface directly in the APK's DEX files."""
from collections import Counter
from pathlib import Path
import argparse
import hashlib
import re
import struct
import zipfile


COMP = "Landroid/content/ComponentName;"
BUNDLE = "Landroid/os/Bundle;"
CONTEXT = "Landroid/content/Context;"
APP16 = "Lcom/android/systemui/SystemUIApplication;"
APP17 = "Lcom/android/systemui/application/impl/SystemUIApplicationImpl;"
NAVI = "Lcom/zte/feature/navigationbar/NavigationBarZte;"
CIRCLE = "Lcom/zte/feature/navigationbar/CircleToSearch;"
ADAPT = "Lcom/zte/adapt/mifavor/navbar/AssistManagerAdapt;"
BASE = "Lcom/zte/base/ClassAdaptor;"
MANAGER = "Lcom/android/systemui/assist/AssistManager;"

SUPERCLASSES = {
    ADAPT: BASE,
    APP16: "Landroid/app/Application;",
    APP17: "Lcom/android/systemui/application/SystemUIApplication;",
}

COMMON = {
    (ADAPT, "getAssistInfoForUser", f"({COMP}){COMP}"),
    (ADAPT, "handleStartAssist", f"({BUNDLE}{CONTEXT})Z"),
    (ADAPT, "navigationBarZte", NAVI),
    (BASE, "getOwner", "()Ljava/lang/Object;"),
    (BASE, "enabled", "()Z"),
    (BASE, "mfvAbroadEnabled", "()Z"),
    (MANAGER, "getAssistInfoForUser", f"(I){COMP}"),
    (MANAGER, "getAssistInfo", f"(){COMP}"),
    (MANAGER, "getVoiceInteractorComponentName", f"(){COMP}"),
    (MANAGER, "isDeviceProvisioned", "()Z"),
    (MANAGER, "startAssist", f"({BUNDLE})V"),
    (NAVI, "isHomeHandleTriggerAssistantEnable", "()Z"),
    (NAVI, "circleToSearch", CIRCLE),
    (CIRCLE, "circleToSearchFeatureEnable", "Z"),
}
PROFILES = {
    16: COMMON | {
        (APP16, "onCreate", "()V"),
        (MANAGER, "startVoiceInteractor", f"({BUNDLE})V"),
    },
    17: COMMON | {
        (APP17, "onCreate", "()V"),
        # The Bundle-only entry now delegates to the overload that calls the OEM adapter.
        (MANAGER, "startAssist", f"({CONTEXT}{BUNDLE})V"),
        (MANAGER, "startVoiceInteractor", f"({CONTEXT}{BUNDLE})V"),
    },
}


def declarations(dex, owners=None, seen=None):
    if not dex.startswith(b"dex\n"):
        raise ValueError("expected Android DEX")
    if owners is None:
        owners = {owner for symbols in PROFILES.values() for owner, _, _ in symbols}
    if seen is None:
        seen = set()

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
        if owner in seen:
            raise ValueError(f"Duplicate DEX class: {owner}")
        seen.add(owner)
        if owner in SUPERCLASSES and type_name(uint(definition + 8)) != SUPERCLASSES[owner]:
            raise ValueError(f"Superclass changed: {owner}")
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
                declaring, descriptor, name = struct.unpack_from("<HHI", dex, table + 8 * index)
                if type_name(declaring) != owner:
                    raise ValueError(f"Invalid DEX member owner: {owner}")
                yield owner, string(name), prototype(descriptor) if method else type_name(descriptor)


def check_apk(apk, profiles, missing_constants=None):
    """Match one complete interface, including the absence of other versions' markers."""
    known = set().union(*profiles.values())
    owners = {symbol[0] for symbol in known}
    seen = set()
    hits = Counter()
    with zipfile.ZipFile(apk) as archive:
        for item in archive.infolist():
            if not re.fullmatch(r"classes[0-9]*\.dex", item.filename):
                continue
            dex = archive.read(item)
            matches = [d for d in declarations(dex, owners, seen) if d in known]
            hits.update(matches)
            if matches and missing_constants is not None:
                missing = missing_constants(dex, {d[0] for d in matches})
                if missing:
                    raise ValueError(f"{item.filename}: missing constants {sorted(missing)}")

    issues = []
    for version, required in profiles.items():
        if hits == Counter(required):
            return version
        errors = []
        for symbol in sorted(known):
            expected = int(symbol in required)
            if hits[symbol] != expected:
                owner, name, desc = symbol
                errors.append(f"{owner}->{name}{desc} (found {hits[symbol]}, expected {expected})")
        issues.append(f"Android {version}: " + ", ".join(errors))
    raise ValueError("No complete, unambiguous interface.\n" + "\n".join(issues))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("systemui", type=Path)
    apk = parser.parse_args().systemui
    try:
        version = check_apk(apk, PROFILES)
    except (OSError, ValueError, IndexError, struct.error, zipfile.BadZipFile) as exc:
        parser.error(str(exc))
    with apk.open("rb") as stream:
        print("SystemUI SHA-256", hashlib.file_digest(stream, "sha256").hexdigest())
    print(f"SystemUI: Android {version} interface, {len(PROFILES[version])} public descriptors match.")
    print("This check verifies declarations, not runtime behavior.")


if __name__ == "__main__":
    main()
