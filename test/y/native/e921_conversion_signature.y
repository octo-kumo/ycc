// expect-error: converter 'plain' must have signature (str) -> bool?
// expect-error: converter 'wrong_source' must have signature (str) -> bool?
// expect-error: converter 'extra' must have signature (str) -> bool?
// expect-error: converter 'wrong_result' must have signature (str) -> bool?
// expect-error: converter 'missing' must name a top-level def in this module
// expect-error: converter 'variable' must name a top-level def in this module
// expect-error: 'convert' must be declared at top level
// expect-error: a checked conversion needs two value types
def plain(s: str) -> bool { s == "yes" };
def wrong_source(n: long) -> bool? { some(n == 1) };
def extra(s: str, d = "yes") -> bool? { some(s == d) };
def wrong_result(s: str) -> long? { s to long };
let variable = def(s: str) -> bool? { some(s == "yes") };
convert str to bool = plain;
convert str to bool = wrong_source;
convert str to bool = extra;
convert str to bool = wrong_result;
convert str to bool = missing;
convert str to bool = variable;
convert bool to void = missing;
def nested() -> void { convert str to bool = plain; };
