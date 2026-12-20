// expect-error: some pattern already covered
// expect-error: record pattern already covered
// expect-error: duplicate literal pattern
type A = { x: long, y: long };
type B = { y: long };
def f(t: A | B) {
    match t {
        { x: 1 } => print(1),
        { y: 2 } => print(2),
        { y: 3, x: 1 } => print(3),
        _ => {}
    };
}
print(match 1 { 1 => 1, 0x1 => 2, _ => 3 });
let opt: long? = some(1);
print(match opt { some(a) => a, some(b) => b, none => 0 });
