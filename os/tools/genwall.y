// genwall -- generate os/assets/wallpaper.yvg: the desktop's character as a vector image.
//
// One-off tool (run it by hand, commit its output; the build never runs it). Needs only ycc:
//
//     ./ycc run --gc=auto os/tools/genwall.y -- [os/assets/wallpaper.png] > os/assets/wallpaper.yvg
//     ./ycc run --gc=auto os/tools/genwall.y -- --svg out.svg < os/assets/wallpaper.yvg   # look at the result
//
// The source (not kept in the repository) is a 1254 x 1254 picture of the character on white. The tool:
//
//   1. cuts the white away (the near-white neutral component that touches the border, and the enclosed
//      neutral holes: the loops in the hair and the tail; the warmer whites of the frills stay);
//   2. flattens the grain with a Kuwahara filter (edges stay sharp), clusters the pixels into K colours
//      (k-means in Lab) and rounds the region borders with a Gaussian mode filter;
//   3. paints the colours largest first. A layer is its own region plus a COLLAR px reach into the
//      regions painted after it (neighbours overlap, no seam) with the holes that hold only later
//      colours filled in, so every border is drawn once and little is painted twice;
//   4. blurs each layer's mask, takes its 0.5 contour at sub-pixel precision (marching squares),
//      resamples it, splits it at corners and fits cubic Beziers (Schneider, EPS source pixels);
//   5. stores the curves as they are: a node is a position, a direction and two handle lengths.
//
// File format (YVG2), little-endian, varints are LEB128:
//
//     "YVG2"  u16 grid  u16 layers
//     per layer:   u8 r, g, b   varint outlines
//     per outline: varint nodes, then per node
//                  varint (zigzag dx << 1 | corner)  varint zigzag dy   (grid units, from the previous node)
//                  u8 angle (1/256 turn: the direction the curve leaves the node)
//                  [u8 angle of the arriving direction, only for a corner]
//                  varint out-handle length, varint in-handle length
//
// Node i to i+1 is the cubic P_i, P_i + out_i d_out_i, P_i+1 - in_i+1 d_in_i+1, P_i+1; an outline wraps
// round. Layers are painted in file order, non-zero winding (a hole winds the other way). The grid is
// GRID units across the picture. os/uland/vec.y reads it.

import math;
import std.fs;
import std.img;
import std.io;
import std.random;
import std.sort;

const GRID = 2048;
const K = 18;          // colours
const MODE = 2.0;      // sigma of the mode filter on the label map (source pixels)
const COLLAR = 2;      // px a layer reaches under the layers painted after it
const SMOOTH = 1.3;    // sigma of the blur on a layer's mask before its contour is taken
const EPS = 1.0;       // Bezier fitting tolerance, source pixels
const MINAREA = 16;    // outlines enclosing fewer source pixels than this are dropped

type Planes = { r: [float], g: [float], b: [float] };
type Layer = { r: long, g: long, b: long, loops: [[[float]]] };
type Decoded = { grid: long, layers: [Layer] };
type ByteReader = { data: [byte], pos: long };

// ---------------------------------------------------------------- array helpers

def zeros_l(n: long) -> [long] {
    let out: [long] = [];
    if (n <= 0) { return out; };
    let chunk: [long] = [0; 4096];
    while (out.length + 4096 <= n) { out += chunk; };
    let rem = n - out.length;
    if (rem > 0) { out += chunk[:rem]; };
    out
};

def filled_l(n: long, v: long) -> [long] {
    let out: [long] = [];
    if (n <= 0) { return out; };
    let chunk: [long] = [0; 4096];
    let i = 0;
    while (i < 4096) { chunk[i] = v; i = i + 1; };
    while (out.length + 4096 <= n) { out += chunk; };
    let rem = n - out.length;
    if (rem > 0) { out += chunk[:rem]; };
    out
};

def zeros_f(n: long) -> [float] {
    let out: [float] = [];
    if (n <= 0) { return out; };
    let chunk: [float] = [0.0; 4096];
    while (out.length + 4096 <= n) { out += chunk; };
    let rem = n - out.length;
    if (rem > 0) { out += chunk[:rem]; };
    out
};

def filled_f(n: long, v: float) -> [float] {
    let out: [float] = [];
    if (n <= 0) { return out; };
    let chunk: [float] = [0.0; 4096];
    let i = 0;
    while (i < 4096) { chunk[i] = v; i = i + 1; };
    while (out.length + 4096 <= n) { out += chunk; };
    let rem = n - out.length;
    if (rem > 0) { out += chunk[:rem]; };
    out
};

def pmod(a: long, n: long) -> long {
    let r = a % n;
    if (r < 0) { r + n } else { r }
};

/** Nearest integer, ties to even (Python round). */
def round_even(x: float) -> long {
    let fl = math.floor(x);
    let frac = x - fl;
    let n = fl as long;
    if (frac > 0.5) { n + 1 }
    else if (frac < 0.5) { n }
    else if (n & 1) != 0 { n + 1 }
    else { n }
};

// ---------------------------------------------------------------- connected components

type Labels = { lab: [long], n: long };

def label4(mask: [byte], w: long, h: long) -> Labels {
    let npx = w * h;
    let lab = zeros_l(npx);
    let st: [long] = [];
    let n = 0;
    let s = 0;
    while (s < npx) {
        if (mask[s] != 0 && lab[s] == 0) {
            n = n + 1;
            lab[s] = n;
            st += s;
            while (st.length > 0) {
                let p = st.pop()!;
                let x = p % w;
                let y = p / w;
                if (x > 0) {
                    let q = p - 1;
                    if (mask[q] != 0 && lab[q] == 0) { lab[q] = n; st += q; };
                };
                if (x + 1 < w) {
                    let q = p + 1;
                    if (mask[q] != 0 && lab[q] == 0) { lab[q] = n; st += q; };
                };
                if (y > 0) {
                    let q = p - w;
                    if (mask[q] != 0 && lab[q] == 0) { lab[q] = n; st += q; };
                };
                if (y + 1 < h) {
                    let q = p + w;
                    if (mask[q] != 0 && lab[q] == 0) { lab[q] = n; st += q; };
                };
            };
        };
        s = s + 1;
    };
    { lab: lab, n: n }
};

// ---------------------------------------------------------------- the picture

/** Mask of the white: neutral near-white components that touch the border or are not warm. */
def background(r: [float], g: [float], b: [float], w: long, h: long) -> [byte] {
    let npx = w * h;
    let mask: [byte] = io.buffer(npx);
    let i = 0;
    while (i < npx) {
        let rv = r[i];
        let gv = g[i];
        let bv = b[i];
        let hi = rv;
        if (gv > hi) { hi = gv; };
        if (bv > hi) { hi = bv; };
        let lo = rv;
        if (gv < lo) { lo = gv; };
        if (bv < lo) { lo = bv; };
        if (lo >= 238.0 && hi - lo <= 3.0) { mask[i] = 1; };
        i = i + 1;
    };
    let res = label4(mask, w, h);
    let lab = res.lab;
    let n = res.n;
    let areas = zeros_l(n + 1);
    let diff = zeros_f(n + 1);
    let border: [byte] = io.buffer(n + 1);
    i = 0;
    while (i < npx) {
        let k = lab[i];
        if (k > 0) {
            areas[k] = areas[k] + 1;
            diff[k] = diff[k] + (r[i] - b[i]);
        };
        i = i + 1;
    };
    let x = 0;
    while (x < w) {
        let k = lab[x];
        if (k > 0) { border[k] = 1; };
        k = lab[(h - 1) * w + x];
        if (k > 0) { border[k] = 1; };
        x = x + 1;
    };
    let y = 0;
    while (y < h) {
        let k = lab[y * w];
        if (k > 0) { border[k] = 1; };
        k = lab[y * w + w - 1];
        if (k > 0) { border[k] = 1; };
        y = y + 1;
    };
    let drop: [byte] = io.buffer(n + 1);
    let k = 1;
    while (k <= n) {
        if (!(areas[k] < 100 && border[k] == 0)) {
            if (border[k] != 0 || diff[k] / (areas[k] as float) < 0.4) { drop[k] = 1; };
        };
        k = k + 1;
    };
    let bg: [byte] = io.buffer(npx);
    i = 0;
    while (i < npx) {
        let c = lab[i];
        if (c > 0 && drop[c] != 0) { bg[i] = 1; };
        i = i + 1;
    };
    bg
};

/** Mean over a (2r+1)^2 window, edge-padded; a is HxW. */
def boxmean_into(a: [float], w: long, h: long, r: long, out: [float], tmp: [float]) -> void {
    let klen = 2 * r + 1;
    let denom = (klen * klen) as float;
    let y = 0;
    while (y < h) {
        let base = y * w;
        let x = 0;
        while (x < w) {
            let s = 0.0;
            let d = -r;
            while (d <= r) {
                let xx = x + d;
                if (xx < 0) { xx = 0; } else if (xx >= w) { xx = w - 1; };
                s = s + a[base + xx];
                d = d + 1;
            };
            tmp[base + x] = s;
            x = x + 1;
        };
        y = y + 1;
    };
    let x = 0;
    while (x < w) {
        let y2 = 0;
        while (y2 < h) {
            let s = 0.0;
            let d = -r;
            while (d <= r) {
                let yy = y2 + d;
                if (yy < 0) { yy = 0; } else if (yy >= h) { yy = h - 1; };
                s = s + tmp[yy * w + x];
                d = d + 1;
            };
            out[y2 * w + x] = s / denom;
            y2 = y2 + 1;
        };
        x = x + 1;
    };
};

/** Each pixel takes the mean of the least-varying of the four (r/2+1)^2 windows that touch it. */
def kuwahara(r: [float], g: [float], b: [float], w: long, h: long) -> Planes {
    let npx = w * h;
    let mr = zeros_f(npx);
    let mg = zeros_f(npx);
    let mb = zeros_f(npx);
    let sq = zeros_f(npx);
    let bm = zeros_f(npx);
    let var = zeros_f(npx);
    let tmp = zeros_f(npx);
    let i = 0;
    while (i < npx) {
        sq[i] = r[i] * r[i];
        i = i + 1;
    };
    boxmean_into(sq, w, h, 1, bm, tmp);
    boxmean_into(r, w, h, 1, mr, tmp);
    i = 0;
    while (i < npx) {
        var[i] = bm[i] - mr[i] * mr[i];
        i = i + 1;
    };
    i = 0;
    while (i < npx) {
        sq[i] = g[i] * g[i];
        i = i + 1;
    };
    boxmean_into(sq, w, h, 1, bm, tmp);
    boxmean_into(g, w, h, 1, mg, tmp);
    i = 0;
    while (i < npx) {
        var[i] = var[i] + (bm[i] - mg[i] * mg[i]);
        i = i + 1;
    };
    i = 0;
    while (i < npx) {
        sq[i] = b[i] * b[i];
        i = i + 1;
    };
    boxmean_into(sq, w, h, 1, bm, tmp);
    boxmean_into(b, w, h, 1, mb, tmp);
    i = 0;
    while (i < npx) {
        var[i] = var[i] + (bm[i] - mb[i] * mb[i]);
        i = i + 1;
    };
    let rk = zeros_f(npx);
    let gk = zeros_f(npx);
    let bk = zeros_f(npx);
    let y = 0;
    while (y < h) {
        let ym = if y == 0 { h - 1 } else { y - 1 };
        let yp = if y + 1 == h { 0 } else { y + 1 };
        let x = 0;
        while (x < w) {
            let xm = if x == 0 { w - 1 } else { x - 1 };
            let xp = if x + 1 == w { 0 } else { x + 1 };
            let q0 = ym * w + xm;
            let q1 = ym * w + xp;
            let q2 = yp * w + xm;
            let q3 = yp * w + xp;
            let best = 0;
            let bv = var[q0];
            if (var[q1] < bv) { bv = var[q1]; best = 1; };
            if (var[q2] < bv) { bv = var[q2]; best = 2; };
            if (var[q3] < bv) { bv = var[q3]; best = 3; };
            let q = q0;
            if (best == 1) { q = q1; }
            else if (best == 2) { q = q2; }
            else if (best == 3) { q = q3; };
            let idx = y * w + x;
            rk[idx] = mr[q];
            gk[idx] = mg[q];
            bk[idx] = mb[q];
            x = x + 1;
        };
        y = y + 1;
    };
    { r: rk, g: gk, b: bk }
};

def lab_linear(v: float) -> float {
    let c = v / 255.0;
    if (c > 0.04045) { math.pow((c + 0.055) / 1.055, 2.4) } else { c / 12.92 }
};

/** Convert the RGB planes to Lab in place. */
def lab_of(r: [float], g: [float], b: [float], npx: long) -> void {
    let i = 0;
    while (i < npx) {
        let lr = lab_linear(r[i]);
        let lg = lab_linear(g[i]);
        let lb = lab_linear(b[i]);
        let x0 = (0.4124 * lr + 0.3576 * lg + 0.1805 * lb) / 0.95047;
        let x1 = 0.2126 * lr + 0.7152 * lg + 0.0722 * lb;
        let x2 = (0.0193 * lr + 0.1192 * lg + 0.9505 * lb) / 1.08883;
        let f0 = if x0 > 0.008856 { math.cbrt(x0) } else { 7.787 * x0 + 16.0 / 116.0 };
        let f1 = if x1 > 0.008856 { math.cbrt(x1) } else { 7.787 * x1 + 16.0 / 116.0 };
        let f2 = if x2 > 0.008856 { math.cbrt(x2) } else { 7.787 * x2 + 16.0 / 116.0 };
        r[i] = 116.0 * f1 - 16.0;
        g[i] = 500.0 * (f0 - f1);
        b[i] = 200.0 * (f1 - f2);
        i = i + 1;
    };
};

/** Separable edge-padded Gaussian blur into `out` (`tmp` is scratch of the same size). */
def blur_into(a: [float], w: long, h: long, sigma: float, out: [float], tmp: [float]) -> void {
    let r = (sigma * 3.0) as long + 1;
    let klen = 2 * r + 1;
    let k: [float] = [];
    let ks = 0.0;
    let idx = 0;
    while (idx < klen) {
        let x = (idx - r) as float;
        let v = math.exp(-(x * x) / (2.0 * sigma * sigma));
        k += v;
        ks = ks + v;
        idx = idx + 1;
    };
    idx = 0;
    while (idx < klen) {
        k[idx] = k[idx] / ks;
        idx = idx + 1;
    };
    let y = 0;
    while (y < h) {
        let x = 0;
        while (x < w) {
            let acc = 0.0;
            let i = 0;
            while (i < klen) {
                let yy = y + i - r;
                if (yy < 0) { yy = 0; } else if (yy >= h) { yy = h - 1; };
                acc = acc + k[i] * a[yy * w + x];
                i = i + 1;
            };
            tmp[y * w + x] = acc;
            x = x + 1;
        };
        y = y + 1;
    };
    y = 0;
    while (y < h) {
        let x = 0;
        while (x < w) {
            let acc = 0.0;
            let i = 0;
            while (i < klen) {
                let xx = x + i - r;
                if (xx < 0) { xx = 0; } else if (xx >= w) { xx = w - 1; };
                acc = acc + k[i] * tmp[y * w + xx];
                i = i + 1;
            };
            out[y * w + x] = acc;
            x = x + 1;
        };
        y = y + 1;
    };
};

/** Label map 0..K-1, K for the background, or an explicit failure. */
def quantize(r: [float], g: [float], b: [float], w: long, h: long) -> Result<[long], str> {
    let npx = w * h;
    let bg = background(r, g, b, w, h);
    let planes = kuwahara(r, g, b, w, h);
    let kr = planes.r;
    let kg = planes.g;
    let kb = planes.b;
    lab_of(kr, kg, kb, npx);
    let m = 0;
    let i = 0;
    while (i < npx) {
        if (bg[i] == 0) { m = m + 1; };
        i = i + 1;
    };
    if (m == 0) { fail "no foreground pixels"; };
    let fg = zeros_l(m);
    let fi = 0;
    i = 0;
    while (i < npx) {
        if (bg[i] == 0) { fg[fi] = i; fi = fi + 1; };
        i = i + 1;
    };
    let rng = random.seeded(1);
    let s_count = if (m < 120000) { m } else { 120000 };
    let sl = zeros_f(s_count);
    let sa = zeros_f(s_count);
    let sb = zeros_f(s_count);
    let swaps: { long => long } = {};
    let t = 0;
    while (t < s_count) {
        let rr = t + rng.below(m - t);
        let vj = if rr in swaps { swaps[rr]! } else { rr };
        let vi = if t in swaps { swaps[t]! } else { t };
        swaps[rr] = vi;
        let pix = fg[vj];
        sl[t] = kr[pix];
        sa[t] = kg[pix];
        sb[t] = kb[pix];
        t = t + 1;
    };
    let cl = zeros_f(K);
    let ca = zeros_f(K);
    let cb = zeros_f(K);
    let first = rng.below(s_count);
    cl[0] = sl[first];
    ca[0] = sa[first];
    cb[0] = sb[first];
    let dmin = zeros_f(s_count);
    i = 0;
    while (i < s_count) {
        let dr = sl[i] - cl[0];
        let da = sa[i] - ca[0];
        let db = sb[i] - cb[0];
        dmin[i] = dr * dr + da * da + db * db;
        i = i + 1;
    };
    let ck = 1;
    while (ck < K) {
        let total = 0.0;
        i = 0;
        while (i < s_count) { total = total + dmin[i]; i = i + 1; };
        let pick = 0;
        if (total > 0.0) {
            let u = ((rng.next() >>> 11) as float) / 9007199254740992.0;
            let target = u * total;
            let acc = 0.0;
            let found = false;
            i = 0;
            while (i < s_count) {
                if (dmin[i] > 0.0) {
                    acc = acc + dmin[i];
                    if (target < acc) { pick = i; found = true; break; };
                };
                i = i + 1;
            };
            if (!found) {
                i = s_count - 1;
                while (i >= 0) {
                    if (dmin[i] > 0.0) { pick = i; break; };
                    i = i - 1;
                };
            };
        } else {
            pick = rng.below(s_count);
        };
        cl[ck] = sl[pick];
        ca[ck] = sa[pick];
        cb[ck] = sb[pick];
        i = 0;
        while (i < s_count) {
            let dr = sl[i] - cl[ck];
            let da = sa[i] - ca[ck];
            let db = sb[i] - cb[ck];
            let d = dr * dr + da * da + db * db;
            if (d < dmin[i]) { dmin[i] = d; };
            i = i + 1;
        };
        ck = ck + 1;
    };
    let sums_l = zeros_f(K);
    let sums_a = zeros_f(K);
    let sums_b = zeros_f(K);
    let counts = zeros_l(K);
    let it = 0;
    while (it < 30) {
        let j = 0;
        while (j < K) {
            sums_l[j] = 0.0;
            sums_a[j] = 0.0;
            sums_b[j] = 0.0;
            counts[j] = 0;
            j = j + 1;
        };
        i = 0;
        while (i < s_count) {
            let x = sl[i];
            let y = sa[i];
            let z = sb[i];
            let dr = x - cl[0];
            let da = y - ca[0];
            let db = z - cb[0];
            let bd = dr * dr + da * da + db * db;
            let best = 0;
            j = 1;
            while (j < K) {
                dr = x - cl[j];
                da = y - ca[j];
                db = z - cb[j];
                let d = dr * dr + da * da + db * db;
                if (d < bd) { bd = d; best = j; };
                j = j + 1;
            };
            sums_l[best] = sums_l[best] + x;
            sums_a[best] = sums_a[best] + y;
            sums_b[best] = sums_b[best] + z;
            counts[best] = counts[best] + 1;
            i = i + 1;
        };
        j = 0;
        while (j < K) {
            if (counts[j] > 0) {
                let c = counts[j] as float;
                cl[j] = sums_l[j] / c;
                ca[j] = sums_a[j] / c;
                cb[j] = sums_b[j] / c;
            };
            j = j + 1;
        };
        it = it + 1;
    };
    let lbl = filled_l(npx, K);
    t = 0;
    while (t < m) {
        let pix = fg[t];
        let x = kr[pix];
        let y = kg[pix];
        let z = kb[pix];
        let dr = x - cl[0];
        let da = y - ca[0];
        let db = z - cb[0];
        let bd = dr * dr + da * da + db * db;
        let best = 0;
        let j = 1;
        while (j < K) {
            dr = x - cl[j];
            da = y - ca[j];
            db = z - cb[j];
            let d = dr * dr + da * da + db * db;
            if (d < bd) { bd = d; best = j; };
            j = j + 1;
        };
        lbl[pix] = best;
        t = t + 1;
    };
    let best_lbl = zeros_l(npx);
    let bv = zeros_f(npx);
    let gbuf = zeros_f(npx);
    let tmp = zeros_f(npx);
    let mask = zeros_f(npx);
    let j = 0;
    while (j <= K) {
        i = 0;
        while (i < npx) {
            mask[i] = if lbl[i] == j { 1.0 } else { 0.0 };
            i = i + 1;
        };
        if (j == 0) {
            blur_into(mask, w, h, MODE, bv, tmp);
        } else {
            blur_into(mask, w, h, MODE, gbuf, tmp);
            i = 0;
            while (i < npx) {
                if (gbuf[i] > bv[i]) {
                    best_lbl[i] = j;
                    bv[i] = gbuf[i];
                };
                i = i + 1;
            };
        };
        j = j + 1;
    };
    { value: best_lbl }
};

// ---------------------------------------------------------------- contours

/** Add one directed marching-squares segment. */
def add_seg(nxt: { long => long }, starts: [long], a: long, b: long) -> void {
    nxt[a] = b;
    starts += a;
};

/** Closed sub-pixel contours of f > 0.5 as flat [x0, y0, x1, y1, ...] polylines. */
def contours(f: [float], w: long, h: long, pad: [float]) -> [[float]] {
    let wp = w + 2;
    let hp = h + 2;
    let y = 0;
    while (y < h) {
        let x = 0;
        while (x < w) {
            pad[(y + 1) * wp + (x + 1)] = f[y * w + x];
            x = x + 1;
        };
        y = y + 1;
    };
    let x = 0;
    while (x < wp) {
        pad[x] = 0.0;
        pad[(hp - 1) * wp + x] = 0.0;
        x = x + 1;
    };
    y = 0;
    while (y < hp) {
        pad[y * wp] = 0.0;
        pad[y * wp + wp - 1] = 0.0;
        y = y + 1;
    };
    let level = 0.5;
    let nxt: { long => long } = {};
    let starts: [long] = [];
    y = 0;
    while (y < hp - 1) {
        x = 0;
        while (x < wp - 1) {
            let base = y * wp + x;
            let tl = if pad[base] > level { 1 } else { 0 };
            let tr = if pad[base + 1] > level { 1 } else { 0 };
            let br = if pad[base + wp + 1] > level { 1 } else { 0 };
            let bl = if pad[base + wp] > level { 1 } else { 0 };
            let code = tl + tr * 2 + br * 4 + bl * 8;
            if (code != 0 && code != 15) {
                let eT = 2 * base;
                let eR = 2 * (base + 1) + 1;
                let eB = 2 * (base + wp);
                let eL = 2 * base + 1;
                if (code == 1) { add_seg(nxt, starts, eT, eL); }
                else if (code == 2) { add_seg(nxt, starts, eR, eT); }
                else if (code == 4) { add_seg(nxt, starts, eB, eR); }
                else if (code == 8) { add_seg(nxt, starts, eL, eB); }
                else if (code == 3) { add_seg(nxt, starts, eR, eL); }
                else if (code == 6) { add_seg(nxt, starts, eB, eT); }
                else if (code == 12) { add_seg(nxt, starts, eL, eR); }
                else if (code == 9) { add_seg(nxt, starts, eT, eB); }
                else if (code == 14) { add_seg(nxt, starts, eL, eT); }
                else if (code == 13) { add_seg(nxt, starts, eT, eR); }
                else if (code == 11) { add_seg(nxt, starts, eR, eB); }
                else if (code == 7) { add_seg(nxt, starts, eB, eL); }
                else if (code == 5) {
                    let cen = (pad[base] + pad[base + 1] + pad[base + wp + 1] + pad[base + wp]) / 4.0 > level;
                    if (cen) { add_seg(nxt, starts, eT, eR); add_seg(nxt, starts, eB, eL); }
                    else { add_seg(nxt, starts, eT, eL); add_seg(nxt, starts, eB, eR); };
                } else if (code == 10) {
                    let cen = (pad[base] + pad[base + 1] + pad[base + wp + 1] + pad[base + wp]) / 4.0 > level;
                    if (cen) { add_seg(nxt, starts, eL, eT); add_seg(nxt, starts, eR, eB); }
                    else { add_seg(nxt, starts, eR, eT); add_seg(nxt, starts, eL, eB); };
                };
            };
            x = x + 1;
        };
        y = y + 1;
    };
    if (starts.length == 0) { return []; };
    let sorted = sort.asc(starts);
    let seen: { long => byte } = {};
    let out: [[float]] = [];
    let si = 0;
    while (si < sorted.length) {
        let s = sorted[si];
        si = si + 1;
        if s in seen { continue; };
        let cyc: [long] = [];
        let e = s;
        while (e != -1 && !(e in seen)) {
            seen[e] = 1;
            cyc += e;
            let ne = nxt[e];
            if ne == none { e = -1; } else { e = ne!; };
        };
        if (e == s && cyc.length >= 3) {
            let pts: [float] = [];
            let ci = 0;
            while (ci < cyc.length) {
                let ed = cyc[ci];
                let horiz = (ed & 1) == 0;
                let k = ed >> 1;
                let yy = k / wp;
                let xx = k % wp;
                let p0 = pad[yy * wp + xx];
                if (horiz) {
                    let p1 = pad[yy * wp + xx + 1];
                    let t = (level - p0) / (p1 - p0);
                    pts += (xx as float) + t - 0.5;
                    pts += (yy as float) - 0.5;
                } else {
                    let p1 = pad[(yy + 1) * wp + xx];
                    let t = (level - p0) / (p1 - p0);
                    pts += (xx as float) - 0.5;
                    pts += (yy as float) + t - 0.5;
                };
                ci = ci + 1;
            };
            out.push(pts);
        };
    };
    out
};

/** Uniform arc-length resampling of a closed polyline (flat x, y coordinates). */
def resample(pts: [float], step: float) -> [float] {
    let m = pts.length / 2;
    if (m < 2) { return pts[:]; };
    let s = zeros_f(m + 1);
    let acc = 0.0;
    let i = 0;
    while (i < m) {
        let j = if i + 1 == m { 0 } else { i + 1 };
        acc = acc + math.hypot(pts[2 * j] - pts[2 * i], pts[2 * j + 1] - pts[2 * i + 1]);
        s[i + 1] = acc;
        i = i + 1;
    };
    let total = acc;
    let n = round_even(total / step);
    if (n < 4) { n = 4; };
    let out = zeros_f(2 * n);
    let dt = total / (n as float);
    let seg = 0;
    let k = 0;
    while (k < n) {
        let t = (k as float) * dt;
        while (seg + 1 < m && s[seg + 1] < t) { seg = seg + 1; };
        let den = s[seg + 1] - s[seg];
        let f = if den > 0.0 { (t - s[seg]) / den } else { 0.0 };
        let j = if seg + 1 == m { 0 } else { seg + 1 };
        let x0 = pts[2 * seg];
        let y0 = pts[2 * seg + 1];
        let x1 = pts[2 * j];
        let y1 = pts[2 * j + 1];
        out[2 * k] = x0 + f * (x1 - x0);
        out[2 * k + 1] = y0 + f * (y1 - y0);
        k = k + 1;
    };
    out
};

def polygon_area(pts: [float]) -> float {
    let m = pts.length / 2;
    let sum = 0.0;
    let i = 0;
    while (i < m) {
        let j = if i + 1 == m { 0 } else { i + 1 };
        sum = sum + pts[2 * i] * pts[2 * j + 1] - pts[2 * j] * pts[2 * i + 1];
        i = i + 1;
    };
    0.5 * sum
};

// ---------------------------------------------------------------- Bezier fitting (Schneider)

def find_corners(p: [float], k: long, thr: float) -> [long] {
    let n = p.length / 2;
    let out: [long] = [];
    if (n < 3 * k) { return out; };
    let mag = zeros_f(n);
    let i = 0;
    while (i < n) {
        let im = pmod(i - k, n);
        let ip = pmod(i + k, n);
        let ax = p[2 * i] - p[2 * im];
        let ay = p[2 * i + 1] - p[2 * im + 1];
        let bx = p[2 * ip] - p[2 * i];
        let by = p[2 * ip + 1] - p[2 * i + 1];
        let ang = math.atan2(ax * by - ay * bx, ax * bx + ay * by);
        if (ang < 0.0) { ang = 0.0 - ang; };
        mag[i] = ang;
        i = i + 1;
    };
    i = 0;
    while (i < n) {
        if (mag[i] > thr) {
            let ok = true;
            let j = -k;
            while (j <= k) {
                let q = pmod(i + j, n);
                if (mag[i] < mag[q]) { ok = false; };
                j = j + 1;
            };
            if (ok) {
                j = -k;
                while (j < 0) {
                    let q = pmod(i + j, n);
                    if (!(mag[i] > mag[q])) { ok = false; };
                    j = j + 1;
                };
            };
            if (ok) { out += i; };
        };
        i = i + 1;
    };
    out
};

def bez_point(bz: [float], u: float) -> (float, float) {
    let v = 1.0 - u;
    let v2 = v * v;
    let u2 = u * u;
    let x = v2 * v * bz[0] + 3.0 * v2 * u * bz[2] + 3.0 * v * u2 * bz[4] + u2 * u * bz[6];
    let y = v2 * v * bz[1] + 3.0 * v2 * u * bz[3] + 3.0 * v * u2 * bz[5] + u2 * u * bz[7];
    (x, y)
};

def bez1_point(bz: [float], u: float) -> (float, float) {
    let v = 1.0 - u;
    let x = 3.0 * v * v * (bz[2] - bz[0]) + 6.0 * v * u * (bz[4] - bz[2]) + 3.0 * u * u * (bz[6] - bz[4]);
    let y = 3.0 * v * v * (bz[3] - bz[1]) + 6.0 * v * u * (bz[5] - bz[3]) + 3.0 * u * u * (bz[7] - bz[5]);
    (x, y)
};

def bez2_point(bz: [float], u: float) -> (float, float) {
    let v = 1.0 - u;
    let x = 6.0 * v * (bz[4] - 2.0 * bz[2] + bz[0]) + 6.0 * u * (bz[6] - 2.0 * bz[4] + bz[2]);
    let y = 6.0 * v * (bz[5] - 2.0 * bz[3] + bz[1]) + 6.0 * u * (bz[7] - 2.0 * bz[5] + bz[3]);
    (x, y)
};

/** The cubic through the endpoints with the given end directions, handle lengths by least squares. */
def generate(pts: [float], m: long, u: [float], tl: [float], tr: [float]) -> [float] {
    let p0x = pts[0];
    let p0y = pts[1];
    let p3x = pts[2 * (m - 1)];
    let p3y = pts[2 * (m - 1) + 1];
    let tlx = tl[0];
    let tly = tl[1];
    let trx = tr[0];
    let try_ = tr[1];
    let c00 = 0.0;
    let c01 = 0.0;
    let c11 = 0.0;
    let x0 = 0.0;
    let x1 = 0.0;
    let i = 0;
    while (i < m) {
        let uu = u[i];
        let v = 1.0 - uu;
        let b0 = v * v * v;
        let b1 = 3.0 * v * v * uu;
        let b2 = 3.0 * v * uu * uu;
        let b3 = uu * uu * uu;
        let a1x = tlx * b1;
        let a1y = tly * b1;
        let a2x = trx * b2;
        let a2y = try_ * b2;
        c00 = c00 + a1x * a1x;
        c00 = c00 + a1y * a1y;
        c01 = c01 + a1x * a2x;
        c01 = c01 + a1y * a2y;
        c11 = c11 + a2x * a2x;
        c11 = c11 + a2y * a2y;
        let tmpx = pts[2 * i] - ((b0 + b1) * p0x + (b2 + b3) * p3x);
        let tmpy = pts[2 * i + 1] - ((b0 + b1) * p0y + (b2 + b3) * p3y);
        x0 = x0 + a1x * tmpx;
        x0 = x0 + a1y * tmpy;
        x1 = x1 + a2x * tmpx;
        x1 = x1 + a2y * tmpy;
        i = i + 1;
    };
    let det = c00 * c11 - c01 * c01;
    let seg = math.hypot(p3x - p0x, p3y - p0y);
    let al = 0.0;
    let be = 0.0;
    let ok = false;
    if (det > 1e-12 || det < -1e-12) {
        al = (x0 * c11 - x1 * c01) / det;
        be = (c00 * x1 - c01 * x0) / det;
        ok = true;
    };
    if (!ok || al < 1e-3 * seg || be < 1e-3 * seg || al > 2.5 * seg || be > 2.5 * seg) {
        al = seg / 3.0;
        be = seg / 3.0;
    };
    let out: [float] = [];
    out += p0x;
    out += p0y;
    out += p0x + tlx * al;
    out += p0y + tly * al;
    out += p3x + trx * be;
    out += p3y + try_ * be;
    out += p3x;
    out += p3y;
    out
};

def max_err(pts: [float], m: long, bz: [float], u: [float]) -> (float, long) {
    let best = -1.0;
    let bi = 0;
    let i = 0;
    while (i < m) {
        let (qx, qy) = bez_point(bz, u[i]);
        let d = math.hypot(qx - pts[2 * i], qy - pts[2 * i + 1]);
        if (d > best) { best = d; bi = i; };
        i = i + 1;
    };
    (best, bi)
};

def reparam(pts: [float], m: long, bz: [float], u: [float]) -> [float] {
    let nu = zeros_f(m);
    let i = 0;
    while (i < m) {
        let ui = u[i];
        let (qx, qy) = bez_point(bz, ui);
        let (q1x, q1y) = bez1_point(bz, ui);
        let (q2x, q2y) = bez2_point(bz, ui);
        let dx = qx - pts[2 * i];
        let dy = qy - pts[2 * i + 1];
        let num = dx * q1x + dy * q1y;
        let dot1 = q1x * q1x + q1y * q1y;
        let dot2 = dx * q2x + dy * q2y;
        let den = dot1 + dot2;
        let d2 = den;
        if (den > -1e-12 && den < 1e-12) { d2 = 1.0; };
        let val = ui - num / d2;
        if (val < 0.0) { val = 0.0; } else if (val > 1.0) { val = 1.0; };
        nu[i] = val;
        i = i + 1;
    };
    nu
};

def unit_dir(dx: float, dy: float) -> [float] {
    let n = math.hypot(dx, dy);
    if (n > 0.0) { [dx / n, dy / n] } else { [1.0, 0.0] }
};

def fit(pts: [float], tl: [float], tr: [float], eps: float, depth: long) -> [[float]] {
    let m = pts.length / 2;
    if (m == 2) {
        let d = math.hypot(pts[2] - pts[0], pts[3] - pts[1]) / 3.0;
        let bz: [float] = [pts[0], pts[1],
            pts[0] + tl[0] * d, pts[1] + tl[1] * d,
            pts[2] + tr[0] * d, pts[3] + tr[1] * d,
            pts[2], pts[3]];
        return [bz];
    };
    let u = zeros_f(m);
    let acc = 0.0;
    let i = 1;
    while (i < m) {
        acc = acc + math.hypot(pts[2 * i] - pts[2 * (i - 1)], pts[2 * i + 1] - pts[2 * (i - 1) + 1]);
        u[i] = acc;
        i = i + 1;
    };
    if (acc > 0.0) {
        i = 0;
        while (i < m) { u[i] = u[i] / acc; i = i + 1; };
    } else {
        i = 0;
        while (i < m) { u[i] = (i as float) / ((m - 1) as float); i = i + 1; };
    };
    let bz = generate(pts, m, u, tl, tr);
    let (e0, ei0) = max_err(pts, m, bz, u);
    let e = e0;
    let ei = ei0;
    if (e < eps) { return [bz]; };
    if (e < eps * 6.0) {
        let it = 0;
        while (it < 8) {
            u = reparam(pts, m, bz, u);
            bz = generate(pts, m, u, tl, tr);
            let (e2, ei2) = max_err(pts, m, bz, u);
            e = e2;
            ei = ei2;
            if (e < eps) { return [bz]; };
            it = it + 1;
        };
    };
    if (depth > 40 || m < 4) { return [bz]; };
    let split = ei;
    if (split < 1) { split = 1; };
    if (split > m - 2) { split = m - 2; };
    let tc = unit_dir(pts[2 * (split - 1)] - pts[2 * (split + 1)], pts[2 * (split - 1) + 1] - pts[2 * (split + 1) + 1]);
    let left = fit(pts[:2 * (split + 1)], tl, tc, eps, depth + 1);
    let negtc: [float] = [0.0 - tc[0], 0.0 - tc[1]];
    let right = fit(pts[2 * split:], negtc, tr, eps, depth + 1);
    left += right;
    left
};

def tangent_at(p: [float], n: long, i: long, mode: long, kt: long) -> [float] {
    if (mode == 0) {
        let a = pmod(i + kt, n);
        let b = pmod(i - kt, n);
        unit_dir(p[2 * a] - p[2 * b], p[2 * a + 1] - p[2 * b + 1])
    } else if (mode == 1) {
        let a = pmod(i + kt, n);
        unit_dir(p[2 * a] - p[2 * i], p[2 * a + 1] - p[2 * i + 1])
    } else {
        let b = pmod(i - kt, n);
        unit_dir(p[2 * i] - p[2 * b], p[2 * i + 1] - p[2 * b + 1])
    }
};

/** A closed contour (1 px steps) as consecutive cubic Beziers (8 floats each). */
def fit_loop(p: [float]) -> [[float]] {
    let k = 4;
    let kt = 3;
    let n = p.length / 2;
    let cor = find_corners(p, k, 50.0 * math.pi / 180.0);
    let starts: [long] = [];
    if (cor.length > 0) { starts = sort.asc(cor); } else { starts += 0; };
    let out: [[float]] = [];
    let si = 0;
    while (si < starts.length) {
        let a = starts[si];
        let b = starts[(si + 1) % starts.length];
        let cnt = pmod(b - a, n);
        if (cnt == 0) { cnt = n; };
        let seg = zeros_f(2 * (cnt + 1));
        let j = 0;
        while (j <= cnt) {
            let q = pmod(a + j, n);
            seg[2 * j] = p[2 * q];
            seg[2 * j + 1] = p[2 * q + 1];
            j = j + 1;
        };
        let tl = if (cor.length > 0) { tangent_at(p, n, a, 1, kt) } else { tangent_at(p, n, a, 0, kt) };
        let tb = if (cor.length > 0) { tangent_at(p, n, b, 2, kt) } else { tangent_at(p, n, b, 0, kt) };
        let tr: [float] = [0.0 - tb[0], 0.0 - tb[1]];
        let curves = fit(seg, tl, tr, EPS, 0);
        out += curves;
        si = si + 1;
    };
    out
};

// ---------------------------------------------------------------- file format

def zz(v: long) -> long {
    if (v < 0) { 0 - v * 2 - 1 } else { v * 2 }
};

def push_varint(out: [byte], z: long) -> void {
    let x = z;
    while true {
        let c = x & 127;
        x = x >> 7;
        if (x != 0) { out += (c | 128) as byte; }
        else { out += c as byte; break; };
    };
};

def angle_of(dx: float, dy: float) -> long {
    round_even(math.atan2(dy, dx) / (2.0 * math.pi) * 256.0) & 255
};

def encode(width: long, layers: [Layer]) -> [byte] {
    let k = (GRID as float) / (width as float);
    let out: [byte] = [];
    out += b"YVG2";
    out += (GRID & 255) as byte;
    out += ((GRID >> 8) & 255) as byte;
    let nl = layers.length;
    out += (nl & 255) as byte;
    out += ((nl >> 8) & 255) as byte;
    let px = 0;
    let py = 0;
    let li = 0;
    while (li < nl) {
        let lay = layers[li];
        out += lay.r as byte;
        out += lay.g as byte;
        out += lay.b as byte;
        push_varint(out, lay.loops.length);
        let oi = 0;
        while (oi < lay.loops.length) {
            let loop = lay.loops[oi];
            push_varint(out, loop.length);
            let i = 0;
            while (i < loop.length) {
                let bz = loop[i];
                let pb = loop[if i == 0 { loop.length - 1 } else { i - 1 }];
                let x = round_even(bz[0] * k);
                let y = round_even(bz[1] * k);
                let dout_x = bz[2] - bz[0];
                let dout_y = bz[3] - bz[1];
                let din_x = pb[6] - pb[4];
                let din_y = pb[7] - pb[5];
                let no = math.hypot(dout_x, dout_y);
                let ni = math.hypot(din_x, din_y);
                let lo = round_even(no * k);
                let lin = round_even(ni * k);
                if (no < 1e-9) {
                    dout_x = bz[6] - bz[0];
                    dout_y = bz[7] - bz[1];
                };
                if (ni < 1e-9) {
                    din_x = pb[6] - pb[0];
                    din_y = pb[7] - pb[1];
                };
                let ao = angle_of(dout_x, dout_y);
                let ai = angle_of(din_x, din_y);
                let diff1 = (ao - ai) & 255;
                let diff2 = (ai - ao) & 255;
                let mn = if diff1 < diff2 { diff1 } else { diff2 };
                let corner = if mn > 3 { 1 } else { 0 };
                push_varint(out, (zz(x - px) << 1) | corner);
                push_varint(out, zz(y - py));
                px = x;
                py = y;
                out += ao as byte;
                if (corner != 0) { out += ai as byte; };
                push_varint(out, lo);
                push_varint(out, lin);
                i = i + 1;
            };
            oi = oi + 1;
        };
        li = li + 1;
    };
    out
};

def (r: ByteReader) u8() -> Result<long, str> {
    if (r.pos < 0 || r.pos >= len(r.data)) { fail "truncated YVG2 data"; };
    let v = r.data[r.pos] & 255;
    r.pos = r.pos + 1;
    { value: v }
};

def (r: ByteReader) varint() -> Result<long, str> {
    let z = 0;
    let s = 0;
    let more = true;
    while (more) {
        if (s > 63) { fail "invalid YVG2 varint"; };
        let c = try r.u8();
        z = z | ((c & 127) << s);
        s = s + 7;
        if (c & 128) == 0 { more = false; };
    };
    { value: z }
};

def unzig(z: long) -> long {
    if (z & 1) == 0 { z >> 1 } else { 0 - ((z + 1) >> 1) }
};

def decode(data: [byte]) -> Result<Decoded, str> {
    if (len(data) < 8 || data[0] != 89 || data[1] != 86 || data[2] != 71 || data[3] != 50) {
        fail "not a YVG2 file";
    };
    let grid = (data[4] & 255) | ((data[5] & 255) << 8);
    let nl = (data[6] & 255) | ((data[7] & 255) << 8);
    let rd: ByteReader = { data: data, pos: 8 };
    let px = 0;
    let py = 0;
    let layers: [Layer] = [];
    let li = 0;
    while (li < nl) {
        let cr = try rd.u8();
        let cg = try rd.u8();
        let cb = try rd.u8();
        let nloops = try rd.varint();
        let loops: [[[float]]] = [];
        let oi = 0;
        while (oi < nloops) {
            let nn = try rd.varint();
            let nx: [long] = [];
            let ny: [long] = [];
            let nao: [long] = [];
            let nai: [long] = [];
            let nlo: [long] = [];
            let nli: [long] = [];
            let j = 0;
            while (j < nn) {
                let v = try rd.varint();
                let corner = v & 1;
                px = px + unzig(v >> 1);
                let dy = try rd.varint();
                py = py + unzig(dy);
                let ao = try rd.u8();
                let ai = ao;
                if (corner != 0) { ai = try rd.u8(); };
                let lo = try rd.varint();
                let lin = try rd.varint();
                nx += px;
                ny += py;
                nao += ao;
                nai += ai;
                nlo += lo;
                nli += lin;
                j = j + 1;
            };
            let loop: [[float]] = [];
            let k = 0;
            while (k < nn) {
                let next = if k + 1 == nn { 0 } else { k + 1 };
                let p0x = nx[k] as float;
                let p0y = ny[k] as float;
                let p3x = nx[next] as float;
                let p3y = ny[next] as float;
                let t = (nao[k] as float) / 256.0 * 2.0 * math.pi;
                let u = (nai[next] as float) / 256.0 * 2.0 * math.pi;
                let lo = nlo[k] as float;
                let lin = nli[next] as float;
                let curve: [float] = [
                    p0x, p0y,
                    p0x + lo * math.cos(t), p0y + lo * math.sin(t),
                    p3x - lin * math.cos(u), p3y - lin * math.sin(u),
                    p3x, p3y
                ];
                loop.push(curve);
                k = k + 1;
            };
            loops.push(loop);
            oi = oi + 1;
        };
        layers.push({ r: cr, g: cg, b: cb, loops: loops });
        li = li + 1;
    };
    { value: { grid: grid, layers: layers } }
};

def svg_text(data: [byte]) -> Result<str, str> {
    let d: Decoded = try decode(data);
    let grid = d.grid;
    let out = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 " + (grid as str) + " " + (grid as str) + "\" width=\"1024\" height=\"1024\">";
    out += "\n<rect width=\"100%\" height=\"100%\" fill=\"#16161c\"/>";
    let li = 0;
    while (li < d.layers.length) {
        let lay = d.layers[li];
        let path = "";
        let oi = 0;
        while (oi < lay.loops.length) {
            let loop = lay.loops[oi];
            if (loop.length > 0) {
                let first = loop[0];
                path += f"M{first[0]:.2f} {first[1]:.2f}";
                let ci = 0;
                while (ci < loop.length) {
                    let bz = loop[ci];
                    path += f"C{bz[2]:.2f} {bz[3]:.2f} {bz[4]:.2f} {bz[5]:.2f} {bz[6]:.2f} {bz[7]:.2f}";
                    ci = ci + 1;
                };
                path += "Z";
            };
            oi = oi + 1;
        };
        out += "\n<path fill=\"#";
        out += f"{lay.r:02x}{lay.g:02x}{lay.b:02x}";
        out += "\" d=\"";
        out += path;
        out += "\"/>";
        li = li + 1;
    };
    out += "\n</svg>";
    { value: out }
};

// ---------------------------------------------------------------- layer masks and main

/** Fill m with layer r's region plus its collar under later layers, and later-only holes. */
def make_layer_mask(r: long, rk: [long], w: long, h: long,
    amask: [byte], rowmax: [byte], grown: [byte], m: [byte], comp: [byte]) -> void {
    let npx = w * h;
    let i = 0;
    while (i < npx) {
        amask[i] = if rk[i] == r { 1 } else { 0 };
        i = i + 1;
    };
    let y = 0;
    while (y < h) {
        let base = y * w;
        let x = 0;
        while (x < w) {
            let v = 0;
            let dx = -COLLAR;
            while (dx <= COLLAR) {
                let xx = x + dx;
                if (xx < 0) { xx = 0; } else if (xx >= w) { xx = w - 1; };
                if (amask[base + xx] != 0) { v = 1; break; };
                dx = dx + 1;
            };
            rowmax[base + x] = v as byte;
            x = x + 1;
        };
        y = y + 1;
    };
    y = 0;
    while (y < h) {
        let x = 0;
        while (x < w) {
            let v = 0;
            let dy = -COLLAR;
            while (dy <= COLLAR) {
                let yy = y + dy;
                if (yy < 0) { yy = 0; } else if (yy >= h) { yy = h - 1; };
                if (rowmax[yy * w + x] != 0) { v = 1; break; };
                dy = dy + 1;
            };
            grown[y * w + x] = v as byte;
            x = x + 1;
        };
        y = y + 1;
    };
    i = 0;
    while (i < npx) {
        if (amask[i] != 0 || (grown[i] != 0 && rk[i] > r)) { m[i] = 1; } else { m[i] = 0; };
        comp[i] = if m[i] == 0 { 1 } else { 0 };
        i = i + 1;
    };
    let res = label4(comp, w, h);
    let lab = res.lab;
    let n = res.n;
    if (n > 1) {
        let tot = zeros_l(n + 1);
        let lat = zeros_l(n + 1);
        let border: [byte] = io.buffer(n + 1);
        let fill: [byte] = io.buffer(n + 1);
        i = 0;
        while (i < npx) {
            let c = lab[i];
            if (c > 0) {
                tot[c] = tot[c] + 1;
                if (rk[i] > r) { lat[c] = lat[c] + 1; };
            };
            i = i + 1;
        };
        let x = 0;
        while (x < w) {
            let c = lab[x];
            if (c > 0) { border[c] = 1; };
            c = lab[(h - 1) * w + x];
            if (c > 0) { border[c] = 1; };
            x = x + 1;
        };
        y = 0;
        while (y < h) {
            let c = lab[y * w];
            if (c > 0) { border[c] = 1; };
            c = lab[y * w + w - 1];
            if (c > 0) { border[c] = 1; };
            y = y + 1;
        };
        let c = 1;
        while (c <= n) {
            if (border[c] == 0 && tot[c] == lat[c]) { fill[c] = 1; };
            c = c + 1;
        };
        i = 0;
        while (i < npx) {
            let c2 = lab[i];
            if (c2 > 0 && fill[c2] != 0) { m[i] = 1; };
            i = i + 1;
        };
    };
};

/** Palette entry for colour j: mean over core pixels (> 20) else mean over all its pixels. */
def palette_of(j: long, lbl: [long], r: [float], g: [float], b: [float], w: long, h: long) -> [long] {
    let cr = 0.0;
    let cg = 0.0;
    let cb = 0.0;
    let ar = 0.0;
    let ag = 0.0;
    let ab = 0.0;
    let core_n = 0;
    let all_n = 0;
    let y = 0;
    while (y < h) {
        let x = 0;
        while (x < w) {
            let i = y * w + x;
            if (lbl[i] == j) {
                all_n = all_n + 1;
                ar = ar + r[i];
                ag = ag + g[i];
                ab = ab + b[i];
                let is_core = true;
                let dy = -1;
                while (dy <= 1 && is_core) {
                    let yy = y + dy;
                    if (yy < 0) { yy = 0; } else if (yy >= h) { yy = h - 1; };
                    let dx = -1;
                    while (dx <= 1) {
                        let xx = x + dx;
                        if (xx < 0) { xx = 0; } else if (xx >= w) { xx = w - 1; };
                        if (lbl[yy * w + xx] != j) { is_core = false; break; };
                        dx = dx + 1;
                    };
                    dy = dy + 1;
                };
                if (is_core) {
                    core_n = core_n + 1;
                    cr = cr + r[i];
                    cg = cg + g[i];
                    cb = cb + b[i];
                };
            };
            x = x + 1;
        };
        y = y + 1;
    };
    let out: [long] = [0, 0, 0];
    if (core_n > 20) {
        out[0] = round_even(cr / (core_n as float));
        out[1] = round_even(cg / (core_n as float));
        out[2] = round_even(cb / (core_n as float));
    } else if (all_n > 0) {
        out[0] = round_even(ar / (all_n as float));
        out[1] = round_even(ag / (all_n as float));
        out[2] = round_even(ab / (all_n as float));
    };
    out
};

def run_svg(out_path: str) -> long {
    match fs.stdin().read_all() {
        { value: data } => {
            match svg_text(data) {
                { value: text } => {
                    match fs.write_text(out_path, text) {
                        { value: _ } => { return 0; },
                        { error: e } => {
                            eprintln("genwall: write ", out_path, ": ", e.operation, " ", e.code);
                            return 1;
                        }
                    }
                },
                { error: msg } => {
                    eprintln("genwall: ", msg);
                    return 1;
                }
            }
        },
        { error: e } => {
            eprintln("genwall: read stdin: ", e.operation, " ", e.code);
            return 1;
        }
    };
    1
};

type Generated = { data: [byte], layers: long, outlines: long, curves: long };

def generate_data(im: img.Image) -> Result<Generated, str> {
    if (im.w <= 0 || im.h <= 0) { fail "empty image"; };
    let w = im.w;
    let h = im.h;
    let npx = w * h;
    let r = zeros_f(npx);
    let g = zeros_f(npx);
    let b = zeros_f(npx);
    let i = 0;
    while (i < npx) {
        let o = i * 4;
        r[i] = (im.px[o] & 255) as float;
        g[i] = (im.px[o + 1] & 255) as float;
        b[i] = (im.px[o + 2] & 255) as float;
        i = i + 1;
    };
    let lbl = try quantize(r, g, b, w, h);
    let area_of = zeros_l(K);
    i = 0;
    while (i < npx) {
        let v = lbl[i];
        if (v < K) { area_of[v] = area_of[v] + 1; };
        i = i + 1;
    };
    let pr = zeros_l(K);
    let pg = zeros_l(K);
    let pb = zeros_l(K);
    let j = 0;
    while (j < K) {
        if (area_of[j] > 0) {
            let col = palette_of(j, lbl, r, g, b, w, h);
            pr[j] = col[0];
            pg[j] = col[1];
            pb[j] = col[2];
        };
        j = j + 1;
    };
    let order: [long] = [];
    j = 0;
    while (j < K) {
        if (area_of[j] > 0) { order += j; };
        j = j + 1;
    };
    let p = 1;
    while (p < order.length) {
        let v = order[p];
        let q = p - 1;
        while (q >= 0 && area_of[order[q]] < area_of[v]) {
            order[q + 1] = order[q];
            q = q - 1;
        };
        order[q + 1] = v;
        p = p + 1;
    };
    let rank_of = filled_l(K + 1, -1);
    let ri = 0;
    while (ri < order.length) {
        rank_of[order[ri]] = ri;
        ri = ri + 1;
    };
    let rk = filled_l(npx, -1);
    i = 0;
    while (i < npx) {
        let v = lbl[i];
        if (v < K) { rk[i] = rank_of[v]; };
        i = i + 1;
    };
    let amask: [byte] = io.buffer(npx);
    let rowmax: [byte] = io.buffer(npx);
    let grown: [byte] = io.buffer(npx);
    let m: [byte] = io.buffer(npx);
    let comp: [byte] = io.buffer(npx);
    let maskf = zeros_f(npx);
    let gbuf = zeros_f(npx);
    let tmpf = zeros_f(npx);
    let pad = zeros_f((h + 2) * (w + 2));
    let layers: [Layer] = [];
    let r_idx = 0;
    while (r_idx < order.length) {
        let cj = order[r_idx];
        make_layer_mask(r_idx, rk, w, h, amask, rowmax, grown, m, comp);
        i = 0;
        while (i < npx) {
            maskf[i] = if m[i] != 0 { 1.0 } else { 0.0 };
            i = i + 1;
        };
        blur_into(maskf, w, h, SMOOTH, gbuf, tmpf);
        let raw = contours(gbuf, w, h, pad);
        let loops: [[[float]]] = [];
        let ci = 0;
        while (ci < raw.length) {
            let c = raw[ci];
            let ar = polygon_area(c);
            if (ar < 0.0) { ar = 0.0 - ar; };
            if (ar >= MINAREA) {
                let poly = resample(c, 1.0);
                if (poly.length / 2 >= 6) {
                    let curves = fit_loop(poly);
                    loops.push(curves);
                };
            };
            ci = ci + 1;
        };
        layers.push({ r: pr[cj], g: pg[cj], b: pb[cj], loops: loops });
        r_idx = r_idx + 1;
    };
    let data = encode(w, layers);
    let outlines = 0;
    let curves = 0;
    let li = 0;
    while (li < layers.length) {
        let lay = layers[li];
        outlines = outlines + lay.loops.length;
        let oi = 0;
        while (oi < lay.loops.length) {
            curves = curves + lay.loops[oi].length;
            oi = oi + 1;
        };
        li = li + 1;
    };
    let result: Generated = { data: data, layers: layers.length, outlines: outlines, curves: curves };
    { value: result }
};

def main(args: [str]) -> long {
    if (args.length >= 3 && args[1] == "--svg") {
        return run_svg(args[2]);
    };
    let src = if args.length >= 2 { args[1] } else { "os/assets/wallpaper.png" };
    match img.load(src) {
        { value: im } => {
            match generate_data(im) {
                { value: gen } => {
                    match fs.stdout().write_all(gen.data) {
                        { value: _ } => {
                            eprintln("genwall: ", gen.layers, " layers, ", gen.outlines, " outlines, ", gen.curves, " curves, ", gen.data.length, " bytes");
                            return 0;
                        },
                        { error: e } => {
                            eprintln("genwall: write stdout: ", e.operation, " ", e.code);
                            return 1;
                        }
                    }
                },
                { error: msg } => {
                    eprintln("genwall: ", msg);
                    return 1;
                }
            }
        },
        { error: e } => {
            eprintln("genwall: ", src, ": ", e.message);
            return 1;
        }
    };
    1
};

exit(main(argv()));
