import { max as min, clamp as bound, sqrt, isqrt } from std.math;

def abs(text: str) -> str { text + "!" };
def local(x: long) -> long {
    let clamp = (a: long) => a + x;
    clamp(5)
};

// Resolve the imported overload by its callback signature.
let pick: (long, long) -> long = min;
println(min(1, 9), " ", pick(2, 8), " ", abs("local"), " ", local(4));
println(bound(8, 1, 6), " ", clamp(8.0, 1, 6), " ", max(3.5, 4.5));
println(sqrt(9.0), " ", isqrt(9));
