// Arbitrary-precision arithmetic over Y's built-in bigint type.
import crypto;
export {
    from_bytes_be, to_bytes_be, byte_len, gcd, pow_mod, inv_mod,
    random, is_prime, next_prime, random_prime, random_prime_bits,
    Error, Failure, Integer, Primality, IntegerResult, PrimeResult
};

type Error = { operation: str, code: long, message: str };
type Failure = { error: Error };
type Integer = { value: bigint };
type Primality = { value: bool };
type IntegerResult = Integer | Failure;
type PrimeResult = Primality | Failure;

/** Unsigned big-endian bytes to a non-negative bigint. */
def from_bytes_be(b: [byte]) -> bigint {
    let x = 0n;
    foreach (v in b) { x = x * 256n + v; };
    x
};

/** The low n bytes of the magnitude, big-endian, zero-padded on the left. */
def to_bytes_be(x: bigint, n: long) -> [byte] {
    let out: [byte] = [];
    for i in 0..n { out += 0; };
    let y = if (x < 0n) { 0n - x } else { x };
    let i = n;
    while (i > 0 && y > 0n) {
        i--;
        out[i] = y as byte;
        y = y / 256n;
    };
    out
};

/** Minimum unsigned byte count for the magnitude; zero for 0n. */
def byte_len(x: bigint) -> long {
    let y = if (x < 0n) { 0n - x } else { x };
    let n = 0;
    while (y > 0n) { y = y / 256n; n++; };
    n
};

def gcd(a: bigint, b: bigint) -> bigint {
    let x = if (a < 0n) { 0n - a } else { a };
    let y = if (b < 0n) { 0n - b } else { b };
    while (y > 0n) {
        let r = x % y;
        x = y;
        y = r;
    };
    x
};

def power(b: bigint, e: bigint, m: bigint) -> bigint {
    if (m == 1n) { return 0n; };
    let result = 1n;
    let base = b % m;
    if (base < 0n) { base = base + m; };
    let exp = e;
    while (exp > 0n) {
        if (exp % 2n == 1n) { result = (result * base) % m; };
        exp = exp / 2n;
        if (exp > 0n) { base = (base * base) % m; };
    };
    result
};

/** b raised to e modulo m. Requires e >= 0 and m > 0. */
def pow_mod(b: bigint, e: bigint, m: bigint) -> IntegerResult {
    if (e < 0n || m <= 0n) {
        return { error: { operation: "pow_mod", code: -22, message: "expected a non-negative exponent and a positive modulus" } };
    };
    { value: power(b, e, m) }
};

/** Modular inverse in [0,m), or none when there is no inverse. */
def inv_mod(a: bigint, m: bigint) -> bigint? {
    if (m <= 1n) { return none; };
    let old_r = a % m;
    if (old_r < 0n) { old_r = old_r + m; };
    let r = m;
    let old_s = 1n;
    let s = 0n;
    while (r != 0n) {
        let q = old_r / r;
        let tr = old_r - q * r;
        old_r = r;
        r = tr;
        let ts = old_s - q * s;
        old_s = s;
        s = ts;
    };
    if (old_r != 1n) { return none; };
    let inv = old_s % m;
    if (inv < 0n) { inv = inv + m; };
    some(inv)
};

/** n bytes from the OS interpreted as a non-negative integer. */
def random(n: long) -> IntegerResult {
    match crypto.random_bytes(n) {
        crypto.Bytes b => { return { value: from_bytes_be(b.value) }; },
        crypto.Failure f => { return { error: { operation: "random", code: f.error.code, message: f.error.message } }; }
    }
};

/** Miller-Rabin with 16 independent uniform bases. A true result is
probabilistic, not a certificate of primality. */
def is_prime(n: bigint) -> PrimeResult {
    if (n < 2n) { return { value: false }; };
    let small = [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43];
    foreach (p in small) {
        if (n == p) { return { value: true }; };
        if (n % p == 0n) { return { value: false }; };
    };
    let last = n - 1n;
    let d = last;
    let s = 0;
    while (d % 2n == 0n) { d = d / 2n; s++; };
    // Reject the incomplete final multiple, so no base is favoured.
    let span = n - 3n;
    let width = byte_len(span);
    let space = 1n;
    for j in 0..width { space = space * 256n; };
    let limit = space - space % span;
    let rounds = 0;
    while (rounds < 16) {
        let draw = random(width);
        match draw {
            Failure f => { return f; },
            Integer v => {
                if (v.value < limit) {
                    let a = v.value % span + 2n;
                    let x = power(a, d, n);
                    if (x != 1n && x != last) {
                        let j = 1;
                        while (j < s && x != last) {
                            x = (x * x) % n;
                            j++;
                        };
                        if (x != last) { return { value: false }; };
                    };
                    rounds++;
                };
            }
        };
    };
    { value: true }
};

/** The first probable prime strictly greater than n. */
def next_prime(n: bigint) -> IntegerResult {
    if (n < 2n) { return { value: 2n }; };
    let p = n + 1n;
    if (p % 2n == 0n) { p = p + 1n; };
    while (true) {
        match is_prime(p) {
            Failure f => { return f; },
            Primality test => { if (test.value) { break; }; }
        };
        p = p + 2n;
    };
    { value: p }
};

/** A probable prime with exactly bits significant bits, including the top bit. */
def random_prime_bits(bits: long) -> IntegerResult {
    if (bits < 2) {
        return { error: { operation: "random_prime_bits", code: -22, message: "a prime needs at least two bits" } };
    };
    let width = (bits - 1) / 8 + 1;
    let top = 1 << ((bits - 1) % 8);
    let p = 0n;
    while (true) {
        match crypto.random_bytes(width) {
            crypto.Failure f => {
                return { error: { operation: "random_prime_bits", code: f.error.code, message: f.error.message } };
            },
            crypto.Bytes bytes_out => {
                let b = bytes_out.value;
                b[0] = ((b[0] & (top - 1)) | top) as byte;
                b[width - 1] = (b[width - 1] | 1) as byte;
                p = from_bytes_be(b);
                match is_prime(p) {
                    Failure f => { return f; },
                    Primality test => { if (test.value) { break; }; }
                };
            }
        };
    };
    { value: p }
};

/** A probable prime with exactly n bytes and the highest bit set. */
def random_prime(n: long) -> IntegerResult {
    if (n < 1 || n > 9223372036854775807 / 8) {
        return { error: { operation: "random_prime", code: -22, message: "invalid random prime byte count" } };
    };
    random_prime_bits(n * 8)
};
