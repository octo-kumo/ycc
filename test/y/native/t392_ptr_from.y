// ptr_from(n) is the inverse of ptr_addr: the pointer whose address is n.
// The pointee type comes from the annotation or the parameter it meets.
let w: long = 0;
let a = ptr_addr(&w);

let p: *long = ptr_from(a);
*p = 42;
print(w as str + " " + *p as str + "\n");
print((ptr_addr(p) == a) as str + "\n");

// a byte view of the same word, and arithmetic on a pointer made from a long
let q: *byte = ptr_from(a);
print(*q as str + "\n");
let q1: *byte = ptr_from(a + 1);
*q1 = 1;
print(w as str + "\n");
print((q1 - q) as str + "\n");

// as an argument, and as a byte-sized integer
def peek(p: *long) -> long { *p };
print(peek(ptr_from(a)) as str + "\n");
let b: byte = 7;
let r: *long = ptr_from(ptr_addr(&w) + b - b);
print(*r as str + "\n");
