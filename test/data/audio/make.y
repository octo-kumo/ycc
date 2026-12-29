// Builds test/data/audio/fixtures.bin: signals written as WAV by hand (every
// sample format audio.y reads) and as FLAC by the `flac` encoder (levels,
// block sizes, bit depths, channel counts, wasted bits), each followed by the
// 16-bit PCM it must decode to, computed here. Record: u8 name length, name,
// u32 rate, u8 channels, u32 file length, file, u32 pcm length, pcm.
//
// Runs from the repository root:
//   ./ycc run --gc=auto test/data/audio/make.y -- [DESTINATION]
// The optional destination defaults to test/data/audio/fixtures.bin.
// External dependencies: flac (the reference encoder).
import math;
import struct;
import yt from "../../../src/tools/ytest/yt.y";
import mt from "../../../src/tools/ytest/mt19937.y";
import { read_must, write_must, tool } from "../media.y";

const DEFAULT_OUT = "test/data/audio/fixtures.bin";

type AudioCase = { name: str, rate: long, ch: long, file: [byte], pcm: [long] };
type FlacCase = { name: str, ch: long, bits: long, rate: long, opts: [str] };

def rand_unit(r: mt.Mt) -> float {
    let a = mt.next32(r) >> 5;
    let b = mt.next32(r) >> 6;
    ((a as float) * 67108864.0 + (b as float)) / 9007199254740992.0
};

def signal(n: long, ch: long, amp: float, rng: mt.Mt) -> [long] {
    let out: [long] = [];
    let i = 0;
    while (i < n) {
        let c = 0;
        while (c < ch) {
            let rv = rand_unit(rng);
            let v = amp * (0.5 * math.sin((i as float) * 0.05 * ((c + 1) as float))
                + 0.3 * math.sin((i as float) * 0.31)
                + 0.1 * (rv - 0.5));
            out += v as long;
            c = c + 1;
        };
        i = i + 1;
    };
    out
};

// ── WAV writing by hand ─────────────────────────────────────────────────

def push_i16(out: [byte], v: long) -> void {
    out += (v & 255) as byte;
    out += ((v >> 8) & 255) as byte;
};

def push_i32(out: [byte], v: long) -> void {
    out += (v & 255) as byte;
    out += ((v >> 8) & 255) as byte;
    out += ((v >> 16) & 255) as byte;
    out += ((v >> 24) & 255) as byte;
};

def f32_bits(x: f32) -> long {
    let tmp: [f32; 1] = [x];
    let p: *u32 = ptr_from(ptr_addr(&tmp[0]));
    (*p) as long
};

def push_f32(out: [byte], v: float) -> void {
    let bits = f32_bits(v as f32);
    out += (bits & 255) as byte;
    out += ((bits >> 8) & 255) as byte;
    out += ((bits >> 16) & 255) as byte;
    out += ((bits >> 24) & 255) as byte;
};

def push_f64(out: [byte], v: float) -> void {
    let bits = math.fbits(v);
    let k = 0;
    while (k < 8) {
        out += ((bits >> (k * 8)) & 255) as byte;
        k = k + 1;
    };
};

def wav_header(rate: long, ch: long, bits: long, fmt: long, data_len: long) -> [byte] {
    let fm = struct.u16le(fmt)
    + struct.u16le(ch)
    + struct.u32le(rate)
    + struct.u32le(rate * ch * bits / 8)
    + struct.u16le(ch * bits / 8)
    + struct.u16le(bits);
    let body = bytes("WAVE")
    + bytes("fmt ") + struct.u32le(16) + fm
    + bytes("LIST") + struct.u32le(4) + bytes("INFO")
    + bytes("data") + struct.u32le(data_len);
    bytes("RIFF") + struct.u32le(body.length + data_len) + body
};

def wav_int(rate: long, ch: long, bits: long, samples: [long], fmt: long) -> [byte] {
    let data: [byte] = [];
    if (bits == 8) {
        foreach (v in samples) { data += ((v + 128) & 255) as byte; };
    } else if (bits == 16) {
        foreach (v in samples) { push_i16(data, v); };
    } else if (bits == 24) {
        foreach (v in samples) {
            let u = v & 0xffffff;
            data += (u & 255) as byte;
            data += ((u >> 8) & 255) as byte;
            data += ((u >> 16) & 255) as byte;
        };
    } else if (bits == 32) {
        foreach (v in samples) { push_i32(data, v); };
    };
    wav_header(rate, ch, bits, fmt, data.length) + data
};

def wav_float(rate: long, ch: long, bits: long, samples: [float], fmt: long) -> [byte] {
    let data: [byte] = [];
    if (bits == 32) {
        foreach (v in samples) { push_f32(data, v); };
    } else if (bits == 64) {
        foreach (v in samples) { push_f64(data, v); };
    };
    wav_header(rate, ch, bits, fmt, data.length) + data
};

def s16(v: long) -> long {
    if (v < -32768) { -32768 } else if (v > 32767) { 32767 } else { v }
};

def f32_pcm(v: float) -> long {
    let f: f32 = v as f32;
    let d: float = f;
    s16((d * 32768.0) as long)
};

def f64_pcm(v: float) -> long {
    s16((v * 32768.0) as long)
};

def flac_cases() -> [FlacCase] {
    [
        { name: "flac_l0", ch: 1, bits: 16, rate: 44100, opts: ["-0"] },
        { name: "flac_l5_stereo", ch: 2, bits: 16, rate: 44100, opts: ["-5"] },
        { name: "flac_l8", ch: 2, bits: 16, rate: 44100, opts: ["-8"] },
        { name: "flac_l8e", ch: 2, bits: 16, rate: 32000, opts: ["-8", "-e", "-p"] },
        { name: "flac_b256", ch: 2, bits: 16, rate: 44100, opts: ["-b", "256", "-5"] },
        { name: "flac_b4608", ch: 2, bits: 16, rate: 48000, opts: ["-b", "4608", "-6"] },
        { name: "flac_verbatim", ch: 2, bits: 16, rate: 44100, opts: ["-b", "16", "--lax", "-0", "-r", "0"] },
        { name: "flac_mono8", ch: 1, bits: 8, rate: 8000, opts: ["-5"] },
        { name: "flac_24", ch: 2, bits: 24, rate: 96000, opts: ["-5"] },
        { name: "flac_ms", ch: 2, bits: 16, rate: 44100, opts: ["-m", "-l", "12"] },
        { name: "flac_ind", ch: 2, bits: 16, rate: 44100, opts: ["-M", "-l", "0"] },
        { name: "flac_6ch", ch: 6, bits: 16, rate: 44100, opts: ["-5"] }
    ]
};

def generate(av: [str]) -> Result<long, str> {
    if (av.length > 1) { fail "usage: make.y [DESTINATION]"; };
    if (!yt.have("flac")) { fail "flac is required (the reference FLAC encoder)"; };
    let dest = if (av.length == 1) { av[0] } else { DEFAULT_OUT };
    if (dest == "") { fail "destination path is empty"; };
    let work = yt.tmp_dir("audio-make");
    let rng = mt.seeded(7n);
    let cases: [AudioCase] = [];
    let n = 3000;

    foreach (ch in [1, 2]) {
        let sig = signal(n, ch, 12000.0, rng);
        cases += {
            name: "wav16_" + (ch as str) + "ch", rate: 22050, ch: ch,
            file: wav_int(22050, ch, 16, sig, 1), pcm: sig
        };
        let sig8: [long] = [];
        foreach (v in sig) { sig8 += v >> 8; };
        let pcm8: [long] = [];
        foreach (v in sig8) { pcm8 += v << 8; };
        cases += {
            name: "wav8_" + (ch as str) + "ch", rate: 8000, ch: ch,
            file: wav_int(8000, ch, 8, sig8, 1), pcm: pcm8
        };
    };

    let sig24 = signal(n, 2, 8000000.0, rng);
    let pcm24: [long] = [];
    foreach (v in sig24) { pcm24 += v >> 8; };
    cases += { name: "wav24", rate: 48000, ch: 2, file: wav_int(48000, 2, 24, sig24, 1), pcm: pcm24 };

    let sig32 = signal(n, 2, 2000000000.0, rng);
    let pcm32: [long] = [];
    foreach (v in sig32) { pcm32 += v >> 16; };
    cases += { name: "wav32", rate: 44100, ch: 2, file: wav_int(44100, 2, 32, sig32, 1), pcm: pcm32 };

    let fsig = signal(n, 2, 30000.0, rng);
    let fvals: [float] = [];
    foreach (v in fsig) { fvals += (v as float) / 40000.0; };
    let f32pcm: [long] = [];
    foreach (v in fvals) { f32pcm += f32_pcm(v); };
    cases += { name: "wavf32", rate: 44100, ch: 2, file: wav_float(44100, 2, 32, fvals, 3), pcm: f32pcm };
    let f64pcm: [long] = [];
    foreach (v in fvals) { f64pcm += f64_pcm(v); };
    cases += { name: "wavf64", rate: 44100, ch: 2, file: wav_float(44100, 2, 64, fvals, 3), pcm: f64pcm };

    // FLAC
    foreach (fc in flac_cases()) {
        let amp = ((1 << (fc.bits - 1)) as float) * 0.6;
        let frames = if (fc.name.contains("b4608")) { n * 2 } else { n };
        let sig = signal(frames, fc.ch, amp, rng);
        if (fc.name == "flac_verbatim") {
            let vals: [long] = [];
            let count = n * fc.ch;
            let i = 0;
            while (i < count) {
                vals += mt.below(rng, 60001) - 30000;
                i = i + 1;
            };
            sig = vals;
        };
        if (fc.name == "flac_l8") {
            let vals: [long] = [];
            foreach (v in sig) { vals += v & ~7; };
            sig = vals;
        };
        let raw: [byte] = [];
        if (fc.bits == 8) {
            foreach (v in sig) { raw += (v & 255) as byte; };
        } else if (fc.bits == 16) {
            foreach (v in sig) { push_i16(raw, v); };
        } else {
            foreach (v in sig) {
                let u = v & 0xffffff;
                raw += (u & 255) as byte;
                raw += ((u >> 8) & 255) as byte;
                raw += ((u >> 16) & 255) as byte;
            };
        };
        let wp = work + "/" + fc.name + ".raw";
        let fp = work + "/" + fc.name + ".flac";
        let _ = try write_must(wp, raw);
        let args = ["flac", "-s", "-f", "--no-padding", "--force-raw-format", "--endian=little", "--sign=signed",
            "--channels=" + (fc.ch as str), "--bps=" + (fc.bits as str), "--sample-rate=" + (fc.rate as str)];
        args += fc.opts;
        args += ["-o", fp, wp];
        let _ = try tool(args);
        let file = try read_must(fp);
        let pcm: [long] = [];
        if (fc.bits == 8) {
            foreach (v in sig) { pcm += v << 8; };
        } else if (fc.bits == 16) {
            pcm = sig;
        } else {
            foreach (v in sig) { pcm += v >> 8; };
        };
        cases += { name: fc.name, rate: fc.rate, ch: fc.ch, file: file, pcm: pcm };
    };

    let buf: [byte] = [];
    foreach (c in cases) {
        let pb: [byte] = [];
        foreach (v in c.pcm) { push_i16(pb, s16(v)); };
        let nb = bytes(c.name);
        if (nb.length > 255) { fail "fixture name is too long: " + c.name; };
        buf += struct.u8(nb.length);
        buf += nb;
        buf += struct.u32le(c.rate);
        buf += struct.u8(c.ch);
        buf += struct.u32le(c.file.length);
        buf += c.file;
        buf += struct.u32le(pb.length);
        buf += pb;
    };
    let _ = try write_must(dest, buf);
    println(buf.length, " ", cases.length);
    buf.length
};

def run_cli(av: [str]) -> long {
    defer yt.cleanup();
    match generate(av) {
        Ok<long> _ => 0,
        Err<str> e => {
            eprintln("audio make: " + e.error);
            1
        }
    }
};

exit(run_cli(argv()[1:]));
