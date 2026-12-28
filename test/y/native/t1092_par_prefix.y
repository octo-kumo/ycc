import std.par;

def check(p: par.Pool, n: long, size: long) -> void {
    let xs = range(n);
    let a = par.arr(xs).with_pool(p).with_chunk(size);
    let inclusive = a.scan(7, (x, y) => x + y).collect();
    let exclusive = a.scan_exclusive(7, (x, y) => x + y).collect();
    if len(inclusive) != n || len(exclusive) != n { exit(1); }
    let total = 7;
    for i in 0..n {
        if xs[i] != i || exclusive[i] != total { exit(2); }
        total += i;
        if inclusive[i] != total { exit(3); }
    }
    let hist = par.reduce_with<long, [long]>(a, () => [0, 0],
        (bins, x) => { bins[x % 2]++; bins },
        (a, b) => { a[0] += b[0]; a[1] += b[1]; a });
    if hist[0] != (n + 1) / 2 || hist[1] != n / 2 { exit(4); }
}

for workers in [1, 4] {
    let p = par.pool(workers);
    for n in [0, 1, 255, 256, 519] {
        for size in [0, 1, 37, 9223372036854775807] { check(p, n, size); }
    }
    // Associative but not commutative. Each block must see the entire left prefix.
    let words: [str] = [];
    for i in 0..259 { words += if i % 3 == 0 { "a" } else { "b" }; }
    let strings = par.arr(words).with_pool(p).with_chunk(13);
    let joined = strings.scan_exclusive("!", (x, y) => x + y).collect();
    let expected = "!";
    for i, word in words {
        if joined[i] != expected { exit(5); }
        expected += word;
    }
    p.for_range(0, 2, i => { check(p, 301 + i, 7); });
    p.close();
    check(p, 513, 50);
    println("ok ", workers);
}
