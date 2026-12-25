// Regression: vbug_103 (capturing closure in map) and vbug_104 (for-in after map remove+reinsert)
let k = 10;
let fns: {str => (long) -> long} = {};
fns["add"] = x => x + k;
let s = 0;
for i in 0..5 { s = s + fns["add"]!(i); };
println(s);

let m: {str => long} = {};
for i in 0..16 { m["k" + i as str] = i; };
m.remove("k3");
m.remove("k7");
for i in 16..20 { m["k" + i as str] = i; };
let cnt = 0;
let sum = 0;
for key in m { cnt++; sum = sum + m[key]!; };
println(f"{cnt} {sum}");
