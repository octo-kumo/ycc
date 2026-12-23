// expect-error: 12:1: error: unknown type 'S.none_such'
// expect-error: 12:22: error: a default value must be a literal or an enum case
// expect-error: 15:7: error: name takes no arguments, got 1
// expect-error: 16:11: error: S has no case 'C' (it has A, B)
// expect-error: 18:9: error: 'array.fill' calls its function with the index, got (long, long) -> long
// expect-error: 20:11: error: unknown type 'C'
// expect-error: 21:8: error: a range gives one value at a time: 'for i in a..b'
// expect-error: 22:8: error: expected a second loop variable name, got '3'
// expect-error: 24:10: error: expected 'in', got 'of'
enum S { A, B { x: long } }
enum T { C }
def f(s = S.none_such.x) {}
def g(s = S.B) { s }
let s = S.A;
s.name(1);
match s { C => 1, A => 2, _ => 3 };
let f2 = (a: long, b: long) => a;
[1].fill(f2);
let n = 5;
match n { C => 1, _ => 2 };
for i, x in 0..3 { }
for i, 3 in [1] { }
let after = 1;
for i, x of [1] { }
