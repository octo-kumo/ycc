// expect-error: cannot convert str as bool
// expect-error: cannot convert bool to long
// expect-error: cannot convert byte to bool
// expect-error: cannot convert str to { n: long }
// expect-error: let 'implicit': expected bool, got str
type Box = { n: long };
def parse(s: str) -> bool? { some(s == "yes") };
def test(n: long) -> bool? { some(n > 0) };
def wrap(b: bool) -> Box? { some({ n: b ? 1 : 0 }) };
convert str to bool = parse;
convert long to bool = test;
convert bool to Box = wrap;
"yes" as bool;
true to long;
1 as byte to bool;
"yes" to Box;
let implicit: bool = "yes";
