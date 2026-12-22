// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation
// expect-error: compile with --gc=auto
let fs: [() -> long] = [];
for i in 0..3 { fs.push(() => i) }
println(fs[1]());
