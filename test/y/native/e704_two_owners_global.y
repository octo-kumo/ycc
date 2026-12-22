// flags: --gc=never
// expect-error: lifetime: this string would have two owners
// expect-error: 'last' still has it when the function returns
let kept: [str] = [];
let last = "";
def log() -> void { kept.push(last) }
for i in 0..3 { last = i as str; log() }
println(kept);
