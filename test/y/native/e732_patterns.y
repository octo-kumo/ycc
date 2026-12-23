// expect-error: 26:5: error: a pattern of 2 values can never match (long, long, long)
// expect-error: 27:5: error: cannot match a record pattern against long
// expect-error: 28:5: error: this pattern does not match none; add 'else { return }' or another way out
// expect-error: 29:28: error: the 'else' of a 'let' must not go on: end it with return, break, continue or exit
// expect-error: 30:26: error: this pattern always matches, so the 'else' never runs
// expect-error: 31:5: error: no record in { r: long } has the fields of pattern { q }
// expect-error: 33:5: error: this pattern does not match S.B; add 'else { return }' or another way out
// expect-error: 34:5: error: expected a name after 'let', got '5'
// expect-error: 35:5: error: this pattern does not match every (long, long); add 'else { return }' or another way out
// expect-error: 36:1: error: 'for' with two names needs an array, a map or a string, got long
// expect-error: 37:8: error: a range gives one value at a time: 'for i in a..b'
// expect-error: 38:40: error: 'array.fill' value: expected long, got str
// expect-error: 38:68: error: 'array.fill' takes 1 arg, got 0
// expect-error: 39:27: error: cannot modify 'cs': it is a constant
// expect-error: 40:10: error: 'g2' is bound twice in this pattern
// expect-error: 41:11: error: 'x' is a variable, not a constant; write '(x)' to compare with it
// expect-error: 42:1: error: non-exhaustive match: nothing matches some(S.B) (add an arm or '_')
// expect-error: 43:1: error: non-exhaustive match: nothing matches (false, S.B) (add an arm or '_'; value patterns match only the values they name and cover no type)
// expect-error: 44:11: error: no type, enum case or constant is named 'limit' ('_' matches anything)
// expect-error: 45:17: error: each side of '|' must bind the same names: 'v' is only on one
// expect-error: 46:21: error: type pattern already covered
// expect-error: 47:26: error: 'limit' is a variable, not a constant; write '(limit)' to compare with it
// expect-error: 48:6: error: a for clause binds one name; destructure before the loop
// expect-error: 48:27: error: undefined variable 'h'
// expect-error: 48:34: error: undefined variable 'h'
let (a, b) = (1, 2, 3);
let (c, d) = 5;
let some(x) = some(1);
let some(y) = some(1) else { println("no") }
let (e, f) = (1, 2) else { exit(1) }
let { q } = { r: 1 };
enum S { A { v: long }, B }
let S.A { v } = S.B;
let 5 = 5;
let (g, 3) = (1, 2);
for i, z in 5 { println(i, z) }
for i, w in 0..3 { println(i, w) }
let k = [1].fill("x"); let l = [1].fill(i => "x"); let m = [1].fill();
const cs = [1, 2]; cs.fill(1);
let (g2, g2) = (1, 2);
match 5 { x if x > 3 => 1, _ => 2 };
match some(S.B) { some(A { v: n }) => n, some(B) if a > 1 => 2, none => 0 };
match (true, S.B) { (true, _) => 1, (_, A) => 2 };
match 3 { limit => 1, _ => 2 };
match S.B { A { v } | B => 1 };
match S.B { A => 1, A => 2, B => 3, _ => 4 };
let limit = 3; match 3 { limit => 1, _ => 2 };
for (let (h, j) = (1, 2); h < 3; h++) { }
