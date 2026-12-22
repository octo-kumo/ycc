// Sized-integer pointers wherever a pointer type goes: a record field, a
// parameter, an array element; stores narrow, loads widen by sign, comparison and
// subtraction work as for any pointer. (`*p += 1` is not an expression for any
// pointer type, so there is no compound assignment to test.) A pointer variable
// steps by its target's width under ++ -- += -=.
type Hdr = { p: *u16, q: *i32be };
let buf: [byte; 16] = [0; 16];
def at(off: long) -> long { ptr_addr(buf.ptr) + off };
def rd(p: *u32) -> long { *p };
def wr(p: *i16, v: long) -> long { *p = v as i16; *p };
let p: *u16 = ptr_from(at(0));
*p = 250;
print(*p as str + "\n");
print(*p as str + "\n");
let h: Hdr = { p: p, q: ptr_from(at(8)) };
*h.q = -3;
print(*h.q as str + " " + buf[8] as str + " " + buf[11] as str + "\n");
print(rd(ptr_from(at(0))) as str + "\n");
print(wr(ptr_from(at(4)), 40000) as str + "\n");
let ps: [*u16] = [p, p + 1];
print((ptr_addr(ps[1]) - ptr_addr(ps[0])) as str + "\n");
let x = *p + *h.q;
print(x as str + "\n");
print(*(p + 2) as str + "\n");
print((p == p) as str + " " + (p < p + 1) as str + "\n");

let base = ptr_addr(buf.ptr);
let sp: *u16 = ptr_from(base);
sp++;
print((ptr_addr(sp) - base) as str + "\n");
sp += 3;
print((ptr_addr(sp) - base) as str + "\n");
sp--;
print((ptr_addr(sp) - base) as str + "\n");
sp -= 2;
print((ptr_addr(sp) - base) as str + "\n");
let sq: *u32 = ptr_from(base);
sq++;
sq += 2;
print((ptr_addr(sq) - base) as str + "\n");
let sr: *i8 = ptr_from(base);
sr += 5;
print((ptr_addr(sr) - base) as str + "\n");
print((len(h as str) > 0) as str + " " + (len(ps as str) > 0) as str + "\n");
