#!/usr/bin/env python3
"""src/tools/ui/mkkeys.py KEYSYMDEF.H OUT: the X11 key symbols that are not Unicode already.

OUT is sorted pairs of 16-bit numbers, key then character. Keys under 0x8000 are key
symbols; 0x8000 | accent << 8 | letter is what a dead key and then a letter make."""
import re, struct, sys, unicodedata

table = {}
for line in open(sys.argv[1], encoding="utf-8"):
    m = re.match(r"#define XK_\w+\s+0x([0-9a-f]+)\s*/\*[ (<]*U\+([0-9A-F]{4})\b", line)
    if m and 0x100 < int(m[1], 16) < 0x8000:
        table.setdefault(int(m[1], 16), int(m[2], 16))
# dead_grave 0xfe50 and those after it: the combining mark, and the accent alone
ACCENTS = [(0x300, "`"), (0x301, "´"), (0x302, "^"), (0x303, "~"), (0x304, "¯"), (0x306, "˘"), (0x307, "˙"),
           (0x308, "¨"), (0x30A, "°"), (0x30B, "˝"), (0x30C, "ˇ"), (0x327, "¸"), (0x328, "˛")]
for i, (mark, alone) in enumerate(ACCENTS):
    table[0x8000 | i << 8 | 32] = ord(alone)
    for c in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ":
        one = unicodedata.normalize("NFC", c + chr(mark))
        if len(one) == 1:
            table[0x8000 | i << 8 | ord(c)] = ord(one)
with open(sys.argv[2], "wb") as f:
    for k in sorted(table):
        f.write(struct.pack("<HH", k, table[k]))
print(len(table), "entries")
