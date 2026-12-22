// `+` on a string auto-stringifies a number, but a `byte` is a character:
// `s + b` and `b + s` add the one-byte string chr(b), so building a string
// from a glyph ramp or a digit table copies characters (the `+=` form is
// t400_str_byte_char.y). `s[i]` yields a byte, which is the shape this file
// is. Before the byte arm the emitter had
// arms for `long`, `float` and `bool` and none for `byte`, which fell
// through to the unknown-operand arm and pushed the byte's *value* where
// `y_str_cat` wants a pointer -- a dereference of 65, and SIGSEGV, with no
// diagnostic anywhere (the checker types the expression as `str`).

// an annotated byte, and the mirror with the byte on the left
let b: byte = 'A';
println("x" + b);
println(b + "x");

// the shape that found it: a lookup table indexed per iteration
let digits = "0123456789";
println("d=" + digits[3]);

let out = "";
let i = 0;
while (i < 5) { out = out + digits[i]; i = i + 1 };
println(out);

// the other sources of a byte the entry lists
let fixed: [byte; 4] = [65; 4];
println("f=" + fixed[1]);
let bs: [byte] = ['Z'];
println("a=" + bs[0]);

// a byte from a call, not a load: the value is the same either way
def pick(n: long) -> byte { digits[n] };
println("c=" + pick(7));

// and the types that already worked, so the whole family is pinned
let n: long = 65;
let f: float = 1.5;
let t: bool = true;
println("n" + n);
println("f" + f);
println("b" + t);
println(n + "n");
println(f + "f");
println(t + "t");