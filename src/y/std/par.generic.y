// Generic zero-copy N-D views and parallel array pipelines for std.par.

// ── Zero-copy N-D views ────────────────────────────────────────────────────

type View2<T> = { data: [T], h: long, w: long };
type View3<T> = { data: [T], d: long, h: long, w: long };
type View4<T> = { data: [T], n: long, c: long, h: long, w: long };

def view2<T>(data: [T], h: long, w: long) -> View2<T> { { data: data, h: h, w: w } }
def view3<T>(data: [T], d: long, h: long, w: long) -> View3<T> { { data: data, d: d, h: h, w: w } }
def view4<T>(data: [T], n: long, c: long, h: long, w: long) -> View4<T> { { data: data, n: n, c: c, h: h, w: w } }

def (v: View2<T>) get(y: long, x: long) -> T { v.data[y * v.w + x] };
def (v: View2<T>) set(y: long, x: long, val: T) -> void { v.data[y * v.w + x] = val; };
def (v: View2<T>) clamped(y: long, x: long) -> T {
    let cy = if (y < 0) { 0 } else if (y >= v.h) { v.h - 1 } else { y };
    let cx = if (x < 0) { 0 } else if (x >= v.w) { v.w - 1 } else { x };
    v.data[cy * v.w + cx]
};
def (v: View2<T>) at(y: long, x: long, pad: T) -> T {
    if (y < 0 || y >= v.h || x < 0 || x >= v.w) { pad } else { v.data[y * v.w + x] }
};

def (v: View3<T>) get(z: long, y: long, x: long) -> T { v.data[(z * v.h + y) * v.w + x] };
def (v: View3<T>) set(z: long, y: long, x: long, val: T) -> void { v.data[(z * v.h + y) * v.w + x] = val; };

def (v: View4<T>) get(i: long, k: long, y: long, x: long) -> T { v.data[((i * v.c + k) * v.h + y) * v.w + x] };
def (v: View4<T>) set(i: long, k: long, y: long, x: long, val: T) -> void { v.data[((i * v.c + k) * v.h + y) * v.w + x] = val; };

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
