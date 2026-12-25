// Regression: vbug_100 (loop-variable capture cells must not be freed by auto-region)
let fs: [() -> long] = [];
for i in 0..3 { fs += () => i; };
println(f"{fs.length} {fs[0]()} {fs[1]()} {fs[2]()}");

let ss: [() -> str] = [];
for s in ["a", "b", "c"] { ss += () => s; };
println(f"{ss[0]()}{ss[1]()}{ss[2]()}");
