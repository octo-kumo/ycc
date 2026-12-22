// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation
// expect-error: compile without --gc=never
let kept: [[long]] = [];
for i in 0..10 { kept += [i]; }
print(kept.length);
