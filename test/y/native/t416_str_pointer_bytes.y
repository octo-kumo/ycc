// A str used as a *T, and ptr_addr of a str, address the string's BYTES (not
// its length header), at every place a value meets a declared pointer type.
type Holder = { p: *byte };
let g: *byte = "global";

def first(p: *byte) -> byte { *p };
def give(s: str) -> *byte { s };
def at(p: *byte, i: long) -> byte { *(p + i) };

let s = "hello";
let t = "ab" + "cd";                     // an owned (heap) string

let p: *byte = s;                        // an annotated let
print(*p as str + " " + *g as str + "\n");
print(first(s) as str + " " + first(t) as str + "\n");   // a parameter
print(*give(t) as str + "\n");         // a return value
print(at(s, 4) as str + " " + at(t, 3) as str + "\n");

let h: Holder = { p: s };                // a record field
print(*h.p as str + "\n");
h.p = t;                                 // a field store
print(*h.p as str + "\n");

let ps: [*byte] = [s, t];                // array elements
ps += "xyz";
print(*ps[0] as str + " " + *ps[1] as str + " " + *ps[2] as str + "\n");

let fv = first;                          // through a function value
print(fv(s) as str + "\n");
def pick(c: bool) -> *byte { if (c) { return s; }; t };
print(*pick(true) as str + " " + *pick(false) as str + "\n");
let lam = (x: *byte) => *x;              // a lambda's parameter
print(lam(t) as str + "\n");

let q: *byte = t;
let pp: **byte = &q;
*pp = s;                                 // a pointee store
print(*q as str + "\n");
q = t;                                   // a plain assignment
print(*q as str + "\n");

// ptr_addr of a str is the address of its first byte, and agrees with the
// coercion and with what syscall writes
let ps0: *byte = s;
print((ptr_addr(s) == ptr_addr(ps0)) as str + "\n");
os_call("y_os_write", 1, ptr_addr(s), 5);
os_call("y_os_write", 1, ptr_addr(t), 4);
os_call("y_os_write", 1, s, 1);
print("\n");

// through a type alias of str
type Name = str;
let nm: Name = "zed";
let pn: *byte = nm;
print(*pn as str + " " + first(nm) as str + "\n");
os_call("y_os_write", 1, ptr_addr(nm), 3);
print("\n");
