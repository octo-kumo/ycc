// sizeof and offsetof are constants of the layout; a fixed-array field reads as a
// pointer to its first element (the array's elements are the record's bytes).
type Sub = packed { a: u8, b: i16 };
type Hdr = packed { magic: u32be, len: u16, tag: [byte; 4], sub: Sub, w: [u16; 3], big: i64 };
print(sizeof(Hdr) as str + " " + sizeof(Sub) as str + "\n");
print(offsetof(Hdr, len) as str + " " + offsetof(Hdr, tag) as str + " " + offsetof(Hdr, sub) as str + " " + offsetof(Hdr, w) as str + " " + offsetof(Hdr, big) as str + "\n");
let h: Hdr = { len: 7, big: 99 };
let t = h.tag;
*t = 65;
*(t + 3) = 90;
let w = h.w;
*(w + 2) = 4000;
print(*h.tag as str + " " + *(h.tag + 3) as str + " " + *(h.w + 2) as str + " " + h.len as str + " " + h.big as str + "\n");
