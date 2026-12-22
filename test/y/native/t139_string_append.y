// s += x appends in place when the buffer is provably the string's own:
// a str variable that += targets keeps a companion word that every read
// of it clears, so an append statement may extend the buffer its last
// append made instead of copying the whole string.

// many appends to a global: memory within a small factor of the data
let h = heap_used();
let s = "";
for i in 0..5000 { s += "ab"; };
println(len(s));
println(heap_used() - h <= 16 * 2 * 5000);
println(s[0:6] + "|" + s[9994:10000]);

// a local, the same
def build(n: long) -> str {
    let out = "";
    let i = 0;
    while (i < n) {
        out += i as str;
        out += ",";
        i = i + 1;
    };
    out += f"<{n}>";
    out
};
println(build(12));

// an alias taken before an append keeps the old value
def alias() -> str {
    let a = "x";
    a += "y";
    let b = a;
    a += "z";
    b += "!";
    a + " " + b
};
println(alias());

// a parameter appends to its own copy; the caller's string is untouched
def suffix(p: str, n: long) -> str {
    for j in 0..n { p += "-" };
    p
};
let base = "base";
println(suffix(base, 3));
println(base);

// an array keeps each value as it was
def keep() -> [str] {
    let w = "w";
    let saved: [str] = [];
    for k in 0..3 {
        w += k as str;
        saved += w;
    };
    saved
};
println(keep());
def mixed() -> bool {
    let m = "";
    let snaps: [str] = [];
    for i in 0..200 {
        m += "x";
        if (i % 7 == 0) { snaps += m; };
    };
    let ok = len(m) == 200;
    let j = 0;
    foreach (sn in snaps) {
        if (len(sn) != j * 7 + 1) { ok = false; };
        j = j + 1;
    };
    ok
};
println(mixed());

// s += s doubles; an append inside the right operand is overwritten,
// exactly as by s = s + v
def nest() -> str {
    let t = "ab";
    t += t;
    t += { t += "Q"; "c" };
    t += "d";
    t
};
println(nest());

// a global a function in the right operand appends to or reads
let g = "g";
def bump() -> str {
    g += "!";
    "?"
};
g += "1";
g += bump();
g += "2";
println(g);
def glen() -> long { len(g) };
g += glen() as str;
println(g);

// the statement's value, when used, is the new string
def used() -> str {
    let u = "u";
    u += "v";
    let r = { u += "w" };
    u += "x";
    r + "/" + u
};
println(used());

// a loop body's last statement is a statement too; "" appends nothing
let z = "";
let zi = 0;
while (zi < 3) { zi = zi + 1; z += "z" };
z += "";
println(z + " " + len(z) as str);

// a captured or address-taken string still appends (by copying)
def capt() -> str {
    let c = "c";
    let f = def() -> str { c += "+"; c };
    f();
    c += "=";
    f()
};
println(capt());
def addr() -> str {
    let a = "a";
    let p = &a;
    a += "b";
    *p
};
println(addr());

// tail recursion binds the parameter afresh each round
def rep(n: long, acc: str) -> str {
    if (n == 0) { acc } else {
        acc += "r";
        rep(n - 1, acc)
    }
};
println(rep(4, ""));
