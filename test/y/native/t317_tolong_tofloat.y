// Parsing requires a full decimal token. Numeric checks require an exact result.
println("-- str to long");
println(("42" to long)!, " ", ("-42" to long)!, " ", ("+42" to long)!, " ", (" 42 " to long)!, "  <- whitespace is fine");
println("+7x" to long == none, " ", "abc" to long == none, " ", "" to long == none, " ", "0x10" to long == none, " ", "4 2" to long == none);
if let long n = "42" to long { println(n); };
println("-- float as long truncates toward zero");
println(3.99 as long, " ", -3.99 as long, " ", 0.5 as long, " ", -0.5 as long, " ", 2.0 as long);
println(3.75 to long == none, " ", -3.75 to long == none, " ", (2.0 to long)!);

println("-- str to float");
println(("3.14" to float)!, " ", ("-0.5" to float)!, " ", ("2.5" to float)!);
println("1e9" to float == none, "  <- an exponent is not read, and is none rather than truncated");
println("abc" to float == none, " ", "" to float == none, "  <- no digits at all is none");

println("-- long to float");
let widened: float = 7;
println((7 to float)! == widened, " ", (-7 to float)!, " ", (0 to float)!);

println("-- the round trip, which is what the pair is for");
let xs: [str] = ["0", "1", "-1", "12345", "3.75", "-0.0625", "  9  "];
let i = 0;
while (i < len(xs)) {
    let s = xs[i];
    let f = (s to float)!;
    println("  ", s, " -> ", f, " -> ", f as long);
    i = i + 1
};

// The bound is 2^63 as a double, and it must be exact: an off-by-one-ulp
// bound would reject the last double below it, which is a perfectly good long.
println("-- the ends of the range");
// -2^63 IS representable, so this must answer rather than trap.
println("  -2^63        -> ", (-9223372036854775808.0 to long)!);
println("  2^63-2048    -> ", (9223372036854773760.0 to long)!, "  (the last double below 2^63)");
println("  2^53         -> ", (9007199254740992.0 to long)!, "  <- exact, as every double is here");

println(9223372036854775808.0 to long == none);