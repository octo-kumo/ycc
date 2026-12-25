// expect-error: cannot modify through readonly view
type R = { v: long };
def view(x: readonly R) -> readonly R { x }
let r: R = { v: 1 };
let ro: readonly R = r;
view(ro).v = 9;
println(r.v);
