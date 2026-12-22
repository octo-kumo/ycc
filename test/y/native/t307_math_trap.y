// `as long` traps on the three inputs that have no answer: a NaN, an
// infinity, and a magnitude past the largest long. The machine cast cannot
// report them -- cvttsd2si answers all three with the "integer indefinite"
// value, which is a perfectly ordinary long and would sail on as one -- so the
// Y layer checks and traps (src/y/arch/math.s's y_int_trap).

let which = 1;
println("before");

if (which == 1) {
    println((1.0 / 0.0) as long);           // +inf
} else if (which == 2) {
    println((0.0 / 0.0) as long);           // NaN
} else {
    println(1.0e300 as long);             // far past 2^63
};