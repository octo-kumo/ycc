// Packed records: `type T = packed { .. }` lays fields out in order with no padding,
// `bits u8 { a, b, mode: 3, _: 2 }` carves one integer into bits from the low end
// (a bare name is one bit and reads as a bool). A value is the address of its bytes;
// a literal makes a zeroed block, and `*Hdr` is the same address.
type Flags = bits u8 { ready, error, done, mode: 3, _: 2 };
type Sub = packed { a: u8, b: i16 };
type Hdr = packed {
    magic: u32be,
    len: u16,
    flags: Flags,
    sub: Sub,
    big: i64,
    ok: bool,
    next: *byte
};
let h: Hdr = { magic: 0xCAFEBABE, len: 513, flags: { ready: true, mode: 5 }, sub: { a: 7, b: -2 }, big: -1, ok: true };
print(h.magic as str + "\n");
print(h.len as str + "\n");
print(h.flags.ready as str + " " + h.flags.error as str + " " + h.flags.mode as str + "\n");
print(h.sub.a as str + " " + h.sub.b as str + "\n");
print(h.big as str + " " + h.ok as str + "\n");
h.flags.error = true;
h.flags.mode = 2;
h.flags.ready = false;
print(h.flags.ready as str + " " + h.flags.error as str + " " + h.flags.mode as str + "\n");
h.len = 0x1234;
h.sub.b = 300;
print(h.len as str + " " + h.sub.b as str + "\n");
let raw: *byte = ptr_from(ptr_addr(h));
print(*raw as str + " " + *(raw + 1) as str + " " + *(raw + 2) as str + " " + *(raw + 3) as str + " " + *(raw + 4) as str + " " + *(raw + 5) as str + "\n");
let p: *Hdr = h;
print(p.len as str + "\n");
p.len = 9;
print(h.len as str + "\n");
