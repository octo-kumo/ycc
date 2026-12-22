// std/ui/ui_mem.y -- the raw memory the ui modules share. Everything that lasts is a
// byte array made once at start-up (or grown by doubling between frames) and used
// through its address, so a running program never allocates.
export { zeros, addr, peek, poke, room, load8, store8, load32, store32 };

ndef bytes_zero(n: long) -> [byte] = "y_bytes_zero";

/** A new zeroed array of n bytes. */
def zeros(n: long) -> [byte] { bytes_zero(n) }

/** The address of an array's first byte; it is stable until the array grows. */
def addr(a: [byte]) -> long { ptr_addr(&a[0]) }

/** Grow `a` to at least n bytes, at least doubling it. The bytes move. */
def room(a: [byte], n: long) -> void {
    if len(a) >= n { return; }
    let want = max(n, len(a) * 2);
    while len(a) < want { a += 0 as byte; }
}

def peek(p: long) -> long { let q: *long = ptr_from(p); *q }
def poke(p: long, v: long) -> void { let q: *long = ptr_from(p); *q = v; }
def load8(p: long) -> long { let q: *byte = ptr_from(p); *q as long }
def store8(p: long, v: long) -> void { let q: *byte = ptr_from(p); *q = v as byte; }
def load32(p: long) -> long { let q: *u32 = ptr_from(p); *q as long }
def store32(p: long, v: long) -> void { let q: *u32 = ptr_from(p); *q = v as u32; }
