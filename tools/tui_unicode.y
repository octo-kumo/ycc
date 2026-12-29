// tui_unicode.y -- regenerate the terminal property ranges using ICU 77 (Unicode 16).
//
// usage: ./ycc run --gc=auto tools/tui_unicode.y -- [OUT]
//
// OUT defaults to src/y/std/tui.unicode. Each entry is a five-byte range:
// three little-endian bytes of the starting code point and two flags bytes
// (grapheme cluster break, Indic conjunct break, extended pictographic, wide).
// Requires libicuuc.so.77 (Linux x86-64).
import dl from "../src/y/std/ui/ui_dl.y";
import fs;

def fail(msg: str) -> void {
    eprintln("tui_unicode: ", msg);
    exit(1);
};

let args = argv();
if len(args) > 2 {
    eprintln("usage: tui_unicode.y [OUT]");
    exit(2);
}
let out_path = if len(args) == 2 { args[1] } else { "src/y/std/tui.unicode" };

if !dl.ready() {
    fail("cannot load Linux shared libraries for ICU 77");
}
let prop = dl.sym("libicuuc.so.77", "u_getIntPropertyValue_77");
if prop == 0 {
    fail("libicuuc.so.77 lacks u_getIntPropertyValue_77");
}

let ranges: [byte] = [];
let last = -1;
for cp in 0..0x110000 {
    let gcb = dl.call2(prop, cp, 0x1012);
    let incb = dl.call2(prop, cp, 0x101A);
    let pict = dl.call2(prop, cp, 64);
    let eaw = dl.call2(prop, cp, 0x1004);
    let wide = if eaw == 3 || eaw == 5 { 1 }
    else if dl.call2(prop, cp, 58) != 0 { 1 } else { 0 };
    let flags = gcb | (incb << 5) | (pict << 7) | (wide << 8);
    if flags != last {
        ranges += (cp & 255) as byte;
        ranges += ((cp >> 8) & 255) as byte;
        ranges += ((cp >> 16) & 255) as byte;
        ranges += (flags & 255) as byte;
        ranges += ((flags >> 8) & 255) as byte;
        last = flags;
    };
};

if out_path == "-" {
    if let { error: e } = fs.stdout().write_all(ranges) {
        fail("cannot write stdout: " + e.operation + " (" + (e.code as str) + ")");
    };
} else if let { error: e } = fs.write(out_path, ranges) {
    fail("cannot write " + out_path + ": " + e.operation + " (" + (e.code as str) + ")");
};
