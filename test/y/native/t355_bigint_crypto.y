import bigint;

def number(result: bigint.IntegerResult) -> bigint {
    let ok = result as bigint.Integer;
    ok.value
};

def prime(n: bigint) -> bool {
    let ok = bigint.is_prime(n) as bigint.Primality;
    ok.value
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
    bigint.Failure f => println(f.error.code < 0),
    bigint.Integer v => println(v.value)
};
