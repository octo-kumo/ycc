// byte: an 8-bit unsigned integer. [byte] arrays are PACKED — one byte per
// element, not one machine word.
let s = "Hello";
let b = bytes(s);
println(len(b));
println(b[0]);
println(b[4]);
println(from_bytes(b));
println(b as str);

// byte widens to long in arithmetic, and long narrows at annotated sites
let first: byte = b[0];
let sum = first + 1;
println(sum);
println(first);

// an array literal adopts the annotated element type
let lit: [byte] = [104, 105, 33];
println(from_bytes(lit));
println(lit as str);
println(len(lit));

// every array operation is width-aware: index, assign, slice, foreach,
// push, equality, join
lit[0] = 72;
println(from_bytes(lit));
println(from_bytes(lit[0:2]));
println(from_bytes(lit[1:]));
foreach (x in lit) { print(x as str + " "); };
print("\n");
println(join(lit, "-"));

let same: [byte] = [72, 105, 33];
println(lit == same);
let diff: [byte] = [72, 105];
println(lit == diff);

// push grows a packed array correctly across a reallocation
let acc: [byte] = [];
let i = 0;
while (i < 40) {
    acc += (97 + i % 26) as byte;
    i = i + 1;
};
println(len(acc));
println(from_bytes(acc));

// [v; n] with a byte element type (fixed arrays are native-only syntax,
// so this file is checked against its .expected, not against the VM)
let zeros: [byte; 4] = [0; 4];
println(zeros as str);
zeros[2] = 255;
println(zeros as str);

// round trip through a function boundary
def upper(src: [byte]) -> [byte] {
    let out: [byte] = [];
    let j = 0;
    while (j < len(src)) {
        let c = src[j];
        if (c >= 97) { if (c <= 122) { c = (c - 32) as byte; }; };
        out += c;
        j = j + 1;
    };
    out
};
println(from_bytes(upper(bytes("mixed Case 123"))));

// values above 127 stay unsigned
let high: [byte] = [200, 255, 128];
println(high as str);
println(high[1]);

// grow across many reallocations and verify every element survives
let big: [byte] = [];
let k = 0;
while (k < 5000) { big += ((k % 255) + 1) as byte; k = k + 1; };
println(len(big));
let ok = true;
k = 0;
while (k < 5000) {
    if (big[k] != (k % 255) + 1) { ok = false; };
    k = k + 1;
};
println(ok);
println(big[1000:1006] as str);

// round trip through str is lossless for NUL-free data (an embedded 0
// would truncate in the VM, whose str is a C string — see NATIVE.md)
println(len(bytes(from_bytes(big))));
println(bytes(from_bytes(big)) == big);

// empty and single-element edges
let e: [byte] = [];
println(len(e));
println(e as str);
println(join(e, ","));
println(e[0:0] as str);
let one: [byte] = [7];
println(one[0:1] as str);
println(one[1:1] as str);

// reference semantics: a write through an alias is visible
let al = one;
al[0] = 9;
println(one[0]);
