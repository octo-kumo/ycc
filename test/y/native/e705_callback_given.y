// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation for the call to 'twice'
// A callback parameter that is given another function does what that one does, not what
// the caller passed. This leaked 190 bytes a turn and was accepted.
let kept: [str] = [""];
def twice(f: () -> void) {
    f = () => { let s = ""; for i in 0..100 { s += i as str }; kept[0] = s };
    f()
}
for k in 0..1000 { twice(() => {}) }
println(len(kept[0]));
