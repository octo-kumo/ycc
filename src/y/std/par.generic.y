// ── Parallel array pipelines (explicit .collect() materialization) ─────────

type ParArr<T> = {
    data: [T],
    p: par.Pool,
    chunk: long,
};

/** Wrap an array for parallel `.map()`, `.filter()`, `.sort()`, `.reduce()`, `.collect()`. */
def arr<T>(xs: [T]) -> ParArr<T> {
    { data: xs, p: par.default_pool(), chunk: 0 }
}

def (pa: ParArr<T>) with_pool(p: par.Pool) -> ParArr<T> {
    { data: pa.data, p: p, chunk: pa.chunk }
};

def (pa: ParArr<T>) with_chunk(c: long) -> ParArr<T> {
    { data: pa.data, p: pa.p, chunk: c }
};

/** Materialize the parallel array back to a `[T]`. */
def (pa: ParArr<T>) collect() -> [T] {
    pa.data
};

/** Parallel element-wise map across N CPU cores (same element type). */
def (pa: ParArr<T>) map(f: (T) -> T) -> ParArr<T> {
    let src = pa.data;
    let n = len(src);
    if (n == 0) {
        let empty: [T] = [];
        return { data: empty, p: pa.p, chunk: pa.chunk };
    };
    let out: [T] = src[:];
    out[0] = f(src[0]);
    if (n > 1) {
        pa.p.run_chunks(1, n, pa.chunk, (lo: long, hi: long) => {
            for i in lo..hi {
                out[i] = f(src[i]);
            };
        });
    };
    { data: out, p: pa.p, chunk: pa.chunk }
};

/** Parallel element-wise map across N CPU cores to a new element type `U`. */
def map_to<T, U>(pa: ParArr<T>, f: (T) -> U) -> ParArr<U> {
    let src = pa.data;
    let n = len(src);
    if (n == 0) {
        let empty: [U] = [];
        return { data: empty, p: pa.p, chunk: pa.chunk };
    };
    let first = f(src[0]);
    let out: [U] = [first];
    while (len(out) * 2 <= n) {
        let cur = out[:];
        for i in 0..len(cur) { out += cur[i]; };
    };
    let rem = n - len(out);
    for i in 0..rem { out += first; };
    if (n > 1) {
        pa.p.run_chunks(1, n, pa.chunk, (lo: long, hi: long) => {
            for i in lo..hi {
                out[i] = f(src[i]);
            };
        });
    };
    { data: out, p: pa.p, chunk: pa.chunk }
};

/** Parallel order-preserving filter across N CPU cores. */
def (pa: ParArr<T>) filter(pred: (T) -> bool) -> ParArr<T> {
    let src = pa.data;
    let n = len(src);
    if (n == 0) {
        let empty: [T] = [];
        return { data: empty, p: pa.p, chunk: pa.chunk };
    };
    let nw = pa.p.n;
    if (nw <= 1 || n < 256) {
        let out: [T] = [];
        for i in 0..n {
            let x = src[i];
            if (pred(x)) { out += x; };
        };
        return { data: out, p: pa.p, chunk: pa.chunk };
    };
    let parts: [[T]] = [];
    for k in 0..nw {
        let bucket: [T] = [];
        parts += bucket;
    };
    let seg = (n + nw - 1) / nw;
    pa.p.run_chunks(0, nw, 1, (lo_w: long, hi_w: long) => {
        for w in lo_w..hi_w {
            let a = w * seg;
            let b = a + seg;
            if (b > n) { b = n; };
            let local_out: [T] = [];
            for i in a..b {
                let x = src[i];
                if (pred(x)) { local_out += x; };
            };
            parts[w] = local_out;
        };
    });
    let out: [T] = [];
    for w in 0..nw {
        let bk = parts[w];
        for i in 0..len(bk) { out += bk[i]; };
    };
    { data: out, p: pa.p, chunk: pa.chunk }
}

// Only value-like seeds can be shared between independent folds. A reducer
// may mutate its accumulator: sharing a record, array or map would race, and
// using the first element of a segment as scratch would mutate the input.
def par_scalar_seed<T>(seed: T) -> bool {
    match typeof(seed) {
        "long" | "float" | "f32" | "bool" | "str" | "bigint" | "byte" |
        "i8" | "u8" | "i16" | "u16" | "i32" | "u32" | "i64" | "u64" => true,
        _ => false
    }
}

/** Parallel reduction across N CPU cores (same element type). */
def (pa: ParArr<T>) reduce(init: T, op: (T, T) -> T) -> T {
    let src = pa.data;
    let n = len(src);
    if (n == 0) { return init; };
    let nw = pa.p.n;
    if (nw <= 1 || n < 256 || !par_scalar_seed(init)) {
        let acc = init;
        for i in 0..n { acc = op(acc, src[i]); };
        return acc;
    };
    let parts: [T] = [];
    let has: [bool] = [];
    for k in 0..nw { parts += init; has += false; };
    let seg = (n + nw - 1) / nw;
    pa.p.run_chunks(0, nw, 1, (lo_w: long, hi_w: long) => {
        for w in lo_w..hi_w {
            let a = w * seg;
            let b = a + seg;
            if (b > n) { b = n; };
            if (a < b) {
                let acc = src[a];
                for i in (a + 1)..b { acc = op(acc, src[i]); };
                parts[w] = acc;
                has[w] = true;
            };
        };
    });
    let total = init;
    for w in 0..nw {
        if (has[w]) { total = op(total, parts[w]); };
    };
    total
};

/** Parallel reduction across N CPU cores to a new accumulator type `U`.
`init` must be the identity of `combine`. */
def reduce_to<T, U>(pa: ParArr<T>, init: U, op: (U, T) -> U, combine: (U, U) -> U) -> U {
    let src = pa.data;
    let n = len(src);
    if (n == 0) { return init; };
    let nw = pa.p.n;
    if (nw <= 1 || n < 256 || !par_scalar_seed(init)) {
        let acc = init;
        for i in 0..n { acc = op(acc, src[i]); };
        return acc;
    };
    let parts: [U] = [];
    let has: [bool] = [];
    for k in 0..nw { parts += init; has += false; };
    let seg = (n + nw - 1) / nw;
    pa.p.run_chunks(0, nw, 1, (lo_w: long, hi_w: long) => {
        for w in lo_w..hi_w {
            let a = w * seg;
            let b = a + seg;
            if (b > n) { b = n; };
            if (a < b) {
                let acc = init;
                for i in a..b { acc = op(acc, src[i]); };
                parts[w] = acc;
                has[w] = true;
            };
        };
    });
    let total = init;
    let first = true;
    for w in 0..nw {
        if (has[w]) {
            if (first) { total = parts[w]; first = false; }
            else { total = combine(total, parts[w]); };
        };
    };
    total
};

// Keep one summary per contiguous block. Chunk hints can increase the
// number of blocks, but never create empty blocks or overflow n + size.
def par_block_size<T>(pa: ParArr<T>) -> long {
    let n = len(pa.data);
    let workers = pa.p.n;
    let chunk = pa.chunk;
    if workers <= 1 || n < 256 { n }
    else if chunk > 0 { min(n, chunk) }
    else { 1 + (n - 1) / workers }
}

/** Reduce with a fresh independent accumulator per block. The factory
must produce a neutral element and combine must preserve block order. */
def reduce_with<T, U>(pa: ParArr<T>, init: () -> U, op: (U, T) -> U, combine: (U, U) -> U) -> U {
    let src = pa.data;
    let n = len(src);
    if !n { return init(); }
    let size = par_block_size<T>(pa);
    let count = 1 + (n - 1) / size;
    let parts: [U] = [];
    for i in 0..count { parts += init(); }
    pa.p.for_range(0, count, b => {
        let start = b * size;
        let acc = parts[b];
        for i in start..(start + min(size, n - start)) { acc = op(acc, src[i]); }
        parts[b] = acc;
    });
    let total = parts[0];
    for i in 1..count { total = combine(total, parts[i]); }
    total
}

// A pure associative operation permits regrouping, not reordering. Use
// the first item as each block's local prefix and apply init exactly once.
def par_prefix<T>(pa: ParArr<T>, init: T, op: (T, T) -> T, exclusive: bool) -> ParArr<T> {
    let src = pa.data;
    let n = len(src);
    if !n { return pa; }
    let out = src[:];
    let size = par_block_size<T>(pa);
    let count = 1 + (n - 1) / size;
    if count == 1 {
        let acc = init;
        for i in 0..n {
            if exclusive { out[i] = acc; }
            if !exclusive || i + 1 < n { acc = op(acc, src[i]); }
            if !exclusive { out[i] = acc; }
        }
    } else {
        pa.p.for_range(0, count, b => {
            let start = b * size;
            for i in (start + 1)..(start + min(size, n - start)) {
                out[i] = op(out[i - 1], src[i]);
            }
        });
        let offsets: [T] = [init];
        for b in 1..count { offsets += op(offsets[b - 1], out[b * size - 1]); }
        pa.p.for_range(0, count, b => {
            let start = b * size;
            let stop = start + min(size, n - start);
            let base = offsets[b];
            if exclusive {
                // Work backwards so the previous local prefix is still intact.
                let i = stop - 1;
                while i > start { out[i] = op(base, out[i - 1]); i--; }
                out[start] = base;
            } else {
                for i in start..stop { out[i] = op(base, out[i]); }
            }
        });
    }
    { data: out, p: pa.p, chunk: pa.chunk }
}

/** Inclusive ordered prefixes. The operation must be pure and associative. */
def (pa: ParArr<T>) scan(init: T, op: (T, T) -> T) -> ParArr<T> {
    par_prefix<T>(pa, init, op, false)
}

/** Exclusive ordered prefixes: the first output is init. */
def (pa: ParArr<T>) scan_exclusive(init: T, op: (T, T) -> T) -> ParArr<T> {
    par_prefix<T>(pa, init, op, true)
}

def par_msort<T>(a: [T], tmp: [T], lo: long, hi: long, cmp: (T, T) -> long) -> void {
    let n = hi - lo;
    if (n <= 1) { return; };
    if (n <= 24) {
        for i in (lo + 1)..hi {
            let key = a[i];
            let j = i - 1;
            while (j >= lo && cmp(a[j], key) > 0) {
                a[j + 1] = a[j];
                j--;
            };
            a[j + 1] = key;
        };
        return;
    };
    let mid = lo + n / 2;
    self(a, tmp, lo, mid, cmp);
    self(a, tmp, mid, hi, cmp);
    let i = lo;
    let j = mid;
    let k = lo;
    while (i < mid && j < hi) {
        if (cmp(a[i], a[j]) <= 0) { tmp[k] = a[i]; i++; }
        else { tmp[k] = a[j]; j++; };
        k++;
    };
    while (i < mid) { tmp[k] = a[i]; i++; k++; };
    while (j < hi) { tmp[k] = a[j]; j++; k++; };
    for m in lo..hi { a[m] = tmp[m]; };
}

/** Parallel merge sort with custom comparator `cmp(a, b) -> (<0, 0, >0)`. */
def (pa: ParArr<T>) sort_by(cmp: (T, T) -> long) -> ParArr<T> {
    let n = len(pa.data);
    if (n <= 1) { return pa; };
    let out: [T] = pa.data[:];
    let tmp: [T] = out[:];
    let nw = pa.p.n;
    if (nw <= 1 || n < 512) {
        par_msort(out, tmp, 0, n, cmp);
        return { data: out, p: pa.p, chunk: pa.chunk };
    };
    let seg = (n + nw - 1) / nw;
    pa.p.run_chunks(0, nw, 1, (lo_w: long, hi_w: long) => {
        for w in lo_w..hi_w {
            let a = w * seg;
            let b = a + seg;
            if (b > n) { b = n; };
            if (b - a > 1) {
                par_msort(out, tmp, a, b, cmp);
            };
        };
    });
    let width = seg;
    while (width < n) {
        let pos = 0;
        while (pos < n) {
            let mid = pos + width;
            let hi = pos + width * 2;
            if (mid > n) { mid = n; };
            if (hi > n) { hi = n; };
            if (mid < hi) {
                let i = pos;
                let j = mid;
                let k = pos;
                while (i < mid && j < hi) {
                    if (cmp(out[i], out[j]) <= 0) { tmp[k] = out[i]; i++; }
                    else { tmp[k] = out[j]; j++; };
                    k++;
                };
                while (i < mid) { tmp[k] = out[i]; i++; k++; };
                while (j < hi) { tmp[k] = out[j]; j++; k++; };
                for m in pos..hi { out[m] = tmp[m]; };
            };
            pos = pos + width * 2;
        };
        width = width * 2;
    };
    { data: out, p: pa.p, chunk: pa.chunk }
}

/** Parallel ascending sort for ordered types. */
def (pa: ParArr<T: Ordered>) sort() -> ParArr<T> {
    pa.sort_by((a: T, b: T) => if (a < b) { -1 } else if (a > b) { 1 } else { 0 })
};
