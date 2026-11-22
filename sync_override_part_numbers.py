#!/usr/bin/env python3
"""Keeps the "partNumbers" of every watch face layout override in step with its "deviceIds".

The watch face matches overrides on System.getDeviceSettings().partNumber so it does not have to
carry the big PartNumbers table in memory (that table is ~10 kB, which matters on 64-96 kB
watch faces). "deviceIds" stays in the JSON because it is what a human reads; it is ignored at
runtime. Run `make override-part-numbers` after adding a device id to an override.
"""
import glob
import json
import os
import re
import sys

DEVICES = os.environ.get("CIQ_DEVICES", "/Users/robertbuessow/CIQ/Devices")
ENTRY = re.compile(r'(?P<indent>[ \t]*)"deviceIds"\s*:\s*\[(?P<ids>[^\]]*)\]\s*,?'
                   r'(?:\s*"partNumbers"\s*:\s*\[[^\]]*\]\s*,?)?')


def part_numbers(device_id):
    """All numbers a device reports: the worldwide one plus its regional variants."""
    with open(os.path.join(DEVICES, device_id, "compiler.json")) as f:
        c = json.load(f)
    numbers = [c["worldWidePartNumber"]]
    numbers += [p["number"] for p in c["partNumbers"] if p["number"] not in numbers]
    return numbers


def rewrite(match):
    ids = re.findall(r'"([^"]+)"', match.group("ids"))
    numbers = ", ".join('"%s"' % n for i in ids for n in part_numbers(i))
    indent = match.group("indent")
    return '%s"deviceIds": [%s],\n%s"partNumbers": [%s],' % (
        indent, match.group("ids").strip(), indent, numbers)


def main():
    root = os.path.dirname(os.path.abspath(__file__))
    failed = False
    for path in sorted(glob.glob(os.path.join(root, "GlucoseWatchFace", "resources-*", "layout.xml"))):
        text = open(path).read()
        try:
            new = ENTRY.sub(rewrite, text)
        except FileNotFoundError as e:
            print("%s: unknown device (%s)" % (path, e.filename), file=sys.stderr)
            failed = True
            continue
        if new != text:
            open(path, "w").write(new)
            print("updated", os.path.relpath(path, root))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
