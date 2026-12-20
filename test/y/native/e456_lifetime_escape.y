// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation
// expect-error: compile with --gc=auto
let kept: [str] = [];
for i in 0..10 { kept += "item " + i as str; }
print(kept.length);
