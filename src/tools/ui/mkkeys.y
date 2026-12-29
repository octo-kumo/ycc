// mkkeys.y -- generate the X11 key symbol table used by std.ui.
//
// usage: ./ycc run --gc=auto src/tools/ui/mkkeys.y -- KEYSYMDEF.H OUT
//
// OUT is sorted pairs of 16-bit little-endian numbers, key then character.
// Keys under 0x8000 are the symbols whose Unicode mapping is not the same as
// the key code in keysymdef.h. Keys from 0x8000 are dead-key compositions:
// 0x8000 | accent << 8 | letter, where letter is the ASCII letter or a space
// for the accent alone. The compositions use ICU 77's Unicode 16 NFC
// normalizer (libicuuc.so.77, Linux x86-64).
import dl from "../../../src/y/std/ui/ui_dl.y";
import fs;
import std.regex;

def rd32(addr: long) -> long {
    let p: *u32 = ptr_from(addr);
    *p as long
};

def hex_value(s: str) -> long {
    let v = 0;
    for i in 0..len(s) {
        let c = s[i] as long;
        let d = if c >= 48 && c <= 57 { c - 48 }
        else if c >= 97 && c <= 102 { c - 87 }
        else { c - 55 };
        v = v * 16 + d;
    };
    v
};

let args = argv();
if len(args) != 3 {
    eprintln("usage: mkkeys.y KEYSYMDEF.H OUT");
    exit(2);
}
let keysymdef = args[1];
let out_path = args[2];

let { value: text } = fs.read_text(keysymdef)
else { eprintln("mkkeys: cannot read ", keysymdef); exit(1) };

let pattern = "#define XK_\\w+\\s+0x([0-9a-f]+)\\s*/\\*[ (<]*U\\+([0-9A-F]{4})\\b";
let { value: re } = regex.compile(pattern)
else { eprintln("mkkeys: internal regex failed to compile"); exit(1) };

let table: { long => long } = {};
for line in text.lines() {
    if let some(m) = re.match(line) {
        if let some(kstr) = m.group(1) {
            if let some(cstr) = m.group(2) {
                let key = hex_value(kstr);
                if key > 0x100 && key < 0x8000 && !table.has(key) {
                    table[key] = hex_value(cstr);
                };
            };
        };
    };
};

if !dl.ready() {
    eprintln("mkkeys: cannot load Linux shared libraries for ICU 77");
    exit(1);
}
let get_nfc = dl.sym("libicuuc.so.77", "unorm2_getNFCInstance_77");
let normalize = dl.sym("libicuuc.so.77", "unorm2_normalize_77");
if get_nfc == 0 || normalize == 0 {
    eprintln("mkkeys: libicuuc.so.77 lacks the Unicode 16 NFC normalizer");
    exit(1);
}
let init_err: [long; 1] = [0; 1];
let nfc = dl.call1(get_nfc, ptr_addr(&init_err[0]));
if nfc == 0 || rd32(ptr_addr(&init_err[0])) != 0 {
    eprintln("mkkeys: cannot initialize the ICU NFC normalizer");
    exit(1);
}

// dead_grave 0xfe50 and those after it: the combining mark, and the accent alone.
let marks: [long] = [0x300, 0x301, 0x302, 0x303, 0x304, 0x306, 0x307,
    0x308, 0x30a, 0x30b, 0x30c, 0x327, 0x328];
let alone: [long] = [0x60, 0xb4, 0x5e, 0x7e, 0xaf, 0x2d8, 0x2d9,
    0xa8, 0xb0, 0x2dd, 0x2c7, 0xb8, 0x2db];

for i in 0..len(marks) {
    let base = 0x8000 | (i << 8);
    table[base | 32] = alone[i];
    for j in 0..52 {
        let c = if j < 26 { 97 + j } else { 65 + j - 26 };
        let src: [u16; 2] = [0; 2];
        let dst: [u16; 8] = [0; 8];
        let ec: [long; 1] = [0; 1];
        src[0] = c as u16;
        src[1] = marks[i] as u16;
        let a: [long; 6] = [0; 6];
        a[0] = nfc;
        a[1] = ptr_addr(&src[0]);
        a[2] = 2;
        a[3] = ptr_addr(&dst[0]);
        a[4] = len(dst);
        a[5] = ptr_addr(&ec[0]);
        let n = dl.call(normalize, &a[0], 6);
        if rd32(ptr_addr(&ec[0])) != 0 {
            eprintln("mkkeys: ICU NFC normalization failed");
            exit(1);
        };
        if n == 1 {
            table[base | c] = dst[0] as long;
        };
    };
};

let ks: [long] = keys(table);
ks.sort((a, b) => a < b ? -1 : a > b ? 1 : 0);
let out: [byte] = [];
for k in ks {
    let v = table[k] ?? 0;
    out += (k & 255) as byte;
    out += ((k >> 8) & 255) as byte;
    out += (v & 255) as byte;
    out += ((v >> 8) & 255) as byte;
};

if let { error: e } = fs.write(out_path, out) {
    eprintln("mkkeys: cannot write ", out_path, ": ", e.operation, " (", e.code as str, ")");
    exit(1);
};
println(table.length, " entries");
