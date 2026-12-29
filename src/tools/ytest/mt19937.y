// Integer-seeded MT19937. Keep generated fixtures and replay seeds compatible
// with random.Random, including its little-endian seeding and rejection rules.
export { Mt, seeded, next32, below };

type Mt = { state: [long], index: long };

def seeded(seed: bigint) -> Mt {
    let v = seed < 0n ? -seed : seed;
    let key: [long] = [];
    while true {
        key += (v % 4294967296n) as long;
        v = v / 4294967296n;
        if v == 0n { break }
    }
    let s = [19650218];
    for i in 1..624 {
        let x = s[i - 1];
        s += (1812433253 * (x ^ (x >> 30)) + i) & 0xffffffff;
    }
    let i = 1;
    for step in 0..max(624, len(key)) {
        let j = step % len(key);
        let x = s[i - 1];
        s[i] = ((s[i] ^ ((x ^ (x >> 30)) * 1664525)) + key[j] + j) & 0xffffffff;
        i++;
        if i == 624 { s[0] = s[623]; i = 1 }
    }
    for _ in 0..623 {
        let x = s[i - 1];
        s[i] = ((s[i] ^ ((x ^ (x >> 30)) * 1566083941)) - i) & 0xffffffff;
        i++;
        if i == 624 { s[0] = s[623]; i = 1 }
    }
    s[0] = 0x80000000;
    { state: s, index: 624 }
}

def next32(m: Mt) -> long {
    if m.index == 624 {
        let s = m.state;
        for i in 0..624 {
            let y = (s[i] & 0x80000000) | (s[(i + 1) % 624] & 0x7fffffff);
            s[i] = s[(i + 397) % 624] ^ (y >> 1) ^ ((y & 1) * 0x9908b0df);
        }
        m.index = 0;
    }
    let y = m.state[m.index];
    m.index++;
    y = y ^ (y >> 11);
    y = y ^ ((y << 7) & 0x9d2c5680);
    y = y ^ ((y << 15) & 0xefc60000);
    y ^ (y >> 18)
}

// The small choices in the generators all fit in a single 32-bit word.
def below(m: Mt, n: long) -> long {
    let shift = 32;
    let v = n;
    while v > 0 { shift--; v = v >> 1; }
    let draw = next32(m) >> shift;
    while draw >= n { draw = next32(m) >> shift; }
    draw
}
