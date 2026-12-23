// expect-error: 13:14: error: enum Color has no case 'Purple' (it has Red, Green, Blue)
// expect-error: 14:14: error: invalid fields for Shape.Dot: missing 'name'
// expect-error: 15:9: error: invalid fields for Shape.Line: missing 'len'
// expect-error: 16:9: error: invalid fields for Shape.Line: no field 'w'
// expect-error: 17:9: error: non-exhaustive match: nothing matches Color.Blue (add an arm or '_')
// expect-error: 18:1: error: 'if' condition: Color has no empty value to test; match it first
// expect-error: 19:19: error: '==' compares Color with Shape
// expect-error: 20:23: error: default value of field 'b' must be a literal or an enum case
// expect-error: 21:23: error: 'a' is already a field of every case of Twice
// expect-error: 22:14: error: expected an enum case, got '}'
enum Color { Red, Green, Blue }
enum Shape(name: str) { Dot, Line { len: long } }
let a = Color.Purple;
let b = Shape.Dot;
let c = Shape.Line { name: "l" };
let d = Shape.Line { name: "l", len: 2, w: 3 };
let e = match Color.Red { Color.Red => 1, Color.Green => 2 };
if Color.Red { println(1); }
let f = Color.Red == Shape.Dot { name: "q" };
enum Def(a: long, b = other) { X };
enum Twice(a: long) { X { a: str } };
enum Empty { }
