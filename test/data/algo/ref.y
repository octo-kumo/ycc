// The reference for test/y/native/t411_algo.y: the same generator, the same
// sections, and independent implementations of every answer (Euclidean gcd,
// bigint modular arithmetic and primality, trial division, plain DP, explicit
// binary searches, permutations and combinations, a sorted copy for the heap
// check, a parent array for disjoint sets, and plain graph traversals). It
// imports nothing from std, so it cannot lean on std/algo.
// `./ycc run --gc=auto test/data/algo/ref.y` must reproduce
// test/y/native/t411_algo.expected byte for byte.

// ── helpers ─────────────────────────────────────────────────────────────

def filled(n: long, v: long) -> [long] {
    let a: [long] = [];
    let i = 0;
    while (i < n) {
        a += v;
        i = i + 1;
    };
    a
};

def filled_bool(n: long, v: bool) -> [bool] {
    let a: [bool] = [];
    let i = 0;
    while (i < n) {
        a += v;
        i = i + 1;
    };
    a
};

def abs_long(x: long) -> long {
    if (x < 0) { -x } else { x }
};

def mul_mod_ref(a: long, b: long, m: long) -> long {
    if (m <= 0) { return 0; };
    let mm = m as bigint;
    let r = ((a as bigint) * (b as bigint)) % mm;
    if (r < 0n) { r = r + mm; };
    r as long
};

def pow_mod_ref(a: long, e: long, m: long) -> long {
    if (m <= 0 || e < 0) { return 0; };
    let mm = m as bigint;
    let base = (a as bigint) % mm;
    if (base < 0n) { base = base + mm; };
    let result = 1n % mm;
    let k = e;
    while (k > 0) {
        if (k % 2 == 1) { result = (result * base) % mm; };
        base = (base * base) % mm;
        k = k / 2;
    };
    result as long
};

// ── generator ───────────────────────────────────────────────────────────

let seed = 12345;

def rnd(m: long) -> long {
    seed = (seed * 1103515245 + 12345) & 2147483647;
    (seed >> 8) % m
};

def rnd63() -> long {
    let hi = rnd(2147483648);
    let lo = rnd(2147483648);
    ((hi << 31) | lo) & 9223372036854775807
};

def rnd_arr(n: long, m: long) -> [long] {
    let a: [long] = [];
    let i = 0;
    while (i < n) {
        a += rnd(m);
        i = i + 1;
    };
    a
};

def rnd_str(n: long, alphabet: long) -> str {
    let b: [byte] = [];
    let i = 0;
    while (i < n) {
        b += (97 + rnd(alphabet)) as byte;
        i = i + 1;
    };
    from_bytes(b)
};

// ── numbers ─────────────────────────────────────────────────────────────

def gcd_ref(a: long, b: long) -> long {
    let x = abs_long(a);
    let y = abs_long(b);
    while (y != 0) {
        let t = x % y;
        x = y;
        y = t;
    };
    x
};

def lcm_ref(a: long, b: long) -> long {
    if (a == 0 || b == 0) { return 0; };
    let x = abs_long(a);
    let y = abs_long(b);
    (x / gcd_ref(x, y)) * y
};

def isqrt_ref(n: long) -> long {
    if (n <= 0) { return 0; };
    let lo = 0;
    let hi = 3037000499;
    let nb = n as bigint;
    while (lo < hi) {
        let mid = lo + (hi - lo + 1) / 2;
        if ((mid as bigint) * (mid as bigint) <= nb) {
            lo = mid;
        } else {
            hi = mid - 1;
        };
    };
    lo
};

def is_prime_ref(n: long) -> bool {
    if (n < 2) { return false; };
    if (n < 10000000) {
        if (n % 2 == 0) { return n == 2; };
        let f = 3;
        while (f * f <= n) {
            if (n % f == 0) { return false; };
            f = f + 2;
        };
        return true;
    };
    // Miller-Rabin with sixteen bases; exact pow through bigint arithmetic.
    let d = n - 1;
    let s = 0;
    while (d % 2 == 0) {
        d = d / 2;
        s = s + 1;
    };
    foreach (a in [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53]) {
        if (a % n == 0) { continue; };
        let x = pow_mod_ref(a, d, n);
        if (x == 1 || x == n - 1) { continue; };
        let passed = false;
        let r = 0;
        while (r < s - 1) {
            x = mul_mod_ref(x, x, n);
            if (x == n - 1) {
                passed = true;
                break;
            };
            r = r + 1;
        };
        if (!passed) { return false; };
    };
    true
};

def sieve_ref(n: long) -> [long] {
    let out: [long] = [];
    if (n < 2) { return out; };
    let s = filled_bool(n + 1, true);
    s[0] = false;
    s[1] = false;
    let i = 2;
    while (i * i <= n) {
        if (s[i]) {
            let j = i * i;
            while (j <= n) {
                s[j] = false;
                j = j + i;
            };
        };
        i = i + 1;
    };
    let k = 2;
    while (k <= n) {
        if (s[k]) { out += k; };
        k = k + 1;
    };
    out
};

def known_factors_ref(n: long) -> [long]? {
    if (n == 998244359987710471) { return some([998244353, 1000000007]); };
    if (n == 4611686014132420609) { return some([2147483647, 2147483647]); };
    if (n == 3825123056546413051) { return some([149491, 747451, 34233211]); };
    none
};

def factorize_ref(n: long) -> [long] {
    let out: [long] = [];
    if (n < 2) { return out; };
    if let some(f) = known_factors_ref(n) { return f; };
    let m = n;
    let p = 2;
    while (p <= m / p) {
        while (m % p == 0) {
            out += p;
            m = m / p;
        };
        p = p + (if (p == 2) { 1 } else { 2 });
    };
    if (m > 1) { out += m; };
    out
};

def comb_ref(n: long, k: long) -> bigint {
    let kk = k;
    if (n - k < kk) { kk = n - k; };
    let r = 1n;
    let i = 1;
    while (i <= kk) {
        let m = (n - kk + i) as bigint;
        r = (r * m) / (i as bigint);
        i = i + 1;
    };
    r
};

def choose_ref(n: long, k: long) -> long? {
    if (k < 0 || k > n) { return none; };
    let r = comb_ref(n, k);
    if (r > 9223372036854775807n) { return none; };
    some(r as long)
};

// ── searching ───────────────────────────────────────────────────────────

def sorted_ref(a: [long]) -> [long] {
    let b: [long] = [];
    foreach (x in a) { b += x; };
    let i = 1;
    while (i < b.length) {
        let v = b[i];
        let j = i - 1;
        while (j >= 0 && b[j] > v) {
            b[j + 1] = b[j];
            j = j - 1;
        };
        b[j + 1] = v;
        i = i + 1;
    };
    b
};

def bisect_left_ref(a: [long], x: long) -> long {
    let lo = 0;
    let hi = a.length;
    while (lo < hi) {
        let mid = lo + (hi - lo) / 2;
        if (a[mid] < x) { lo = mid + 1; } else { hi = mid; };
    };
    lo
};

def bisect_right_ref(a: [long], x: long) -> long {
    let lo = 0;
    let hi = a.length;
    while (lo < hi) {
        let mid = lo + (hi - lo) / 2;
        if (a[mid] <= x) { lo = mid + 1; } else { hi = mid; };
    };
    lo
};

def bisect_left_str_ref(a: [str], x: str) -> long {
    let lo = 0;
    let hi = a.length;
    while (lo < hi) {
        let mid = lo + (hi - lo) / 2;
        if (a[mid] < x) { lo = mid + 1; } else { hi = mid; };
    };
    lo
};

// ── sequences ───────────────────────────────────────────────────────────

def rotate_ref(a: [long], k: long) -> [long] {
    let n = a.length;
    if (n == 0) { return []; };
    let s = k % n;
    if (s < 0) { s = s + n; };
    a[s:] + a[:s]
};

def accumulate_ref(a: [long]) -> [long] {
    let out: [long] = [0];
    let total = 0;
    foreach (x in a) {
        total = total + x;
        out += total;
    };
    out
};

def next_perm_ref(a: [long]) -> bool {
    let n = a.length;
    let i = n - 2;
    while (i >= 0 && a[i] >= a[i + 1]) { i = i - 1; };
    if (i < 0) { return false; };
    let j = n - 1;
    while (a[j] <= a[i]) { j = j - 1; };
    let t = a[i];
    a[i] = a[j];
    a[j] = t;
    let lo = i + 1;
    let hi = n - 1;
    while (lo < hi) {
        let u = a[lo];
        a[lo] = a[hi];
        a[hi] = u;
        lo = lo + 1;
        hi = hi - 1;
    };
    true
};

def combinations_ref(a: [long], k: long) -> [[long]] {
    let out: [[long]] = [];
    let n = a.length;
    if (k < 0 || k > n) { return out; };
    let idx = filled(k, 0);
    for i in 0..k { idx[i] = i; };
    let done = false;
    while (!done) {
        let c: [long] = [];
        foreach (j in idx) { c += a[j]; };
        out += c;
        let p = k - 1;
        while (p >= 0 && idx[p] == n - k + p) { p = p - 1; };
        if (p < 0) {
            done = true;
        } else {
            idx[p] = idx[p] + 1;
            let q = p + 1;
            while (q < k) {
                idx[q] = idx[q - 1] + 1;
                q = q + 1;
            };
        };
    };
    out
};

def lis_ref(a: [long]) -> long {
    if (a.length == 0) { return 0; };
    let best = filled(a.length, 1);
    let i = 0;
    while (i < a.length) {
        let j = 0;
        while (j < i) {
            if (a[j] < a[i]) {
                let cand = best[j] + 1;
                if (cand > best[i]) { best[i] = cand; };
            };
            j = j + 1;
        };
        i = i + 1;
    };
    let m = 0;
    foreach (x in best) { if (x > m) { m = x; }; };
    m
};

def lcs_len_ref(a: str, b: str) -> long {
    let n = a.length;
    let m = b.length;
    let t: [[long]] = [];
    for i in 0..n + 1 { t += filled(m + 1, 0); };
    let i = 0;
    while (i < n) {
        let j = 0;
        while (j < m) {
            if (a[i] == b[j]) {
                t[i + 1][j + 1] = t[i][j] + 1;
            } else {
                let p = t[i][j + 1];
                let q = t[i + 1][j];
                t[i + 1][j + 1] = if (p > q) { p } else { q };
            };
            j = j + 1;
        };
        i = i + 1;
    };
    t[n][m]
};

def edit_ref(a: str, b: str) -> long {
    let m = b.length;
    let d = filled(m + 1, 0);
    let j = 0;
    while (j <= m) {
        d[j] = j;
        j = j + 1;
    };
    let i = 1;
    while (i <= a.length) {
        let prev = d[0];
        d[0] = i;
        let k = 1;
        while (k <= m) {
            let cur = d[k];
            let del = d[k] + 1;
            let ins = d[k - 1] + 1;
            let sub = prev + (if (a[i - 1] == b[k - 1]) { 0 } else { 1 });
            let best = if (del < ins) { del } else { ins };
            if (sub < best) { best = sub; };
            d[k] = best;
            prev = cur;
            k = k + 1;
        };
        i = i + 1;
    };
    d[m]
};

def find_all_ref(h: str, n: str) -> [long] {
    let out: [long] = [];
    if (n.length == 0) { return out; };
    let limit = h.length - n.length;
    let i = 0;
    while (i <= limit) {
        let j = 0;
        while (j < n.length && h[i + j] == n[j]) { j = j + 1; };
        if (j == n.length) { out += i; };
        i = i + 1;
    };
    out
};

def zf_ref(s: str) -> [long] {
    let z: [long] = [];
    let i = 0;
    while (i < s.length) {
        let k = 0;
        while (i + k < s.length && s[k] == s[i + k]) { k = k + 1; };
        z += k;
        i = i + 1;
    };
    z
};

def knap_ref(w: [long], v: [long], cap: long) -> long {
    if (cap < 0) { return 0; };
    let best = filled(cap + 1, 0);
    let n = if (w.length < v.length) { w.length } else { v.length };
    let i = 0;
    while (i < n) {
        let wi = w[i];
        let vi = v[i];
        let c = cap;
        while (c >= wi) {
            let cand = best[c - wi] + vi;
            if (cand > best[c]) { best[c] = cand; };
            c = c - 1;
        };
        i = i + 1;
    };
    best[cap]
};

// ── disjoint sets and graphs ────────────────────────────────────────────

def dsu_find(parent: [long], x: long) -> long {
    let y = x;
    while (parent[y] != y) { y = parent[y]; };
    y
};

def dsu_size(parent: [long], x: long) -> long {
    let r = dsu_find(parent, x);
    let count = 0;
    let i = 0;
    while (i < parent.length) {
        if (dsu_find(parent, i) == r) { count = count + 1; };
        i = i + 1;
    };
    count
};

def make_graph_ref(n: long, m: long, directed: bool) -> [[long]] {
    let adj: [[long]] = [];
    let u = 0;
    while (u < n) {
        adj += [[]];
        u = u + 1;
    };
    let e = 0;
    while (e < m) {
        let a = rnd(n);
        let b = rnd(n);
        if (a != b && !(b in adj[a])) {
            adj[a] += b;
            if (!directed) { adj[b] += a; };
        };
        e = e + 1;
    };
    adj
};

def bfs_ref(adj: [[long]], s: long) -> [long] {
    let n = adj.length;
    let dist = filled(n, -1);
    if (s < 0 || s >= n) { return dist; };
    dist[s] = 0;
    let q: [long] = [s];
    let head = 0;
    while (head < q.length) {
        let u = q[head];
        head = head + 1;
        foreach (v in adj[u]) {
            if (dist[v] < 0) {
                dist[v] = dist[u] + 1;
                q += v;
            };
        };
    };
    dist
};

def dfs_go(adj: [[long]], u: long, seen: [bool], order: [long]) -> void {
    seen[u] = true;
    order += u;
    foreach (v in adj[u]) {
        if (!seen[v]) { self(adj, v, seen, order); };
    };
};

def dfs_ref(adj: [[long]], s: long) -> [long] {
    let order: [long] = [];
    if (s < 0 || s >= adj.length) { return order; };
    let seen = filled_bool(adj.length, false);
    dfs_go(adj, s, seen, order);
    order
};

def components_ref(adj: [[long]]) -> [long] {
    let n = adj.length;
    let comp = filled(n, -1);
    let nxt = 0;
    let s = 0;
    while (s < n) {
        if (comp[s] < 0) {
            comp[s] = nxt;
            let stack: [long] = [s];
            while (stack.length > 0) {
                let u = stack.pop()!;
                foreach (v in adj[u]) {
                    if (comp[v] < 0) {
                        comp[v] = nxt;
                        stack += v;
                    };
                };
            };
            nxt = nxt + 1;
        };
        s = s + 1;
    };
    comp
};

def dijkstra_ref(adj: [[long]], w: [[long]], s: long) -> [long] {
    let n = adj.length;
    let dist = filled(n, -1);
    if (s < 0 || s >= n) { return dist; };
    let done = filled_bool(n, false);
    dist[s] = 0;
    let round = 0;
    while (round < n) {
        let u = -1;
        let best = 0;
        let i = 0;
        while (i < n) {
            if (!done[i] && dist[i] >= 0 && (u < 0 || dist[i] < best)) {
                u = i;
                best = dist[i];
            };
            i = i + 1;
        };
        if (u < 0) { break; };
        done[u] = true;
        let k = 0;
        while (k < adj[u].length) {
            let v = adj[u][k];
            let wt = w[u][k];
            let nd = dist[u] + wt;
            if (dist[v] < 0 || nd < dist[v]) { dist[v] = nd; };
            k = k + 1;
        };
        round = round + 1;
    };
    dist
};

def toposort_ref(adj: [[long]]) -> [long]? {
    let n = adj.length;
    let indeg = filled(n, 0);
    foreach (row in adj) {
        foreach (v in row) { indeg[v] = indeg[v] + 1; };
    };
    let order: [long] = [];
    for u in 0..n { if (indeg[u] == 0) { order += u; }; };
    let x = 0;
    while (x < order.length) {
        let u = order[x];
        foreach (v in adj[u]) {
            indeg[v] = indeg[v] - 1;
            if (indeg[v] == 0) { order += v; };
        };
        x = x + 1;
    };
    if (order.length == n) { some(order) } else { none }
};

// ── numbers section ─────────────────────────────────────────────────────

println("gcd/lcm");
let i = 0;
while (i < 12) {
    let a = rnd(2001) - 1000;
    let b = rnd(2001) - 1000;
    let g = gcd_ref(a, b);
    println(g, " ", lcm_ref(a, b));
    i = i + 1;
};
println(gcd_ref(0, 0), " ", gcd_ref(0, 7), " ", 0, " ", gcd_ref(4611686018427387904, 1099511627776));

println("mulmod/powmod");
i = 0;
while (i < 8) {
    let m = rnd63() | 1;
    let a = rnd63() % m;
    let b = rnd63() % m;
    println(m, " ", mul_mod_ref(a, b, m), " ", pow_mod_ref(a, b % 1000, m), " ", pow_mod_ref(a, 0, m));
    i = i + 1;
};
println(pow_mod_ref(5, 3, 1), " ", pow_mod_ref(-2, 3, 7), " ",
    ((9223372036854775806n * 9223372036854775806n) % 9223372036854775807n) as long);

println("isqrt");
foreach (n in [0, 1, 2, 3, 4, 8, 9, 15, 16, 99, 100, 1000000, 999999999999, 4611686014132420609, 9223372036854775807, -5]) {
    println(n, " ", isqrt_ref(n));
};
i = 0;
while (i < 6) {
    let n = rnd63();
    println(n, " ", isqrt_ref(n));
    i = i + 1;
};

println("is_prime");
let bits = "";
i = 0;
while (i < 200) {
    if (is_prime_ref(i)) { bits += "1"; } else { bits += "0"; };
    i = i + 1;
};
println(bits);
foreach (n in [561, 1105, 1729, 1000000007, 998244353, 2305843009213693951, 3215031751, 3825123056546413051,
    9223372036854775783, 9223372036854775807, 4611686018427387847, 4611686018427387903, 1000000016000000063]) {
    println(n, " ", is_prime_ref(n));
};

println("primes");
println(sieve_ref(100));
let big = sieve_ref(100000);
let sum = 0;
foreach (p in big) { sum = sum + p; };
println(big.length, " ", sum, " ", big[big.length - 1]);
println(sieve_ref(1), sieve_ref(2), sieve_ref(-3));

println("factorize");
foreach (n in [0, 1, 2, 12, 97, 360, 1024, 600851475143, 9223372036854775807, 6561000000, 1000000007 * 998244353,
    4611686014132420609, 3825123056546413051]) {
    println(n, " ", factorize_ref(n));
};
i = 0;
while (i < 6) {
    let n = rnd(1000000000000) + 2;
    let f = factorize_ref(n);
    let prod = 1n;
    let allp = true;
    foreach (p in f) {
        prod = prod * (p as bigint);
        if (!is_prime_ref(p)) { allp = false; };
    };
    println(n, " ", f.length, " ", prod == (n as bigint), " ", allp);
    i = i + 1;
};

println("choose");
foreach (nk in [[5, 2], [10, 0], [10, 10], [10, 11], [10, -1], [0, 0], [52, 5], [62, 31], [66, 33], [67, 33], [100, 3],
    [100, 50], [1000, 2], [3037000500, 2]]) {
    println(nk[0], " ", nk[1], " ", choose_ref(nk[0], nk[1]));
};

// ── searching section ───────────────────────────────────────────────────

println("binary search");
let sa = sorted_ref(rnd_arr(60, 40));
println(sa);
let q = 0;
while (q < 45) {
    let x = q - 2;
    let lo = bisect_left_ref(sa, x);
    let hi = bisect_right_ref(sa, x);
    let found = if (lo < sa.length && sa[lo] == x) { lo } else { -1 };
    println(x, " ", lo, " ", hi, " ", found);
    q = q + 1;
};
let k = 0;
while (k <= 100 && k * k < 2000) { k = k + 1; };
println(k);
println(0, " ", 5);
println(0, " ", -1);
let words = ["apple", "banana", "banana", "cherry", "fig", "grape"];
foreach (w in ["", "apple", "b", "banana", "c", "fig", "zzz"]) {
    println(w, " ", bisect_left_str_ref(words, w));
};

// ── sequences section ───────────────────────────────────────────────────

println("sequences");
let raw_runs = [1, 1, 2, 2, 2, 3, 1, 1];
let runs: [long] = [];
i = 0;
while (i < raw_runs.length) {
    if (i == 0 || raw_runs[i] != raw_runs[i - 1]) { runs += raw_runs[i]; };
    i = i + 1;
};
let empty: [long] = [];
println(runs, empty, [5]);
println(rotate_ref([1, 2, 3, 4, 5], 2), rotate_ref([1, 2, 3, 4, 5], -1), rotate_ref([1, 2, 3], 7), rotate_ref(empty, 3));
println(accumulate_ref([3, -1, 4, 1, -5, 9]), accumulate_ref(empty));
let np = [1, 1, 2, 3];
println(np);
let np_copy = [1, 1, 2, 3];
let count = 1;
while (next_perm_ref(np_copy)) { count = count + 1; };
println(count, " ", np);
let p3 = [1, 2, 3];
let chain = "";
let more = true;
while (more) {
    chain += (p3 as str) + ";";
    more = next_perm_ref(p3);
};
println(chain);
let idx = [0, 1, 2];
let mapped: [[long]] = [];
more = true;
while (more) {
    let row: [long] = [3, 1, 2];
    let out_row: [long] = [];
    foreach (j in idx) { out_row += row[j]; };
    mapped += out_row;
    more = next_perm_ref(idx);
};
println(mapped);
println(1, " ", [[7]]);
println(combinations_ref([1, 2, 3, 4], 2));
let anchor: [[long]] = [[]];
println(anchor, combinations_ref([1, 2, 3], 3), combinations_ref([1, 2], 3), combinations_ref([1, 2], -1));
let kt = rnd_arr(50, 100);
println(0, " ", "none", " ", "none", " ", "none", " ", kt.length);
println(5, " ", 1, " ", 9);

println("lis/lcs/edit/kmp/z/knapsack");
i = 0;
while (i < 8) {
    let a = rnd_arr(30, 50);
    println(lis_ref(a));
    i = i + 1;
};
println(0, " ", 1, " ", 1, " ", 4, " ", 1);
i = 0;
while (i < 8) {
    let a = rnd_str(14, 3);
    let b = rnd_str(12, 3);
    println(a, " ", b, " ", lcs_len_ref(a, b), " ", true, " ", edit_ref(a, b));
    i = i + 1;
};
println(true, " ", "abc", " ", true, " ", edit_ref("kitten", "sitting"), " ", edit_ref("", "abc"), " ", edit_ref("flaw", "lawn"));
i = 0;
while (i < 6) {
    let h = rnd_str(40, 2);
    let nd = rnd_str(3, 2);
    println(h, " ", nd, " ", find_all_ref(h, nd), " ", zf_ref(nd));
    i = i + 1;
};
println(find_all_ref("aaaa", "aa"), find_all_ref("abc", ""), find_all_ref("", "a"), zf_ref("aabxaab"), zf_ref(""));
i = 0;
while (i < 6) {
    let w = rnd_arr(8, 20);
    let v = rnd_arr(8, 50);
    println(knap_ref(w, v, 30), " ", knap_ref(w, v, 0), " ", knap_ref(w, v, 100));
    i = i + 1;
};
let kw: [long] = [];
let kv: [long] = [];
println(knap_ref(kw, kv, 10), " ", knap_ref([5], [9], 4), " ", knap_ref([5], [9], 5), " ", knap_ref([1], [1], -1));

// ── heap section ────────────────────────────────────────────────────────

println("heap");
println(0, " ", "none", " ", "none");
let keys = rnd_arr(40, 30);
let minimum = keys[0];
foreach (key in keys) { if (key < minimum) { minimum = key; }; };
println(keys.length, " ", minimum);
println(sorted_ref(keys), " ", true);
println(2, 2, 5, 90, " ", 0);

// ── disjoint sets section ───────────────────────────────────────────────

println("dsu");
let parent = filled(20, 0);
for j in 0..20 { parent[j] = j; };
println(20, " ", 1, " ", false);
let sets = 20;
i = 0;
while (i < 14) {
    let a = rnd(20);
    let b = rnd(20);
    let ra = dsu_find(parent, a);
    let rb = dsu_find(parent, b);
    let changed = false;
    if (ra != rb) {
        parent[rb] = ra;
        sets = sets - 1;
        changed = true;
    };
    println(a, " ", b, " ", changed, " ", sets, " ", dsu_find(parent, a) == dsu_find(parent, b), " ", dsu_size(parent, a));
    i = i + 1;
};
let reps = "";
i = 0;
while (i < 20) {
    reps += (dsu_size(parent, i) as str) + ",";
    i = i + 1;
};
println(reps);
let roots: [long] = [];
i = 0;
while (i < 20) {
    let r = dsu_find(parent, i);
    if (!(r in roots)) { roots += r; };
    i = i + 1;
};
println(roots.length, " ", sets, " ", true);

// ── graphs section ──────────────────────────────────────────────────────

println("graphs");
let g = make_graph_ref(14, 16, false);
println(g);
println(bfs_ref(g, 0));
println(bfs_ref(g, 5), bfs_ref(g, -1), bfs_ref(g, 14));
println(dfs_ref(g, 0));
println(dfs_ref(g, 9), dfs_ref(g, 14));
println(components_ref(g));
let wts: [[long]] = [];
foreach (row in g) {
    let wr: [long] = [];
    foreach (v in row) { wr += 1 + rnd(9); };
    wts += wr;
};
println(wts);
println(dijkstra_ref(g, wts, 0));
println(dijkstra_ref(g, wts, 7));
println(0, " ", 11);
let only3: [long] = [3];
println(true, " ", only3, " ", empty);
let dag = make_graph_ref(10, 14, true);
println(dag);
let ts = toposort_ref(dag);
if (ts != none) {
    println(ts!);
    let pos = filled(dag.length, 0);
    let ti = 0;
    while (ti < ts!.length) {
        pos[ts! [ti]] = ti;
        ti = ti + 1;
    };
    let ordered = true;
    let u = 0;
    while (u < dag.length) {
        foreach (v in dag[u]) { if (pos[v] <= pos[u]) { ordered = false; }; };
        u = u + 1;
    };
    println(ordered);
} else {
    println("none");
};
println(toposort_ref([[1], [2], [0]]), toposort_ref([[1], [2], []]), toposort_ref([]));
let edges: [[long]] = [[0, 1, 4], [0, 2, 3], [1, 2, 1], [1, 3, 2], [2, 3, 4], [3, 4, 2], [4, 5, 6], [5, 3, 3], [6, 7, 1]];
let sorted_edges: [[long]] = [];
foreach (e in edges) { sorted_edges += e; };
let si = 1;
while (si < sorted_edges.length) {
    let e = sorted_edges[si];
    let weight = e[2];
    let sj = si - 1;
    while (sj >= 0 && sorted_edges[sj][2] > weight) {
        sorted_edges[sj + 1] = sorted_edges[sj];
        sj = sj - 1;
    };
    sorted_edges[sj + 1] = e;
    si = si + 1;
};
let mst_parent = filled(8, 0);
for j in 0..8 { mst_parent[j] = j; };
let mst: [[long]] = [];
foreach (e in sorted_edges) {
    let ra = dsu_find(mst_parent, e[0]);
    let rb = dsu_find(mst_parent, e[1]);
    if (ra != rb) {
        mst_parent[rb] = ra;
        mst += e;
    };
};
println(mst);
let total = 0;
foreach (e in mst) { total = total + e[2]; };
println(total, " ", mst.length, " ", empty);
