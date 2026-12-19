import bigint;

def number(result: bigint.IntegerResult) -> bigint {
    let ok = result as bigint.Integer;
    ok.value
};

def prime(n: bigint) -> bool {
    let ok = bigint.is_prime(n) as bigint.Primality;
    ok.value
};

print(prime(97n));
print(prime(100n));
print(bigint.gcd(48n, 18n));
print(number(bigint.pow_mod(2n, 10n, 1000n)));
print(bigint.inv_mod(3n, 11n)!);
let p = number(bigint.random_prime(2));
let pb = bigint.to_bytes_be(p, 2);
print(prime(bigint.from_bytes_be(pb)));
print(pb.length == 2 && bigint.byte_len(p) == 2);
print(bigint.inv_mod(12n, 18n) == none);
print(number(bigint.next_prime(97n)));
let narrow = number(bigint.random_prime_bits(9));
print(narrow >= 256n && narrow < 512n && prime(narrow));
match bigint.pow_mod(2n, 1n, 0n) {
    bigint.Failure f => print(f.error.code < 0),
    bigint.Integer v => print(v.value)
};
