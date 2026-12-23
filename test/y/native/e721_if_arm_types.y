// expect-error: 5:29: error: branch value: expected long | str, got float
// expect-error: 6:26: error: branch value: expected long, got str
// expect-error: 7:62: error: branch value: expected long | str, got bool
type Label = long | str;
let a: Label = true ? "x" : 2.5;
let b: long = true ? 1 : "aaa"; let c = b;
def f(x: long) -> Label { match x { 0 => "a", 1 => 2, _ => x > 3 } }
// expect-error: 9:1: error: cannot bind a void value to 'd'
let d = true ? 1 : "one";
