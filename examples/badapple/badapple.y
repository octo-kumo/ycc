embed DATA from "t80";

// raw memory management haha
// mmap=9
// address=0 (kernel chooses)
// length=4096
// prot=3 (PROT_READ | PROT_WRITE)
// flags=34 (MAP_PRIVATE | MAP_ANONYMOUS),
// fd=-1 (no backing file)
// offset=0
let mem = syscall(9, 0, 4096, 3, 34, -1, 0);
let F = mem + 600;
let ts = mem + 1088;
let obuf = mem + 1104;

let pos = 0;
let clo = 0;
let chi = 65535;
let ccode = 0;

let bits = 0;
def gb() {
    if ((bits & 255) == 0) {
        if (pos >= len(DATA)) { return 0; };
        bits = byte_at(DATA, pos) * 2 + 1;
        pos ++;
    };
    bits *= 2;
    (bits >> 9) & 1
};

def dec(p: long) {
    let split = chi - (((chi - clo + 1) * (65536 - p)) >> 16);
    let bit = 0;
    if (ccode <= split) { chi = split; } else { bit = 1; clo = split + 1; };
    while (true) {
        let base = 0;
        if (clo >= 32768) { base = 32768; }
        else if (chi >= 32768) {
            if (clo < 16384 || chi >= 49152) { break; };
            base = 16384;
        };
        clo = (clo - base) * 2;
        chi = (chi - base) * 2 + 1;
        ccode = (ccode - base) * 2 + gb();
    };
    bit
};

def kf(d: long, s: long) {
    for y in 0..15 {
        let context = 0;
        for x in 0..20 {
            let src: *byte = ptr_from(s);
            let sv = *src;
            let model: *long = ptr_from(mem + 1024 + (context | (sv << 2)) * 8);
            let p = *model;
            let b = dec(p);
            if (b != 0) { *model = p - (p >> 5); }
            else { *model = p + ((65536 - p) >> 5); };
            let pixel = b ^ sv;
            let dst: *byte = ptr_from(d);
            *dst = pixel;
            context = (pixel << 1) | sv;
            d ++;
            s ++;
        };
    };
};

def now_us() -> long {
    syscall(228, 1, ts);
    let sec: *long = ptr_from(ts);
    let ns: *long = ptr_from(ts + 8);
    *sec * 1000000 + ((*ns * 274877907) >> 38)
};

def clamp(i: long, last: long) {
    if (i < 0) { return 0; };
    if (i > last) { return last; };
    i
};

def paint_frame(glyphs: str, cur: long, next: long, threshold: long) -> void {
    let dst = F;
    for y in -1..16 {
        let row = clamp(y, 14) * 20;
        for x in -1..21 {
            let i = row + clamp(x, 19);
            let src: *byte = ptr_from((if ((i * 2654435761) & 4294967295) < threshold {
                next
            } else { cur }) + i);
            let pixel: *byte = ptr_from(dst);
            *pixel = *src;
            dst ++;
        };
    };
    for y in 1..31 {
        let o = obuf + 7;
        let lasto = -1;
        for x in 2..82 {
            let p = F + (y >> 1) * 22 + (x >> 2);
            let top: *u16 = ptr_from(p);
            let bottom: *u16 = ptr_from(p + 22);
            let pairs = *top | (*bottom << 2);
            let j = (pairs | (pairs >> 7)) & 15
                | ((x & 3) << 4) | ((y & 1) << 6);
            let index = byte_at(glyphs, j);
            let g = byte_at(glyphs, index);
            let f = g >> 7;
            if (f != lasto) {
                let head: *long = ptr_from(o);
                let tail: *u16 = ptr_from(o + 8);
                *head = 0x343b37333b305b1b - (f * (7 << 40));
                *tail = 0x6d30 + f * 7;
                o += 10;
                lasto = f;
            };

            let out: *byte = ptr_from(o);
            if (g == 0) {
                *out = 32;
                o ++;
            } else {
                let rest: *u16 = ptr_from(o + 1);
                *out = 226;
                *rest = 128 | g | (byte_at(glyphs, index + 1) << 8);
                o += 3;
            };
        };
        let digits: *u16 = ptr_from(obuf + 2);
        let tens = (y * 103) >> 10;
        *digits = 0x3030 + tens + ((y - tens * 10) << 8);
        os_call("y_os_write", 1, obuf, o - obuf);
    };
};

def play(glyphs: str) -> long {
    if (mem < 0) { syscall(60, 1); };
    let cur = mem;
    let next = mem + 300;
    let sched = now_us();
    let skip = false;
    for i in 0..16 { ccode = (ccode << 1) | gb(); };
    for i in 0..8 { let p: *long = ptr_from(mem + 1024 + i * 8); *p = 32768; };
    let cursor: *long = ptr_from(obuf);
    *cursor = 0x48313b30305b1b;
    kf(cur, next);
    os_call("y_os_write", 1, "\x1b[?1049h\x1b[?25l", 14);
    for t in 0..6569 {
        let ph = t & 3;
        if (ph == 0 && t < 6568) { kf(next, cur); };
        if (!skip) { paint_frame(glyphs, cur, next, ph << 30); };
        if (ph == 3) {
            let dead = cur;
            cur = next;
            next = dead;
        };
        sched += 33333;
        let d = sched - now_us();
        skip = d <= -33333;
        while (d > 0) {
            let sec: *long = ptr_from(ts);
            let ns: *long = ptr_from(ts + 8);
            *sec = 0;
            *ns = (if d > 1200 { d - 1000 } else { d }) * 1000;
            os_call("y_os_nanosleep", ts);
            d = sched - now_us();
        };
    };
    os_call("y_os_write", 1, "\x1b[?25h\x1b[?1049l", 14);
    0
};

#{
    let QT: [long; 16] = [32, 0x2597, 0x2596, 0x2584, 0x259d, 0x2590, 0x259e, 0x259f, 0x2598, 0x259a, 0x258c, 0x2599, 0x2580, 0x259c, 0x259b, 0x2588];
    def cls(m: long) -> long {
        if (m == 0x88) { return 0x2582; };
        if (m == 0xee) { return 0x2586; };
        if (((m ^ (m >> 1)) & 0x55) != 0) { return 0; };
        QT[((m & 1) << 3) | ((m & 16) >> 2) | ((m & 4) >> 1) | ((m & 64) >> 6)]
    };
    let table = "";
    let palette = "";
    let offsets: { str => long } = {};
    for j in 0..128 {
        let m = 0;
        let ink = 0;
        for y in 0..4 {
            let wy = ((j >> 4) & 4) + y;
            for x in 0..2 {
                let wx = ((j >> 3) & 6) + x;
                let v = ((j & 1) * (8 - wx) + ((j >> 1) & 1) * wx) * (8 - wy)
                    + (((j >> 2) & 1) * (8 - wx) + ((j >> 3) & 1) * wx) * wy;
                if (v >= 32) { m = m | (1 << (4 * x + y)); ink ++; };
            };
        };
        let g = cls(m);
        let f = 0;
        if (g == 0) {
            m = m ^ 255;
            g = cls(m);
            f = 1;
        };
        if (g == 0) {
            if (ink > 4) { f = 1; }
            else { f = 0; m = m ^ 255; };
            g = 0x2800 + m;
        };
        let a = chr(if g == 32 { 0 } else { (f << 7) | ((g >> 6) & 63) });
        let pair = a + chr(128 | (g & 63));
        if (!(pair in offsets)) {
            offsets[pair] = 128 + len(palette);
            palette += pair;
        };
        table += chr(offsets[pair]!);
    };
    "let result = play(" + ycc_quote(table + palette) + ");"
}#
