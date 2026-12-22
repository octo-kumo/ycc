// flags: --gc=never
// expect-error: lifetime: this string would have two owners
// expect-error: 'last' already holds it, and frees it; 'kept' would keep it, and 'last' is used again at 8:15
// expect-error: store a copy with s[:], or compile without --gc=never
let kept: [str] = [];
let last = "";
for i in 0..3 { last = i as str; kept.push(last) }
println(kept, last);
