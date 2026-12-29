// Builds test/data/img/fixtures.bin: one pattern, written by ImageMagick in
// every format and variant img.y reads, each followed by the RGBA ImageMagick
// itself decodes it to (the reference). Record: u8 name length, name, u8 tol
// (largest per-channel difference the Y decoder may show: 0 except JPEG),
// u32 w, u32 h, u32 file length, file, w*h*4 reference bytes.
//
// Runs from the repository root:
//   ./ycc run --gc=auto test/data/img/make.y -- [DESTINATION]
// The optional destination defaults to test/data/img/fixtures.bin.
// External dependencies: magick and identify (ImageMagick 7).
import struct;
import yt from "../../../src/tools/ytest/yt.y";
import { read_must, write_must, tool } from "../media.y";

const DEFAULT_OUT = "test/data/img/fixtures.bin";

type ImgCase = { name: str, tol: long, path: str };

def add_case(cases: [ImgCase], work: str, name: str, tol: long, src: str, opts: [str], ext: str) -> Result<long, str> {
    let path = work + "/" + name + "." + ext;
    let argv = ["magick", src] + opts;
    if (ext == "png") { argv += ["-define", "png:exclude-chunks=date,time"]; };
    argv += [path];
    let _ = try tool(argv);
    cases += { name: name, tol: tol, path: path };
    0
};

def topdown_bmp(work: str, cases: [ImgCase]) -> Result<long, str> {
    let b = try read_must(work + "/bmp24.bmp");
    if (b.length < 54) { fail "bmp24.bmp is too short"; };
    let w = struct.get_i32le(b, 18);
    let h = struct.get_i32le(b, 22);
    let off = struct.get_u32le(b, 10);
    if (w <= 0 || h <= 0) { fail "bmp24.bmp has invalid dimensions"; };
    let rb = (w * 24 + 31) / 32 * 4;
    if (off < 0 || off + rb * h > b.length) { fail "bmp24.bmp has truncated pixels"; };
    let out: [byte] = [];
    out += b[0:22];
    out += struct.i32le(-h);
    out += b[26:off];
    let i = h - 1;
    while (i >= 0) {
        out += b[off + i * rb:off + (i + 1) * rb];
        i = i - 1;
    };
    out += b[off + rb * h:];
    let path = work + "/bmp24_topdown.bmp";
    let _ = try write_must(path, out);
    cases += { name: "bmp24_topdown", tol: 0, path: path };
    0
};

def generate(av: [str]) -> Result<long, str> {
    if (av.length > 1) { fail "usage: make.y [DESTINATION]"; };
    if (!yt.have("magick")) { fail "magick is required (ImageMagick 7)"; };
    if (!yt.have("identify")) { fail "identify is required (ImageMagick 7)"; };
    let dest = if (av.length == 1) { av[0] } else { DEFAULT_OUT };
    if (dest == "") { fail "destination path is empty"; };
    let work = yt.tmp_dir("img-make");
    let pat = work + "/pat.png";
    let rose = work + "/rose.png";
    let gray = work + "/rosegray.png";

    // a gradient with alpha, and a busy picture for JPEG
    let _ = try tool(["magick", "-size", "31x17", "gradient:red-blue", "(", "-size", "31x17", "gradient:white-black", "-rotate", "90", "-resize", "31x17!", ")", "-compose", "CopyOpacity", "-composite", "-define", "png:exclude-chunks=date,time", pat]);
    let _ = try tool(["magick", "rose:", "-crop", "67x45+0+0", "+repage", "-define", "png:exclude-chunks=date,time", rose]);
    let _ = try tool(["magick", "rose:", "-crop", "40x30+5+5", "+repage", "-colorspace", "Gray", "-define", "png:exclude-chunks=date,time", gray]);

    let cases: [ImgCase] = [];

    let cts = [6, 6, 2, 2, 4, 0, 0];
    let depths = [8, 16, 8, 16, 8, 8, 16];
    let ci = 0;
    while (ci < cts.length) {
        let ct = cts[ci];
        let depth = depths[ci];
        let opts: [str] = [];
        if (ct == 4) { opts = ["-colorspace", "Gray"]; }
        else if (ct == 0) { opts = ["-alpha", "off", "-colorspace", "Gray"]; }
        else if (ct == 2) { opts = ["-alpha", "off"]; };
        opts += ["-define", "png:color-type=" + (ct as str), "-define", "png:bit-depth=" + (depth as str)];
        let _ = try add_case(cases, work, "png_t" + (ct as str) + "_d" + (depth as str), 0, pat, opts, "png");
        ci = ci + 1;
    };
    foreach (depth in [1, 2, 4]) {
        let _ = try add_case(cases, work, "png_gray" + (depth as str), 0, gray,
            ["-alpha", "off", "-colorspace", "Gray", "-depth", depth as str,
            "-define", "png:color-type=0", "-define", "png:bit-depth=" + (depth as str)], "png");
    };
    let _ = try add_case(cases, work, "png_pal8", 0, rose, ["-colors", "200", "-define", "png:color-type=3"], "png");
    let _ = try add_case(cases, work, "png_pal4", 0, rose, ["-colors", "16", "-define", "png:color-type=3", "-define", "png:bit-depth=4"], "png");
    let _ = try add_case(cases, work, "png_pal_trns", 0, pat, ["-colors", "32", "-define", "png:color-type=3"], "png");
    let _ = try add_case(cases, work, "png_interlaced", 0, rose, ["-interlace", "PNG"], "png");
    let _ = try add_case(cases, work, "png_interlaced_rgba", 0, pat, ["-interlace", "PNG", "-define", "png:color-type=6"], "png");
    let _ = try add_case(cases, work, "png_big", 0, rose, ["-resize", "300x200!"], "png");
    let _ = try add_case(cases, work, "bmp24", 0, rose, ["-define", "bmp:format=bmp3"], "bmp");
    let _ = try add_case(cases, work, "bmp32", 0, pat, ["-define", "bmp:format=bmp4"], "bmp");
    let _ = try add_case(cases, work, "bmp8", 0, rose, ["-colors", "256", "-type", "palette"], "bmp");
    let _ = try add_case(cases, work, "bmp4", 0, rose, ["-colors", "16", "-type", "palette", "-depth", "4"], "bmp");
    let _ = try add_case(cases, work, "bmp1", 0, gray, ["-monochrome"], "bmp");
    let _ = try add_case(cases, work, "ppm_raw", 0, rose, ["-depth", "8"], "ppm");
    let _ = try add_case(cases, work, "ppm_plain", 0, rose, ["-compress", "none", "-depth", "8"], "ppm");
    let _ = try add_case(cases, work, "ppm_16", 0, rose, ["-depth", "16"], "ppm");
    let _ = try add_case(cases, work, "pgm_raw", 0, gray, ["-depth", "8"], "pgm");
    let _ = try add_case(cases, work, "pgm_plain", 0, gray, ["-compress", "none"], "pgm");
    let _ = try add_case(cases, work, "pbm_raw", 0, gray, ["-monochrome"], "pbm");
    let _ = try add_case(cases, work, "pbm_plain", 0, gray, ["-monochrome", "-compress", "none"], "pbm");
    let _ = try add_case(cases, work, "gif", 0, rose, ["-colors", "128"], "gif");
    let _ = try add_case(cases, work, "gif_interlaced", 0, rose, ["-colors", "64", "-interlace", "GIF"], "gif");
    let _ = try add_case(cases, work, "gif_transparent", 0, pat, ["-colors", "16"], "gif");
    let _ = try add_case(cases, work, "gif_2color", 0, gray, ["-monochrome"], "gif");
    let _ = try add_case(cases, work, "jpeg_444", 3, rose, ["-sampling-factor", "1x1", "-quality", "85"], "jpg");
    let _ = try add_case(cases, work, "jpeg_420", 3, rose, ["-sampling-factor", "2x2", "-quality", "75"], "jpg");
    let _ = try add_case(cases, work, "jpeg_422", 3, rose, ["-sampling-factor", "2x1", "-quality", "90"], "jpg");
    let _ = try add_case(cases, work, "jpeg_gray", 3, gray, ["-colorspace", "Gray", "-quality", "80"], "jpg");
    let _ = try add_case(cases, work, "jpeg_prog_420", 3, rose, ["-interlace", "JPEG", "-sampling-factor", "2x2", "-quality", "80"], "jpg");
    let _ = try add_case(cases, work, "jpeg_prog_444", 3, rose, ["-interlace", "JPEG", "-sampling-factor", "1x1", "-quality", "60"], "jpg");
    let _ = try add_case(cases, work, "jpeg_restart", 3, rose, ["-define", "jpeg:restart-interval=3", "-sampling-factor", "2x2", "-quality", "70"], "jpg");
    let _ = try add_case(cases, work, "jpeg_lowq", 3, rose, ["-quality", "10"], "jpg");

    // a top-down BMP: negate the height and reverse the rows of a 24-bit one
    let _ = try topdown_bmp(work, cases);

    let buf: [byte] = [];
    let ref_path = work + "/ref.rgba";
    foreach (c in cases) {
        let ir = try tool(["identify", "-format", "%w %h", c.path + "[0]"]);
        let words = yt.words(ir.out);
        if (words.length != 2) { fail "identify returned '" + yt.clip(ir.out, 80) + "' for " + c.name; };
        let wopt = words[0] to long;
        let hopt = words[1] to long;
        if (wopt == none || hopt == none) { fail "identify returned invalid dimensions for " + c.name; };
        let w = wopt!;
        let h = hopt!;
        if (w < 0 || h < 0) { fail "negative dimensions for " + c.name; };
        let data = try read_must(c.path);
        let cc = yt.cmd(["magick", c.path + "[0]", "-depth", "8", "rgba:-"]);
        cc.timeout = 120;
        cc.out = ref_path;
        let rr = yt.run(cc);
        if (rr.timed_out) { fail "magick reference decode timed out for " + c.name; };
        if (rr.code != 0) {
            fail "magick reference decode failed for " + c.name + " (" + rr.code as str + "): " + yt.clip(rr.err.trim(), 200);
        };
        let ref = try read_must(ref_path);
        let want = w * h * 4;
        if (ref.length != want) {
            fail "reference for " + c.name + " is " + (ref.length as str) + " bytes, expected " + (want as str);
        };
        let nb = bytes(c.name);
        if (nb.length > 255) { fail "fixture name is too long: " + c.name; };
        if (c.tol < 0 || c.tol > 255) { fail "tolerance out of range for " + c.name; };
        buf += struct.u8(nb.length);
        buf += nb;
        buf += struct.u8(c.tol);
        buf += struct.u32le(w);
        buf += struct.u32le(h);
        buf += struct.u32le(data.length);
        buf += data;
        buf += ref;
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
            eprintln("img make: " + e.error);
            1
        }
    }
};

exit(run_cli(argv()[1:]));
