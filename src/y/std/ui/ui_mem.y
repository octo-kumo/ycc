// std/ui/ui_mem.y -- retained byte buffers shared by the UI modules. Grow on
// demand, keeping their storage out of transient frame and image regions.
export { zeros, addr, peek, poke, room, load8, store8, load32, store32 };

ndef bytes_zero(n: long) -> [byte] = "y_bytes_zero";

/** A new zeroed array of n bytes. */
def zeros(n: long) -> [byte] { bytes_zero(n) }

/** The address of an array's first byte; it is stable until the array grows. */
def addr(a: [byte]) -> long { ptr_addr(&a[0]) }

// Grow pixel buffers a page at a time, not one push per channel.
let blank = zeros(8192);

/** Grow `a` to at least n bytes, at least doubling it. The bytes move. */
def room(a: [byte], n: long) -> void {
    if len(a) >= n { return; }
    heap {
        let want = max(n, len(a) * 2);
        while len(a) + len(blank) <= want { a += blank; }
        while len(a) < want { a += 0 as byte; }
    }
}

def peek(p: long) -> long { let q: *long = ptr_from(p); *q }
def poke(p: long, v: long) -> void { let q: *long = ptr_from(p); *q = v; }
def load8(p: long) -> long { let q: *byte = ptr_from(p); *q as long }
def store8(p: long, v: long) -> void { let q: *byte = ptr_from(p); *q = v as byte; }
def load32(p: long) -> long { let q: *u32 = ptr_from(p); *q as long }
def store32(p: long, v: long) -> void { let q: *u32 = ptr_from(p); *q = v as u32; }
