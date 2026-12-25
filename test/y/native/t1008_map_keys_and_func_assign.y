// Regression: BUG-004 (map keys/values after remove+reinsert) and BUG-005 (map function-literal assign)
let m: {str => long} = {};
for i in 0..9 { m.put("k" + i as str, i); };
m.remove("k5");
m.put("z", 99);
println(keys(m));
println(values(m));

let fns: {str => (long) -> long} = {};
fns["inc"] = x => x + 1;
println(fns["inc"]!(2));
