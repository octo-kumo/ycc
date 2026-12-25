// Regression: BUG-057 (long-digit float literal), BUG-100 (u64 fmt specs), BUG-053 (bigint fmt specs)
let f = 1.0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000;
println(f);
let u: u64 = 18446744073709551615 as u64;
println(f"{u:d}|{u:x}|{u:#x}|{u:030d}");
let b: bigint = 12345678901234567890n;
println(f"{b:x}");
