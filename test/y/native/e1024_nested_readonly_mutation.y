// expect-error: cannot modify through readonly view
type Inner = { v: long };
type Outer = { r: Inner };
let o: Outer = { r: { v: 1 } };
let ro: readonly Outer = o;
ro.r.v = 2;
println(o.r.v);
