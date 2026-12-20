"""Regenerate the terminal property ranges using ICU 77 (Unicode 16)."""
import ctypes
import pathlib

prop = ctypes.CDLL("libicuuc.so.77").u_getIntPropertyValue_77
prop.argtypes = (ctypes.c_int32, ctypes.c_int32)
ranges = bytearray()
last = -1
for cp in range(0x110000):
    gcb = prop(cp, 0x1012)
    incb = prop(cp, 0x101A)
    pict = prop(cp, 64)
    wide = prop(cp, 0x1004) in (3, 5) or prop(cp, 58)
    flags = gcb | incb << 5 | pict << 7 | wide << 8
    if flags != last:
        ranges += cp.to_bytes(3, "little") + flags.to_bytes(2, "little")
        last = flags
pathlib.Path("src/y/std/tui.unicode").write_bytes(ranges)
