// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation
let kept: [str] = [];
for i in 0..10 {
    region {
        let scratch = [i; 100];
        heap { kept += scratch[0] as str; }
    }
}
print(kept.length);
