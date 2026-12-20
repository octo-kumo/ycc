// expect-error: duplicate literal pattern
// expect-error: unreachable match arm after wildcard
// expect-error: type pattern already covered
type A = { a: long };
type B = { b: long };
let x: A | B = { a: 1 };
print(match x { A => 1, ({a: 1}) => 2, A => 3, B => 4 });
print(match 1 { 1 => 2, 1 => 3, _ => 4, 2 => 5 });
