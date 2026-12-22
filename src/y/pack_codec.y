// Compression and decompression of byte strings for packed data.

// ── the pack's LZ codec ─────────────────────────────────────────────────
def pack_plain(raw: str) -> str {
    if (len(raw) == 0 || raw[0] >= 48) { raw } else if (raw[0] == 2) { lz_decode(raw) } else { "" }
};

// Method 2: lz, the decoded length in the four bytes after this one.
def lz_method() -> str {
    chr(2)
};

// n as four bytes, least significant first.
def le32_str(n: long) -> str {
    chr(n & 255) + chr((n >> 8) & 255) + chr((n >> 16) & 255) + chr((n >> 24) & 255)
};

// 12 bits of a Knuth multiplier over four bytes: 4096 slots, first match wins,
// the table always holds the most recent position.
def lz_hash(b: [byte], at: long) -> long {
    let v = b[at] + b[at + 1] * 256 + b[at + 2] * 65536 + b[at + 3] * 16777216;
    ((v * 2654435761) >> 12) & 4095
};

// The 15+ extension of a length: 255s while it lasts, then the remainder.
def lz_more(out: [str], v: long) -> [str] {
    let left = v;
    while (left >= 255) {
        out += chr(255);
        left = left - 255;
    };
    out += chr(left);
    out
};

def lz_encode(s: str) -> str {
    let b = bytes(s);
    let n = len(b);
    let out: [str] = [];
    let tab: [long] = [];
    let i = 0;
    while (i < 4096) {
        tab += -1;
        i = i + 1;
    };
    let at = 0;
    let lit = 0;
    while (at < n) {
        let hit = false;
        let mlen = 0;
        let moff = 0;
        if (at + 4 <= n) {
            let h = lz_hash(b, at);
            let cand = tab[h];
            tab[h] = at;
            if (cand >= 0 && at - cand <= 65535) {
                let k = 0;
                while (at + k < n && b[cand + k] == b[at + k]) {
                    k = k + 1;
                };
                if (k >= 4) {
                    hit = true;
                    mlen = k;
                    moff = at - cand;
                };
            };
        };
        if (hit) {
            let ll = at - lit;
            let lh = ll;
            if (lh > 15) { lh = 15; };
            let mh = mlen - 4;
            if (mh > 15) { mh = 15; };
            out += chr(lh * 16 + mh);
            if (ll >= 15) { out = lz_more(out, ll - 15); };
            let q = lit;
            while (q < at) {
                out += chr(b[q]);
                q = q + 1;
            };
            out += chr(moff & 255);
            out += chr((moff >> 8) & 255);
            if (mh == 15) { out = lz_more(out, mlen - 4 - 15); };
            at = at + mlen;
            lit = at;
        } else {
            at = at + 1;
        };
    };
    // The last run is literals only, which is how the reader knows to stop.
    let ll = n - lit;
    let lh = ll;
    if (lh > 15) { lh = 15; };
    out += chr(lh * 16);
    if (ll >= 15) { out = lz_more(out, ll - 15); };
    let q = lit;
    while (q < n) {
        out += chr(b[q]);
        q = q + 1;
    };
    join(out, "")
};

def lz_decode(s: str) -> str {
    let b = bytes(s);
    let n = len(b);
    if (n < 5) { return ""; };
    let tot = b[1] + b[2] * 256 + b[3] * 65536 + b[4] * 16777216;
    if (tot > 16777216) { return ""; };
    let out = zero_bytes(tot);
    let sp = b.ptr;
    let dp = out.ptr;
    let at = 5;
    let w = 0;
    let ok = true;
    while (ok && at < n) {
        let t = b[at];
        at = at + 1;
        let ll = t >> 4;
        let mh = t & 15;
        if (ll == 15) {
            let more = true;
            while (more && ok) {
                if (at >= n) {
                    ok = false;
                } else {
                    let x = b[at];
                    at = at + 1;
                    ll = ll + x;
                    if (x != 255) { more = false; };
                };
            };
        };
        if (ok && (at + ll > n || w + ll > tot)) { ok = false; };
        if (ok) {
            y_copy_fwd(dp + w, sp + at, ll);
            at = at + ll;
            w = w + ll;
        };
        // A match follows unless this was the final literal run.
        if (ok && at < n) {
            if (at + 2 > n) {
                ok = false;
            } else {
                let moff = b[at] + b[at + 1] * 256;
                at = at + 2;
                let mlen = mh + 4;
                if (mh == 15) {
                    let more = true;
                    while (more && ok) {
                        if (at >= n) {
                            ok = false;
                        } else {
                            let x = b[at];
                            at = at + 1;
                            mlen = mlen + x;
                            if (x != 255) { more = false; };
                        };
                    };
                };
                if (ok && (moff == 0 || moff > w || w + mlen > tot)) { ok = false; };
                if (ok) {
                    y_copy_fwd(dp + w, dp + (w - moff), mlen);
                    w = w + mlen;
                };
            };
        };
    };
    if (ok && w == tot) { from_bytes(out) } else { "" }
};

// n zero bytes: one allocation and one word loop (prelude.s). Doubling a
// block by slices copied every byte about three times.
ndef y_bytes_zero(n: long) -> [byte] = "y_bytes_zero";

def zero_bytes(n: long) -> [byte] {
    y_bytes_zero(n)
};

// n bytes front to back (prelude.s): a source that starts less than n bytes
// before the destination repeats what was just written, which is what an lz
// match with an offset shorter than its length means.
ndef y_copy_fwd(dst: *byte, src: *byte, n: long) -> long = "y_copy_fwd";

// The payload as it is stored: compressed when that is smaller, method byte
// first. A plain pack starts with the version line's `y`, so the two cannot be
// confused and an older reader sees a pack it does not know (and falls back).
def pack_store(s: str) -> str {
    let z = lz_encode(s);
    if (len(z) + 5 < len(s)) { lz_method() + le32_str(len(s)) + z } else { s }
};

def pack_plain_frame(raw: str) -> str {
    let ver = pack_version();
    if (len(raw) <= len(ver) || raw[:len(ver)] != ver) { return ""; };
    let cur: Cursor = { s: raw, p: len(ver) };
    let n = pack_num(cur);
    let out: [str] = [ver];
    out = pack_put(out, n as str);
    let i = 0;
    let bad = false;
    while (!bad && i < n) {
        let nm = pack_get(cur);
        let body = pack_get(cur);
        let plain = pack_plain(body);
        if (len(body) > 0 && len(plain) == 0) { bad = true; } else {
            out = pack_put(out, nm);
            out = pack_put(out, plain);
        };
        i = i + 1;
    };
    if (bad) { "" } else { join(out, "") }
};

// ── the pack's deflate encoders ─────────────────────────────────────────

// The bit writer (zlib.y Out/put/put_code).
type DzOut = { b: [byte], acc: long, n: long };

// `bits` low bits of `v`, least significant first.
def dz_put(o: DzOut, v: long, bits: long) -> long {
    if (bits > 0) {
        o.acc = o.acc | (v << o.n);
        o.n = o.n + bits;
    };
    while (o.n >= 8) {
        o.b += o.acc as byte;
        o.acc = o.acc >>> 8;
        o.n = o.n - 8;
    };
    0
};

// A Huffman code travels most significant bit first.
def dz_put_code(o: DzOut, code: long, bits: long) -> long {
    let r = 0;
    let i = 0;
    while (i < bits) {
        r = (r << 1) | ((code >> i) & 1);
        i = i + 1;
    };
    dz_put(o, r, bits)
};

// The fixed literal/length code (RFC 1951 3.2.6).
def dz_put_lit(o: DzOut, sym: long) -> long {
    if (sym < 144) { dz_put_code(o, 48 + sym, 8) }
    else if (sym < 256) { dz_put_code(o, 400 + sym - 144, 9) }
    else if (sym < 280) { dz_put_code(o, sym - 256, 7) }
    else { dz_put_code(o, 192 + sym - 280, 8) }
};

let DZ_LBASE = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
let DZ_LEXT = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
let DZ_DBASE = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577];
let DZ_DEXT = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];

def dz_len_sym(len: long) -> long {
    let s = 28;
    while (DZ_LBASE[s] > len) { s = s - 1; };
    s
};

def dz_dist_sym(d: long) -> long {
    let s = 29;
    while (DZ_DBASE[s] > d) { s = s - 1; };
    s
};

// The data as deflate's "no compression" blocks: 5 bytes each 65535, five
// for an empty stream.
def dz_stored(data: [byte]) -> [byte] {
    let out: [byte] = [];
    let n = data.length;
    let p = 0;
    if (n == 0) {
        out += 1;
        out += 0;
        out += 0;
        out += 255;
        out += 255;
        return out;
    };
    while (p < n) {
        let m = if (n - p > 65535) { 65535 } else { n - p };
        out += if (p + m >= n) { 1 } else { 0 };
        out += m as byte;
        out += (m >> 8) as byte;
        out += ((m ^ 65535) & 255) as byte;
        out += ((m ^ 65535) >> 8) as byte;
        let k = 0;
        while (k < m) {
            out += data[p + k];
            k = k + 1;
        };
        p = p + m;
    };
    out
};

// The LZ77 parse as two parallel arrays: `len[i]` is 0 for a literal (its
// value in `other[i]`) or the match length, `other[i]` the match distance.
type DzTokens = { len: [long], other: [long] };

// One position's best match: `len` 0 means none.
type DzMatch = { len: long, other: long };

// A match at least this long ends the chain search: chasing further
// candidates to lengthen an already good match costs time and buys almost
// nothing. It is zlib's `nice_match`; 258 (the maximum length) means never
// stop early.
let DZ_NICE = 64;

// A match at least this long makes the lazy lookahead's chain search short:
// the current match is already good, so only a much longer one at the next
// position would change the choice. zlib cuts the chain the same way.
let DZ_GOOD = 32;

// The lazy lookahead searches at most this fraction of the main chain: it only
// has to find a strictly longer match one byte on, and that search is the
// single biggest cost of the parse (measured: uncapped it is 120 ms of a
// 256 ms pack of ycc's 3 MB payload, for 36 KB of output).
let DZ_LAZY_DIV = 4;

def dz_find(data: [byte], head: [long], prev: [long], p: long, effort: long, floor: long) -> DzMatch {
    let n = data.length;
    let best = floor;
    let bestd = 0;
    if (p + 2 < n) {
        let h = ((data[p] << 8) ^ (data[p + 1] << 4) ^ data[p + 2]) & 65535;
        let cand = head[h];
        let tries = 0;
        while (cand >= 0 && p - cand <= 32768 && tries < effort && best < DZ_NICE) {
            if (p + best >= n) {
                // no match from here can beat `best`: the chain is over
                cand = -1;
            } else {
                if (data[cand + best] == data[p + best]) {
                    let l = 0;
                    while (l < 258 && p + l < n && data[cand + l] == data[p + l]) { l = l + 1; };
                    if (l > best) {
                        best = l;
                        bestd = p - cand;
                    };
                };
                cand = prev[cand];
                tries = tries + 1;
            };
        };
    };
    { len: best, other: bestd }
};

// `p` joins its hash chain (the most recent position first).
def dz_insert(data: [byte], head: [long], prev: [long], p: long) -> long {
    let n = data.length;
    if (p + 2 < n) {
        let h = ((data[p] << 8) ^ (data[p + 1] << 4) ^ data[p + 2]) & 65535;
        prev[p] = head[h];
        head[h] = p;
    };
    0
};

def dz_tokens(data: [byte], effort: long) -> DzTokens {
    let n = data.length;
    let len: [long] = [];
    let other: [long] = [];
    let head: [long] = [];
    let i = 0;
    while (i < 65536) {
        head += -1;
        i = i + 1;
    };
    let prev: [long] = [];
    i = 0;
    while (i < n) {
        prev += -1;
        i = i + 1;
    };
    let p = 0;
    let have = false;   // `best` was found for this `p` by the lookahead
    let best = 0;
    let bestd = 0;
    while (p < n) {
        if (!have) {
            let m = dz_find(data, head, prev, p, effort, 0);
            best = m.len;
            bestd = m.other;
        };
        if (best >= 3 && best < DZ_NICE && p + 1 < n) {
            dz_insert(data, head, prev, p);
            let le = effort / DZ_LAZY_DIV;
            if (best >= DZ_GOOD && le > 4) { le = le / 2; };
            if (le < 4) { le = 4; };
            let m1 = dz_find(data, head, prev, p + 1, le, best);
            if (m1.len > best) {
                len += 0;
                other += data[p];
                p = p + 1;
                best = m1.len;
                bestd = m1.other;
                have = true;
                continue;
            };
            let q = p + 1;
            while (q < p + best) {
                dz_insert(data, head, prev, q);
                q = q + 1;
            };
            len += best;
            other += bestd;
            p = p + best;
            have = false;
            best = 0;
        } else if (best >= 3) {
            let q = p;
            while (q < p + best) {
                dz_insert(data, head, prev, q);
                q = q + 1;
            };
            len += best;
            other += bestd;
            p = p + best;
            have = false;
            best = 0;
        } else {
            dz_insert(data, head, prev, p);
            len += 0;
            other += data[p];
            p = p + 1;
            have = false;
            best = 0;
        };
    };
    { len: len, other: other }
};

/** `data` as a raw deflate stream: one fixed-Huffman block over LZ77 matches
found along hash chains (`effort` candidates per position), or stored blocks
when those are not smaller. */
def deflate_pack(data: str, effort: long) -> str {
    let d = bytes(data);
    let n = d.length;
    let tk = dz_tokens(d, effort);
    let o: DzOut = { b: [], acc: 0, n: 0 };
    dz_put(o, 1, 1);
    dz_put(o, 1, 2);
    let i = 0;
    while (i < tk.len.length) {
        if (tk.len[i] == 0) {
            dz_put_lit(o, tk.other[i]);
        } else {
            let ls = dz_len_sym(tk.len[i]);
            dz_put_lit(o, 257 + ls);
            dz_put(o, tk.len[i] - DZ_LBASE[ls], DZ_LEXT[ls]);
            let ds = dz_dist_sym(tk.other[i]);
            dz_put_code(o, ds, 5);
            dz_put(o, tk.other[i] - DZ_DBASE[ds], DZ_DEXT[ds]);
        };
        i = i + 1;
    };
    dz_put_lit(o, 256);
    if (o.n > 0) { dz_put(o, 0, 8 - o.n); };
    if (o.b.length >= n + 5 + 5 * (n / 65535)) { return from_bytes(dz_stored(d)); };
    from_bytes(o.b)
};

def dz_heap_less(weight: [long], a: long, b: long) -> bool {
    weight[a] < weight[b] || (weight[a] == weight[b] && a < b)
};

def dz_heap_push(h: [long], hs: long, weight: [long], v: long) -> long {
    let i = hs;
    h[i] = v;
    while (i > 0) {
        let par = (i - 1) / 2;
        if (!dz_heap_less(weight, h[i], h[par])) { break; };
        let t = h[par];
        h[par] = h[i];
        h[i] = t;
        i = par;
    };
    hs + 1
};

// The root goes into `top[0]`; the new size is the answer.
def dz_heap_pop(h: [long], hs: long, weight: [long], top: [long]) -> long {
    top[0] = h[0];
    let size = hs - 1;
    h[0] = h[size];
    let i = 0;
    while (true) {
        let l = 2 * i + 1;
        let r = l + 1;
        let m = i;
        if (l < size && dz_heap_less(weight, h[l], h[m])) { m = l; };
        if (r < size && dz_heap_less(weight, h[r], h[m])) { m = r; };
        if (m == i) { break; };
        let t = h[m];
        h[m] = h[i];
        h[i] = t;
        i = m;
    };
    size
};

// One unrestricted Huffman build over `n` symbols whose weights are `w`
// (0 = absent). Two or more present symbols give a complete tree; one present
// symbol gets length 1, which inflate accepts as its one-code case.
def dz_huff_once(w: [long], n: long) -> [long] {
    let weight: [long] = [];
    let parent: [long] = [];
    let live = 0;
    let i = 0;
    while (i < n) {
        weight += w[i];
        parent += -1;
        if (w[i] > 0) { live = live + 1; };
        i = i + 1;
    };
    let lens: [long] = [];
    i = 0;
    while (i < n) {
        lens += 0;
        i = i + 1;
    };
    if (live == 0) { return lens; };
    if (live == 1) {
        i = 0;
        while (i < n) {
            if (w[i] > 0) { lens[i] = 1; };
            i = i + 1;
        };
        return lens;
    };
    let h: [long] = [];
    i = 0;
    while (i < live) {
        h += 0;
        i = i + 1;
    };
    let hs = 0;
    i = 0;
    while (i < n) {
        if (w[i] > 0) { hs = dz_heap_push(h, hs, weight, i); };
        i = i + 1;
    };
    let top: [long] = [0];
    let total = n;
    while (hs > 1) {
        let a = h[0];
        hs = dz_heap_pop(h, hs, weight, top);
        let b = h[0];
        hs = dz_heap_pop(h, hs, weight, top);
        weight += weight[a] + weight[b];
        parent += -1;
        parent[a] = total;
        parent[b] = total;
        hs = dz_heap_push(h, hs, weight, total);
        total = total + 1;
    };
    i = 0;
    while (i < n) {
        if (w[i] > 0) {
            let dep = 0;
            let q = i;
            while (parent[q] >= 0) {
                q = parent[q];
                dep = dep + 1;
            };
            lens[i] = dep;
        };
        i = i + 1;
    };
    lens
};

// Lengths capped at `maxbits`: halve every weight and rebuild, which keeps
// every present symbol present and converges because all-equal weights give a
// balanced tree under 15 for these alphabets.
def dz_huff_lengths(w: [long], n: long, maxbits: long) -> [long] {
    let t: [long] = [];
    let i = 0;
    while (i < n) {
        t += w[i];
        i = i + 1;
    };
    let lens: [long] = [];
    let go = true;
    while (go) {
        lens = dz_huff_once(t, n);
        let mx = 0;
        i = 0;
        while (i < n) {
            if (lens[i] > mx) { mx = lens[i]; };
            i = i + 1;
        };
        if (mx <= maxbits) { go = false; } else {
            i = 0;
            while (i < n) {
                t[i] = (t[i] + 1) / 2;
                i = i + 1;
            };
        };
    };
    lens
};

// The canonical code of every symbol with a length: the decoder builds the
// same table (zlib.y build), so the codes agree by construction.
def dz_huff_codes(lens: [long], n: long) -> [long] {
    let bl: [long] = [];
    let i = 0;
    while (i <= 15) {
        bl += 0;
        i = i + 1;
    };
    i = 0;
    while (i < n) {
        if (lens[i] > 0) { bl[lens[i]] = bl[lens[i]] + 1; };
        i = i + 1;
    };
    let next: [long] = [];
    i = 0;
    while (i <= 15) {
        next += 0;
        i = i + 1;
    };
    let code = 0;
    i = 1;
    while (i <= 15) {
        code = (code + bl[i - 1]) << 1;
        next[i] = code;
        i = i + 1;
    };
    let out: [long] = [];
    i = 0;
    while (i < n) {
        if (lens[i] > 0) {
            out += next[lens[i]];
            next[lens[i]] = next[lens[i]] + 1;
        } else {
            out += 0;
        };
        i = i + 1;
    };
    out
};

// 286 literal/length frequencies (256 is end-of-block) and 30 distance ones,
// over the tokens `[lo, hi)` -- one deflate block's worth.
def dz_freqs(tk: DzTokens, lo: long, hi: long) -> { lit: [long], dist: [long] } {
    let lit: [long] = [];
    let i = 0;
    while (i < 286) {
        lit += 0;
        i = i + 1;
    };
    let dist: [long] = [];
    i = 0;
    while (i < 30) {
        dist += 0;
        i = i + 1;
    };
    i = lo;
    while (i < hi) {
        if (tk.len[i] == 0) {
            lit[tk.other[i]] = lit[tk.other[i]] + 1;
        } else {
            let ls = dz_len_sym(tk.len[i]);
            lit[257 + ls] = lit[257 + ls] + 1;
            let ds = dz_dist_sym(tk.other[i]);
            dist[ds] = dist[ds] + 1;
        };
        i = i + 1;
    };
    lit[256] = lit[256] + 1;
    { lit: lit, dist: dist }
};

// The code lengths of one tree as the 19-symbol code-length alphabet: 16
// repeats the previous length 3..6 times (2 bits), 17 sends 3..10 zeros
// (3 bits), 18 sends 11..138 zeros (7 bits).
def dz_cl_encode(lens: [long]) -> { csym: [long], extra: [long], bits: [long] } {
    let sym: [long] = [];
    let extra: [long] = [];
    let bits: [long] = [];
    let i = 0;
    while (i < lens.length) {
        let l = lens[i];
        let run = 1;
        while (i + run < lens.length && lens[i + run] == l) { run = run + 1; };
        if (l == 0) {
            let left = run;
            while (left >= 11) {
                let take = if (left > 138) { 138 } else { left };
                sym += 18;
                extra += take - 11;
                bits += 7;
                left = left - take;
            };
            while (left >= 3) {
                let take = if (left > 10) { 10 } else { left };
                sym += 17;
                extra += take - 3;
                bits += 3;
                left = left - take;
            };
            while (left > 0) {
                sym += 0;
                extra += 0;
                bits += 0;
                left = left - 1;
            };
        } else {
            sym += l;
            extra += 0;
            bits += 0;
            let left = run - 1;
            while (left >= 3) {
                let take = if (left > 6) { 6 } else { left };
                sym += 16;
                extra += take - 3;
                bits += 2;
                left = left - take;
            };
            while (left > 0) {
                sym += l;
                extra += 0;
                bits += 0;
                left = left - 1;
            };
        };
        i = i + run;
    };
    { csym: sym, extra: extra, bits: bits }
};

// The order the code-length code lengths travel in (RFC 1951).
let DZ_CL_ORDER = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

// How many input bytes one dynamic block covers before the next block builds
// its own trees. A whole 3 MB binary in ONE block pays for one global symbol
// distribution and loses wherever the data changes character (code, rodata,
// the pack); 64 KiB blocks win a few per cent, at ~60 bytes of header each.
let DZ_BLOCK = 65536;

// One dynamic-Huffman block: its own trees over tokens `[lo, hi)`, the header
// that carries them, then the symbols. `last` is BFINAL.
def dz_block(o: DzOut, tk: DzTokens, lo: long, hi: long, last: bool) -> long {
    let fq = dz_freqs(tk, lo, hi);
    let ll = dz_huff_lengths(fq.lit, 286, 15);
    let dl = dz_huff_lengths(fq.dist, 30, 15);
    // HLIT/HDIST: the last symbol with a code, and at least 257 + 1 entries.
    // A block with no matches at all still needs one distance code, and the
    // decoder accepts a single one-bit code (its incomplete-tree case).
    let nlen = 286;
    while (nlen > 257 && ll[nlen - 1] == 0) { nlen = nlen - 1; };
    let ndist = 30;
    while (ndist > 1 && dl[ndist - 1] == 0) { ndist = ndist - 1; };
    let dused = false;
    let du = 0;
    while (du < 30) {
        if (fq.dist[du] > 0) { dused = true; };
        du = du + 1;
    };
    if (!dused) { dl[0] = 1; };
    let all: [long] = [];
    let i = 0;
    while (i < nlen) {
        all += ll[i];
        i = i + 1;
    };
    i = 0;
    while (i < ndist) {
        all += dl[i];
        i = i + 1;
    };
    let cl = dz_cl_encode(all);
    let clfreq: [long] = [];
    i = 0;
    while (i < 19) {
        clfreq += 0;
        i = i + 1;
    };
    i = 0;
    while (i < cl.csym.length) {
        clfreq[cl.csym[i]] = clfreq[cl.csym[i]] + 1;
        i = i + 1;
    };
    // the code-length tree must be complete (inflate refuses an incomplete one
    // here), so a single distinct symbol gets a second, unused one
    let cllive = 0;
    i = 0;
    while (i < 19) {
        if (clfreq[i] > 0) { cllive = cllive + 1; };
        i = i + 1;
    };
    if (cllive < 2) {
        i = 0;
        while (i < 19 && clfreq[i] > 0) { i = i + 1; };
        clfreq[i] = 1;
    };
    let cll = dz_huff_lengths(clfreq, 19, 7);
    let clc = dz_huff_codes(cll, 19);
    let lc = dz_huff_codes(ll, 286);
    let dc = dz_huff_codes(dl, 30);
    dz_put(o, if (last) { 1 } else { 0 }, 1);
    dz_put(o, 2, 2);
    dz_put(o, nlen - 257, 5);
    dz_put(o, ndist - 1, 5);
    let hclen = 19;
    while (hclen > 4 && cll[DZ_CL_ORDER[hclen - 1]] == 0) { hclen = hclen - 1; };
    dz_put(o, hclen - 4, 4);
    i = 0;
    while (i < hclen) {
        dz_put(o, cll[DZ_CL_ORDER[i]], 3);
        i = i + 1;
    };
    i = 0;
    while (i < cl.csym.length) {
        dz_put_code(o, clc[cl.csym[i]], cll[cl.csym[i]]);
        if (cl.bits[i] > 0) { dz_put(o, cl.extra[i], cl.bits[i]); };
        i = i + 1;
    };
    i = lo;
    while (i < hi) {
        if (tk.len[i] == 0) {
            let s = tk.other[i];
            dz_put_code(o, lc[s], ll[s]);
        } else {
            let l = tk.len[i];
            let ls = dz_len_sym(l);
            dz_put_code(o, lc[257 + ls], ll[257 + ls]);
            if (DZ_LEXT[ls] > 0) { dz_put(o, l - DZ_LBASE[ls], DZ_LEXT[ls]); };
            let dd = tk.other[i];
            let ds = dz_dist_sym(dd);
            dz_put_code(o, dc[ds], dl[ds]);
            if (DZ_DEXT[ds] > 0) { dz_put(o, dd - DZ_DBASE[ds], DZ_DEXT[ds]); };
        };
        i = i + 1;
    };
    dz_put_code(o, lc[256], ll[256]);
    0
};

/** `data` as a raw deflate stream of dynamic-Huffman blocks (DZ_BLOCK input
bytes each) over the LZ77 parse of deflate_pack, or stored blocks when that
is not smaller. */
def deflate_dynamic(data: str, effort: long) -> str {
    let d = bytes(data);
    let n = d.length;
    let tk = dz_tokens(d, effort);
    let nt = tk.len.length;
    // the token index each block starts at, ending with nt; an empty stream is
    // one empty block, so the fallback below still sees a valid stream
    let bs: [long] = [0];
    let i = 0;
    let span = 0;
    while (i < nt) {
        span += if (tk.len[i] == 0) { 1 } else { tk.len[i] };
        i = i + 1;
        if (span >= DZ_BLOCK) {
            bs += i;
            span = 0;
        };
    };
    if (bs[bs.length - 1] != nt) { bs += nt; };
    let o: DzOut = { b: [], acc: 0, n: 0 };
    let k = 0;
    while (k + 1 < bs.length) {
        dz_block(o, tk, bs[k], bs[k + 1], bs[k + 1] == nt);
        k = k + 1;
    };
    if (o.n > 0) { dz_put(o, 0, 8 - o.n); };
    // stored blocks are the data itself plus 5 bytes each 65535, five for an
    // empty stream
    let sl = 5;
    if (n > 0) { sl = n + 5 * ((n + 65534) / 65535); };
    if (o.b.length >= sl) { return from_bytes(dz_stored(d)); };
    from_bytes(o.b)
};
