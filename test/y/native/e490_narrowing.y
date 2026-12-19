// expect-error: let 'bad': expected byte, got long
// expect-error: let 'precision': expected float, got long
// expect-error: let 'rounded': expected float, got long
// expect-error: let 'signed': expected i16, got u16
// expect-error: let 'fraction': expected bigint, got float
// expect-error: let 'small': expected long, got bigint
// expect-error: 'take' arg 0: expected byte, got long
// expect-error: 'give' body: expected byte, got long
// expect-error: 'return': expected byte, got long
// expect-error: array element: expected byte, got long
// expect-error: '+' left operand: expected float, got long
// expect-error: store through pointer: expected u32, got long
// expect-error: let 'down': expected
// expect-error: 'circle' arg 0: expected
// expect-error: 'narrow' body: expected
let n = 1;
let bad: byte = 256;
let precision: float = n;
let rounded: float = 9007199254740993;
let signed: i16 = 1 as u16;
let fraction: bigint = 3.75;
let small: long = 42n;
def take(x: byte) -> long { x }
take(n);
def give(x: long) -> byte { x }
def early(x: long) -> byte { return x; }
let data: [byte] = [1, n];
print(n + 1.0);
let p: *u32 = ptr_from(0);
*p = n;
type Circle = { r: long };
type Square = { w: long };
type Shape = Circle | Square;
let s: Shape = { w: 1 };
let down: Circle = s;
def circle(c: Circle) -> long { c.r }
circle(s);
def narrow(v: Shape) -> Circle { v }
