// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation
// expect-error: compile without --gc=never
let fs: [() -> long] = [];
for i in 0..3 { fs.push(() => i) }
println(fs[1]());
