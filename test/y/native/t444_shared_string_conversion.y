// Shared scalar/aggregate formatting preserves left-to-right evaluation.
let trace = "";
def text(mark: str) -> str { trace += mark; "x" };
def number(mark: str) -> long { trace += mark; 12 };
println(text("a") + number("b"));
println(number("c") + text("d"));
println(trace);

let b: byte = 'A';
println("x" + b, " ", b + "x", " ", b as str);
println("x" + 12345678901234567890n);
println(12345678901234567890n + "x");

let m: {str => [long]} = { "one": [1], "two": [2, 3] };
println(m as str);
println(m as str == [m][0] as str);
println({ values: m, count: 2, ready: true } as str);
let empty: {str => [long]} = {};
println(empty as str);

// A zero byte is still a character when concatenated, including at either end.
let zero: byte = 0;
let a = "x" + zero;
let z = zero + "x";
println(len(a), " ", a[1] + 0, " ", len(z), " ", z[0] + 0);
