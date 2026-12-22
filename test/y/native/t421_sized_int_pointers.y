// Sized integers (i8 i16 u16 i32 u32, the 16/32/64-bit ones also with a `be`
// suffix) retain their width: `*p` is sign- or zero-extended in a register,
// `*p = v` stores the low bytes, pointer arithmetic steps by the width, and a
// big-endian target swaps on the way in and out. Memory is a [byte; 16].
let buf: [byte; 16] = [0; 16];
def at(off: long) -> long { ptr_addr(buf.ptr) + off };
let w32: *u32 = ptr_from(at(0));
let s32: *i32 = ptr_from(at(0));
let w16: *u16 = ptr_from(at(4));
let s16: *i16 = ptr_from(at(4));
let s8: *i8 = ptr_from(at(6));
let b32: *u32be = ptr_from(at(8));
let b16: *i16be = ptr_from(at(12));
let b64: *u64be = ptr_from(at(0));
*w32 = 0xFFFFFFFE;
print(*w32 as str + "\n");
print(*s32 as str + "\n");
*w16 = 65535;
print(*w16 as str + "\n");
print(*s16 as str + "\n");
*s8 = 200 as i8;
print(*s8 as str + "\n");
print(buf[6] as str + "\n");
*b32 = 0x01020304;
print(buf[8] as str + " " + buf[9] as str + " " + buf[10] as str + " " + buf[11] as str + "\n");
print(*b32 as str + "\n");
*b16 = -2;
print(buf[12] as str + " " + buf[13] as str + "\n");
print(*b16 as str + "\n");
*s32 = -5;
print(*s32 as str + "\n");
print(*w32 as str + "\n");
let q = w16 + 1;
print((ptr_addr(q) - ptr_addr(w16)) as str + "\n");
print((q - w16) as str + "\n");
print(((w32 + 3) - w32) as str + "\n");
*b64 = 0x0102030405060708;
print(buf[0] as str + " " + buf[7] as str + "\n");
print(*b64 as str + "\n");
