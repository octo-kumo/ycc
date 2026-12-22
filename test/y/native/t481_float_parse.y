// `str to float` and JSON numbers round once, to nearest even, like a literal.
import json;
import math;
def same(s: str, want: float) -> void {
    let a = (s to float)!;
    let b = json.as_float(json.numtext(s))!;
    if (math.fbits(a) != math.fbits(want) || math.fbits(b) != math.fbits(want)) { println("wrong: ", s, " ", math.fbits(a) - math.fbits(want)); };
};
same("0.1", 0.1);
same("0.3", 0.3);
same("123.456789", 123.456789);
same("987.000001", 987.000001);
same("-0.000001", -0.000001);
same("3.141592653589793238462643383279", 3.141592653589793238462643383279);
// halfway between two doubles, and a hair to either side
same("9007199254740993", 9007199254740992.0);
same("9007199254740993.0000000000000000000000000001", 9007199254740994.0);
same("9007199254740995", 9007199254740996.0);
same("9007199254740994.9999999999999999999999999999", 9007199254740994.0);
def j(s: str) -> str { let f = json.as_float(json.numtext(s)); if (f == none) { "none" } else { math.fbits(f!) as str } };
println(j("5e-324"), " ", j("2.4703282292062327e-324"), " ", j("2.4703282292062328e-324"));
println(j("1.7976931348623157e308"), " ", j("1.7976931348623159e308"), " ", j("0e99999"), " ", j("1e-400"));
println(j("2.2250738585072011e-308"), " ", j("2.2250738585072014e-308"));
// more digits than any halfway case has
let tail = "0".repeat(900);
println(((("9007199254740993." + tail + "1") to float)! as long), " ", ((("9007199254740993." + tail) to float)! as long));
println((("1" + "0".repeat(309)) to float) == none, " ", (("0." + "0".repeat(400) + "1") to float)!);
