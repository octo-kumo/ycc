// println(f) used to build its six places by double arithmetic -- int part by
// cvttsd2si, fraction times 1e6, plus 0.5, truncate -- which is round-half-up
// and loses whatever the 53-bit product could not carry. So println(x) and
// f"{x:.6f}" disagreed on a tie (the f-string path rounds half to even, as
// C's printf does) and neither always matched C:
//
//     println(3123845.1640625)      # was 3123845.164063, C says 3123845.164062
//     println(0.0000025)            # was 0.000002,    C says 0.000003
//     println(-0.0)                 # was 0.000000,    C says -0.000000
//     println(1e300)                # was <float magnitude >2^63>
//
// The runtime now hands the float's bits to std/str.y's y_fmt_f, which writes
// the exact binary value out in decimal and rounds half to even -- the same
// code the f-string path uses, so the two cannot drift apart again.

// exact ties: half to even, on both sides of the sign
println(3123845.1640625);
println(0.0000005);
println(0.0000015);
println(0.0000025);
println(0.0000035);
println(1.0000005);
println(0.9999995);
println(-0.0000005);
println(2.5, " ", 3.5, " ", -2.5, " ", -3.5);
println(0.125, " ", 0.375, " ", 0.625, " ", 0.875);

// and print agrees with the f-string for the same value
println(f"{3123845.1640625}");
println(f"{0.0000025}");
println(f"{0.0000035}");
println(f"{-2.5}");
println(3123845.1640625 as str);
println(-2.5 as str);

// the sign of a zero, which `x < 0` never sees
println(-0.0);
println(0.0);
println(f"{-0.0}");

// ordinary values, and the rounding that is not a tie
println(0.1, " ", 1.0 / 3.0, " ", -1.0 / 3.0, " ", 3.14159265358979);
println(1e-7, " ", 0.5, " ", -1.5, " ", 1e19, " ", 123456789012345678.0);

// a magnitude past 2^63 is printed exactly now, not refused
println(1e300);
println(-1e300);
// and the specials read as themselves
println(1.0 / 0.0, " ", -1.0 / 0.0, " ", 0.0 / 0.0);