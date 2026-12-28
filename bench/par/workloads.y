// Reproducible pre-view, pre-scan baselines. No dependency on the old view types.
// Run with ycc run bench/par/workloads.y [-- large]. Times are
// microseconds.
import std.par;

def measure(name: str, serial: () -> [long], parallel: () -> [long]) -> void {
    let start = clock_us();
    let expected = serial();
    let mid = clock_us();
    let actual = parallel();
    let end = clock_us();
    if len(expected) != len(actual) { eprintln(name, ": wrong length"); exit(1); }
    for i, x in expected {
        if actual[i] != x { eprintln(name, ": mismatch at ", i); exit(1); }
    }
    println(name, " ", len(expected), " ", mid - start, " ", end - mid);
}

def prefix(xs: [long]) -> [long] {
    let out = xs[:];
    for i in 1..len(xs) { out[i] += out[i - 1]; }
    out
}

def chunks(p: par.Pool, xs: [long]) -> [long] {
    let out = xs[:];
    let size = max(1, (len(xs) + p.n - 1) / p.n);
    let starts = range(p.n).fill(0);
    p.for_range(0, p.n, w => {
        let lo = w * size;
        let hi = min(lo + size, len(xs));
        for i in (lo + 1)..hi { out[i] += out[i - 1]; }
        if hi > lo { starts[w] = out[hi - 1]; }
    });
    let offset = 0;
    for i, x in starts { starts[i] = offset; offset += x; }
    p.for_range(1, p.n, w => {
        for i in (w * size)..min((w + 1) * size, len(xs)) { out[i] += starts[w]; }
    });
    out
}

def positives(xs: [long]) -> [long] {
    let out: [long] = [];
    for x in xs { if x > 0 { out += x; } }
    out
}

def compact(p: par.Pool, xs: [long]) -> [long] {
    par.arr(xs).with_pool(p).filter(x => x > 0).collect()
}

def bins(xs: [long]) -> [long] {
    let out: [long] = [0; 64];
    for x in xs { out[x % 64]++; }
    out
}

def histogram(p: par.Pool, xs: [long]) -> [long] {
    let out: [long] = [0; 64];
    p.for_range(0, len(xs), i => { atomic_add(out, xs[i] % 64, 1); });
    out
}

def stencil(src: [long], n: long) -> [long] {
    let out = src[:];
    for y in 0..n {
        for x in 0..n {
            let i = y * n + x;
            out[i] = src[max(0, y - 1) * n + x] + src[min(n - 1, y + 1) * n + x]
                + src[y * n + max(0, x - 1)] + src[y * n + min(n - 1, x + 1)];
        }
    }
    out
}

def rows(p: par.Pool, src: [long], n: long) -> [long] {
    let out = src[:];
    p.for_2d(n, n, (x, y) => {
        let i = y * n + x;
        out[i] = src[if y == 0 { i } else { i - n }] + src[if y + 1 == n { i } else { i + n }]
            + src[if x == 0 { i } else { i - 1 }] + src[if x + 1 == n { i } else { i + 1 }];
    });
    out
}

def square(a: [long], n: long) -> [long] {
    let out = a[:];
    for y in 0..n {
        for x in 0..n {
            let sum = 0;
            for k in 0..n { sum += a[y * n + k] * a[k * n + x]; }
            out[y * n + x] = sum;
        }
    }
    out
}

def cells(p: par.Pool, a: [long], n: long) -> [long] {
    let out = a[:];
    p.for_2d(n, n, (x, y) => {
        let sum = 0;
        for k in 0..n { sum += a[y * n + k] * a[k * n + x]; }
        out[y * n + x] = sum;
    });
    out
}

def bfs(graph: [[long]]) -> [long] {
    let dist = range(len(graph)).fill(-1);
    if !len(graph) { return dist; }
    let queue = [0];
    dist[0] = 0;
    while len(queue) {
        let v = queue.shift()!;
        for w in graph[v] {
            if dist[w] == -1 { dist[w] = dist[v] + 1; queue += w; }
        }
    }
    dist
}

def frontier(p: par.Pool, graph: [[long]]) -> [long] {
    let dist = range(len(graph)).fill(-1);
    if !len(graph) { return dist; }
    let current = [0];
    dist[0] = 0;
    let level = 0;
    while len(current) {
        level++;
        let parts: [[long]] = [];
        for i in 0..len(current) { let part: [long] = []; parts += part; }
        p.for_range(0, len(current), i => {
            for w in graph[current[i]] {
                if atomic_cas(dist, w, -1, level) == -1 { parts[i] += w; }
            }
        });
        current = parts.flat();
    }
    dist
}

def mapped(p: par.Pool, graph: [[long]]) -> [long] {
    let dist = range(len(graph)).fill(-1);
    if !len(graph) { return dist; }
    let current = [0];
    dist[0] = 0;
    let level = 0;
    while len(current) {
        level++;
        let work = par.arr(current).with_pool(p);
        current = par.map_to<long, [long]>(work, v => {
            let next: [long] = [];
            for w in graph[v] {
                if atomic_cas(dist, w, -1, level) == -1 { next += w; }
            }
            next
        }).collect().flat();
    }
    dist
}

def merge_sort(p: par.Pool, a: [long], parallel: bool) -> [long] {
    if len(a) < 1024 { return a.sorted((x, y) => x - y); }
    let m = len(a) / 2;
    let halves = [a[:m], a[m:]];
    if parallel {
        p.for_range(0, 2, i => { halves[i] = merge_sort(p, halves[i], true); });
    } else {
        for i in 0..2 { halves[i] = self(p, halves[i], false); }
    }
    merge(halves[0], halves[1])
}

def merge(left: [long], right: [long]) -> [long] {
    let out = left + right;
    let l = 0;
    let r = 0;
    for i in 0..len(out) {
        if r == len(right) || (l < len(left) && left[l] <= right[r]) {
            out[i] = left[l]; l++;
        } else {
            out[i] = right[r]; r++;
        }
    }
    out
}

// No task waits on the pool. Finish each level before queuing its parents.
def batched(p: par.Pool, a: [long]) -> [long] {
    if len(a) < 1024 { return a.sorted((x, y) => x - y); }
    let parts: [[long]] = [];
    let n = (len(a) + 1023) / 1024;
    for i in 0..n { parts += a[i * 1024:min((i + 1) * 1024, len(a))]; }
    p.scope(s => {
        for i in 0..n { s.spawn(() => { parts[i] = parts[i].sorted((x, y) => x - y); }); }
    });
    while n > 1 {
        let next = parts[:(n + 1) / 2];
        p.scope(s => {
            for i in 0..(n / 2) {
                s.spawn(() => { next[i] = merge(parts[2 * i], parts[2 * i + 1]); });
            }
        });
        if n % 2 { next[n / 2] = parts[n - 1]; }
        parts = next;
        n = len(parts);
    }
    parts[0]
}

def run(p: par.Pool, n: long) -> void {
    let xs = range(n).fill(i => if i % 5 == 0 { i % 61 } else { 0 });
    measure("prefix", () => prefix(xs), () => chunks(p, xs));
    measure("compact", () => positives(xs), () => compact(p, xs));
    measure("histogram", () => bins(xs), () => histogram(p, xs));
    measure("merge", () => merge_sort(p, xs, false), () => merge_sort(p, xs, true));
    measure("scope", () => merge_sort(p, xs, false), () => batched(p, xs));
    measure("sort", () => merge_sort(p, xs, false), () => par.arr<long>(xs).with_pool(p).sort().collect());
    let side = min(n, 93);
    let matrix = range(side * side).fill(i => i % 11);
    measure("matrix", () => square(matrix, side), () => cells(p, matrix, side));
    let width = if n > 65539 { 2049 } else { min(n, 513) };
    let pixels = range(width * width);
    measure("stencil", () => stencil(pixels, width), () => rows(p, pixels, width));
    let graph: [[long]] = [];
    for i in 0..min(n, 8191) {
        let edges: [long] = [];
        for j in 1..(2 + i % 7) { edges += (i * 3 + j) % min(n, 8191); }
        graph += edges;
    }
    measure("bfs", () => bfs(graph), () => frontier(p, graph));
    measure("map_bfs", () => bfs(graph), () => mapped(p, graph));
}

for workers in [1, 4] {
    let p = par.pool(workers);
    println("workers=", workers, " workload length serial_us parallel_us");
    for n in [0, 1, 13, 65539] { run(p, n); }
    if len(argv()) > 1 { run(p, 4194307); }
    p.close();
}
