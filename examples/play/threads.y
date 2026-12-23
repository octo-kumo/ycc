// Four threads count primes in their own part of the range.
// In a page they take turns on one core; the code is the same everywhere.

def is_prime(n: long) -> bool {
    let d = 2;
    while d * d <= n { if n % d == 0 { return false }; d++ }
    n > 1
}

const PART = 50000;
let m = mutex();
let found = 0;

let start = clock_us();
let jobs = range(4).map(id => spawn {
    let mine = 0;
    for n in id * PART.. (id + 1) * PART { if is_prime(n) { mine++ } }
    lock m { found += mine; println(f"thread {id}: {mine}") }
    mine
});
let sum = 0;
for j in jobs { sum += join j }
println(f"{sum} primes below {4 * PART} in {(clock_us() - start) / 1000} ms ({found == sum})")
