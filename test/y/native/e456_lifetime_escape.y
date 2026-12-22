// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation
// expect-error: compile with --gc=auto
let kept: [[long]] = [];
for i in 0..10 { kept += [i]; }
print(kept.length);
