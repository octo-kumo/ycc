// expect-error: escapes
type A = { b: long };
type B = { a: A? };
let b: B? = some({ a: some({ b: 7 }) });
let out: long? = none;
region { out = b?.a?.b; };
println(out);
