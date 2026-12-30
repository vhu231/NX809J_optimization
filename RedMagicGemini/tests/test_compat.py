"""Offline compatibility checks using miniature DEX tables. No phone or APK required."""
from io import BytesIO
from pathlib import Path
import re
import struct
import sys
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import check_systemui as ui
import check_magic as magic


def dex(symbols, literals=(), *, flags=1, parents=None):
    """Construct only the ID and declaration tables read by the inspector, without code."""
    data = bytearray(112)
    data[:8] = b"dex\n039\0"
    strings, types, protos, fields, methods, classes = [], [], [], [], [], []
    parents = ui.SUPERCLASSES if parents is None else parents

    def write(fmt, *args):
        start = len(data)
        data.extend(struct.pack("<" + fmt, *args))
        return start

    def string(value):
        if value not in strings:
            strings.append(value)
        return strings.index(value)

    def type_id(value):
        if value not in types:
            types.append(value)
            string(value)
        return types.index(value)

    for owner in sorted({s[0] for s in symbols}):
        owner_id = type_id(owner)
        parent_id = type_id(parents.get(owner, "Ljava/lang/Object;"))
        groups = [[], []]
        for cls, name, desc in sorted(symbols):
            if cls != owner:
                continue
            if desc.startswith("("):
                args, ret = desc[1:].split(")")
                ids = [type_id(t) for t in re.findall(r"L[^;]+;|[IZ]", args)]
                params = write("I" + "H" * len(ids), len(ids), *ids) if ids else 0
                groups[1].append(len(methods))
                methods.append((owner_id, len(protos), string(name)))
                protos.append((0, type_id(ret), params))
            else:
                groups[0].append(len(fields))
                fields.append((owner_id, type_id(desc), string(name)))
        # All class_data_item values fit a one-byte ULEB128 in these small fixtures.
        offset = write("4B", 0, len(groups[0]), 0, len(groups[1]))
        for is_method, indices in enumerate(groups):
            previous = 0
            for index in indices:
                write("BB", index - previous, flags)
                if is_method:
                    write("B", 1)
                previous = index
        classes.append((owner_id, 1, parent_id, 0, 0, 0, offset, 0))

    for literal in literals:
        string(literal)
    offsets = []
    for value in strings:
        encoded = value.encode("ascii")
        offsets.append((write(f"B{len(encoded)}sx", len(encoded), encoded),))
    tables = [("I", offsets), ("I", [(string(t),) for t in types]), ("III", protos),
              ("HHI", fields), ("HHI", methods), ("8I", classes)]
    for index, (fmt, rows) in enumerate(tables):
        struct.pack_into("<II", data, 56 + 8 * index, len(rows), len(data))
        for row in rows:
            write(fmt, *row)
    return data


def identify(tool, *parts):
    stream = BytesIO()
    with zipfile.ZipFile(stream, "w") as archive:
        for n, part in enumerate(parts, start=1):
            archive.writestr("classes.dex" if n == 1 else f"classes{n}.dex", part)
    return ui.check_apk(stream, tool.PROFILES, magic.missing_constants if tool is magic else None)


LITERALS = {"ShowTransferStation", "clip_data", "com.zte.ai.chat.action.window_drag_feed", "createDragFeedView"}


class CompatTest(unittest.TestCase):
    def test_both_versions(self):
        for version, size in [(16, 16), (17, 17)]:
            self.assertEqual(len(ui.PROFILES[version]), size)
            self.assertEqual(identify(ui, dex(ui.PROFILES[version])), version)
            self.assertEqual(len(magic.PROFILES[version]), 4)
            self.assertEqual(identify(magic, dex(magic.PROFILES[version], LITERALS)), version)

    def test_each_declaration_is_required_exactly_once(self):
        for tool in (ui, magic):
            for required in tool.PROFILES.values():
                for symbol in required:
                    with self.subTest(symbol=symbol):
                        with self.assertRaises(ValueError):
                            identify(tool, dex(required - {symbol}, LITERALS))
                        with self.assertRaises(ValueError):
                            identify(tool, dex([*required, symbol], LITERALS))

    def test_no_cross_version_combinations(self):
        for tool in (ui, magic):
            for version, alternate in ((16, 17), (17, 16)):
                current = tool.PROFILES[version]
                other = tool.PROFILES[alternate] - current
                for alien in other:
                    with self.assertRaises(ValueError):
                        identify(tool, dex(current | {alien}, LITERALS))
                    for marker in current - tool.COMMON:
                        with self.assertRaises(ValueError):
                            identify(tool, dex((current - {marker}) | {alien}, LITERALS))

    def test_new_dispatcher_requires_context_before_bundle(self):
        newer = ui.PROFILES[17]
        overload = (ui.MANAGER, "startAssist", "(Landroid/content/Context;Landroid/os/Bundle;)V")
        swapped = (ui.MANAGER, "startAssist", "(Landroid/os/Bundle;Landroid/content/Context;)V")
        self.assertIn(overload, newer)
        with self.assertRaises(ValueError):
            identify(ui, dex((newer - {overload}) | {swapped}))

    def test_magic_dispatcher_and_window_must_match_the_version(self):
        for version, name, window, factory in [(16, "C", magic.WINDOW16, "e"),
                                                (17, "N", magic.WINDOW17, "i")]:
            api = magic.PROFILES[version]
            self.assertIn((magic.SERVICE, name, "(Landroid/content/Intent;)I"), api)
            self.assertIn((window, factory, f"(){window}"), api)
        # The old service also contains an unrelated N(String) overload.
        old = magic.PROFILES[16] | {(magic.SERVICE, "N", "(Ljava/lang/String;)V")}
        self.assertEqual(identify(magic, dex(old, LITERALS)), 16)

    def test_invalid_members_and_class_hierarchy(self):
        api = ui.PROFILES[17]
        for flags in (2, 9):  # private, public static
            with self.assertRaises(ValueError):
                identify(ui, dex(api, flags=flags))
        for owner in (ui.ADAPT, ui.APP17):
            parents = {**ui.SUPERCLASSES, owner: "Ljava/lang/Object;"}
            with self.assertRaisesRegex(ValueError, "Superclass"):
                identify(ui, dex(api, parents=parents))
        with self.assertRaisesRegex(ValueError, "Duplicate DEX class"):
            identify(ui, dex(api), dex({(ui.APP17, "onCreate", "()V")}))

    def test_magic_constants_must_be_in_the_declaring_dex(self):
        for version in (16, 17):
            api = magic.PROFILES[version]
            windows = {row for row in api if row[0] in (magic.WINDOW16, magic.WINDOW17)}
            view = {"createDragFeedView"}
            self.assertEqual(identify(magic, dex(api - windows, LITERALS - view),
                                      dex(windows, view)), version)
            for literal in LITERALS:
                with self.assertRaisesRegex(ValueError, "missing constants"):
                    identify(magic, dex(api, LITERALS - {literal}), dex(set(), {literal}))


if __name__ == "__main__":
    unittest.main()
