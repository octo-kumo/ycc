import bigint;

def number(result: Result<bigint, bigint.Error>) -> bigint {
    if let { value: v } = result { return v; };
    exit(1);
    0n
};

def prime(n: bigint) -> bool {
    if let { value: v } = bigint.is_prime(n) { return v; };
    exit(1);
    false
};

println(prime(97n));
println(prime(100n));
println(bigint.gcd(48n, 18n));
println(number(bigint.pow_mod(2n, 10n, 1000n)));
println(bigint.inv_mod(3n, 11n)!);
let p = number(bigint.random_prime(2));
let pb = bigint.to_bytes_be(p, 2);
println(prime(bigint.from_bytes_be(pb)));
println(pb.length == 2 && bigint.byte_len(p) == 2);
println(bigint.inv_mod(12n, 18n) == none);
println(number(bigint.next_prime(97n)));
let narrow = number(bigint.random_prime_bits(9));
println(narrow >= 256n && narrow < 512n && prime(narrow));
match bigint.pow_mod(2n, 1n, 0n) {
    { error: f } => println(f.code < 0),
    { value: v } => println(v)
};
