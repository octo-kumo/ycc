// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation
let kept: [[long]] = [];
for i in 0..10 {
    region {
        let scratch = [i; 100];
        heap { kept += [scratch[0]]; }
    }
}
print(kept.length);
