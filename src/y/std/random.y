// SplitMix64 (Steele, Lea & Flood, 2014). This is a deterministic stream,
// not cryptographic randomness. Use crypto.random_bytes for OS entropy.
export { Rng, seeded, next, below, range, chance, state, set_state };

const GOLDEN: long = 0x9E3779B97F4A7C15;
const MIX1: long = 0xBF58476D1CE4E5B9;
const MIX2: long = 0x94D049BB133111EB;
const TOP62: long = 0x3FFFFFFFFFFFFFFF;

type Rng = { value: long };

/** Create an independent stream. Every long is a valid seed, including zero. */
def seeded(v: long) -> Rng { { value: v + GOLDEN } };

/** Advance the stream and return the next 64 bits. */
def next(rng: Rng) -> long {
    rng.value += GOLDEN;
    let z = rng.value;
    z = (z ^ (z >>> 30)) * MIX1;
    z = (z ^ (z >>> 27)) * MIX2;
    z ^ (z >>> 31)
};

/** Uniform on [0,n) by rejection sampling. Outside 1..2^62, return zero
without advancing the stream. */
def below(rng: Rng, n: long) -> long {
    let span = TOP62 + 1;
    if (n < 1 || n > span) { return 0; };
    let limit = (span / n) * n;
    let v = next(rng) & TOP62;
    while (v >= limit) { v = next(rng) & TOP62; };
    v % n
};

/** Uniform on [lo,hi], inclusive. An inverted range or width above 2^62
returns lo without advancing the stream. */
def range(rng: Rng, lo: long, hi: long) -> long {
    let distance = hi - lo;
    // A nonnegative difference that overflowed a signed long wraps negative.
    if (hi < lo || distance < 0 || distance > TOP62) { return lo; };
    lo + below(rng, distance + 1)
};

/** Draw with probability pct/100. At the endpoints no draw is needed. */
def chance(rng: Rng, pct: long) -> bool {
    if (pct <= 0) { return false; };
    if (pct >= 100) { return true; };
    below(rng, 100) < pct
};

/** Save the exact point from which the next draw will be made. */
def state(rng: Rng) -> long { rng.value };

/** Restore a saved position without applying the seed offset. */
def set_state(rng: Rng, v: long) -> void { rng.value = v };
