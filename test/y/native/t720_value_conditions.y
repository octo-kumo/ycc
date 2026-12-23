// Any value with an empty state works as a condition: 0, 0.0, nan, "" and
// none are false. some(...) is true whatever it holds.
def show(name: str, v: bool) { println(name, " ", v) }
distinct type Fd = long;
let zero = 0; let seven = 7; let nan = 0.0 / 0.0; let minus_zero = -0.0; let half = -0.5;
let empty = ""; let text = "a";
let no: long? = none; let some_zero: long? = some(0); let some_false: bool? = some(false);
let counts: {str => long} = {"k": 0};
show("long", !!(zero || seven));
show("not long", !seven);
show("byte", !!(0 as byte));
show("i16", !!(-1 as i16));
show("u64", !!(9 as u64));
show("distinct", !!Fd(0));
show("bigint", !!0n || !!5n);
show("bigint zero", !!0n);
show("nan", !!nan);
show("-0.0", !!minus_zero);
show("-0.5", !!half);
show("float call", !!(half * 0.0));
show("str", !!(empty || text));
show("empty str", empty && true);
show("none", !!no);
show("some(0)", !!some_zero);
show("some(false)", !!some_false);
show("map hit", !!counts["k"]);
show("map miss", !!counts["q"]);

if text { println("if") }
if !no { println("if !") }
println(seven ? "?:" : "no", " ", empty ? "yes" : "no");
while seven { seven -= 1 }
for (let i = 3; i; i--) { print(i, " ") }
println(seven);

// The operand is read once, and a decided `&&` or `||` stops there.
let reads = 0;
def next(v: float) -> float { reads++; v }
println(!!(next(1.5) || next(2.5)), " ", reads);
println(next(0.0) && next(2.5), " ", reads);

// An option guard narrows like a comparison with none.
def after(o: long?) -> long { if o { o + 1 } else { -1 } }
def shout(o: str?) -> str {
    if !o { return "nothing" }
    o + "!"
}
println(after(some(0)), " ", after(none), " ", shout(some("x")), " ", shout(none));
def drain(s: str) -> long {
    let n = 0;
    while s { s = s[1:]; n++ }
    n
}
println(drain("abcd"));
