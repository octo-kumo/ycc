let a: int? = some(1);
println(is_some(a));
println(unwrap(a) + 41);
let b: int? = none;
println(is_some(b));
println(b == none);
let c = some(7);
println(unwrap(c) * 2);
