// Use the same skew and sizes as workloads.y; timings in microseconds.
import std.par;

def sample(p: par.Pool, xs: [long], chunk: long) -> void {
    let a = par.arr(xs).with_pool(p).with_chunk(chunk);
    let before = clock_us();
    let sums = a.scan(0, (x, y) => x + y).collect();
    let mid = clock_us();
    let bins = par.reduce_with<long, [long]>(a, () => range(64).fill(0),
        (counts, x) => { counts[x % 64]++; counts },
        (left, right) => {
            for i in 0..64 { left[i] += right[i]; }
            left
        });
    let end = clock_us();
    let total = 0;
    let expected = [0; 64];
    for i, x in xs {
        total += x;
        expected[x % 64]++;
        if sums[i] != total { exit(1); }
    }
    for i in 0..64 { if bins[i] != expected[i] { exit(2); } }
    println(p.n, " ", len(xs), " ", chunk, " ", mid - before, " ", end - mid);
}

println("workers length chunk scan_us private_bins_us");
for workers in [1, 4] {
    let p = par.pool(workers);
    for n in [0, 1, 13, 65539, 4194307] {
        let xs = range(n).fill(i => if i % 5 == 0 { i % 61 } else { 0 });
        for chunk in [0, 16384] { sample(p, xs, chunk); }
    }
    p.close();
}
