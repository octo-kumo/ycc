// A packed record over memory that is not its own: a [byte; N] buffer read and
// written through *T, wide bitmaps, signed big-endian fields, pointer fields and
// packed records passed to functions.
type Wide = bits u64 { lo: 32, mid: 16, flag, _: 14, top };
type Pkt = packed {
    kind: i8,
    seq: i16be,
    total: i32be,
    wide: Wide,
    ptr: *byte,
    ratio: float,
    small: bits u16 { a: 4, b: 4, c: 8 }
};
let buf: [byte; 40] = [0; 40];
let q: *Pkt = ptr_from(ptr_addr(buf.ptr));
q.kind = -3;
q.seq = -2;
q.total = -70000;
q.wide.lo = 0xDEADBEEF;
q.wide.mid = 0xABCD;
q.wide.flag = true;
q.wide.top = true;
q.small.a = 9;
q.small.c = 200;
q.small.b = 3;
q.ratio = 2.5;
q.ptr = ptr_from(ptr_addr(buf.ptr) + 1);
print(sizeof(Pkt) as str + "\n");
print(q.kind as str + " " + q.seq as str + " " + q.total as str + "\n");
print(buf[1] as str + " " + buf[2] as str + " " + buf[3] as str + " " + buf[6] as str + "\n");
print(q.wide.lo as str + " " + q.wide.mid as str + " " + q.wide.flag as str + " " + q.wide.top as str + "\n");
print(q.small.a as str + " " + q.small.b as str + " " + q.small.c as str + "\n");
print((q.ratio * 2.0) as str + " " + *q.ptr as str + "\n");
q.wide.mid = 1;
print(q.wide.lo as str + " " + q.wide.mid as str + " " + q.wide.flag as str + " " + q.wide.top as str + "\n");
q.wide.flag = false;
print(q.wide.mid as str + " " + q.wide.flag as str + " " + q.wide.top as str + "\n");

def bump(p: *Pkt) -> long { p.seq = (p.seq + 1) as i16; p.seq };
def peek(p: Pkt) -> long { p.total };
print(bump(q) as str + " " + peek(q) as str + "\n");
let own: Pkt = { kind: 5, total: 7 };
print(peek(own) as str + " " + own.kind as str + " " + bump(own) as str + "\n");
let w: Wide = { lo: 1, top: true };
print(w.lo as str + " " + w.top as str + " " + sizeof(Wide) as str + "\n");
