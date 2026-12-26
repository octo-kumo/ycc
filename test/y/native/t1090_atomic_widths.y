// The adjacent lanes must survive a 32-bit write, including when the sum wraps.
let xs: [i32] = [7, 2147483647, 9];
println(atomic_add(xs, 1, 1), " ", xs[1]);
println(atomic_cas(xs, 1, 0, 3), " ", xs[1]);
println(atomic_cas(xs, 1, -2147483648, -1), " ", xs[1]);
println(atomic_max(xs, 1, 1), " ", xs[0], " ", xs[1], " ", xs[2]);

let us: [u32] = [4294967295, 11];
println(atomic_min(us, 0, 2147483648), " ", us[0]);
println(atomic_max(us, 0, 3), " ", us[0], " ", us[1]);

// The low halves match, but a full-width CAS must still miss.
let wide = [4294967297];
println(atomic_cas(wide, 0, 1, 0), " ", wide[0]);
println(atomic_cas(wide, 0, 4294967297, -1), " ", wide[0]);
