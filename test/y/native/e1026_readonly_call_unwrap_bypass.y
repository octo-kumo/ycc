// expect-error: cannot modify through readonly view
type R = { v: long };
type O = { r: R? };
let r: R = { v: 1 };
let o: O = { r: some(r) };
let ro: readonly O = o;
ro.r!.v = 9;
println(r.v);
