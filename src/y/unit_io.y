// Type and IR encodings, package objects and standard library pack framing.

import codec from "./type_codec.y";
import unitwire from "./unit_codec.y";
import pkg from "./pkg.y";

// tcode's and tdecode's recursive aliases (trefs) being spelled out and
// read back, and the count behind the unit ids tdecode gives them.
let tcode_refs: [str] = [];
let tdec_encs: [str] = [];
let tdec_refs: [TRef] = [];
let tdec_n = 0;

type DflCode = { name: str, params: [str], vals: [str] };

// A unit's bodies as the pack carries them: the items (pack_body), one
// blob each.
def pack_bodies(u: Unit) -> [str] {
    let out: [str] = [];
    for b in 0..len(u.bodies) {
        out += pack_body(u, b);
    };
    out
};

// ── the std pack and package objects ──────────────────────────────────

def pack_version() -> str {
    "ycc-std-pack 16\n"
};

def pack_put(out: [str], s: str) -> [str] {
    out += len(s) as str;
    out += ":";
    out += s;
    out
};

def pack_strs(out: [str], xs: [str]) -> [str] {
    out = pack_put(out, len(xs) as str);
    xs.foreach((e) => {
        out = pack_put(out, e);
    });
    out
};

// A list of lists (a unit's bodies' raw lines): each item a count and its
// own items, so a reader walks one body's lines without another's.
def pack_strss(out: [str], xss: [[str]]) -> [str] {
    out = pack_put(out, len(xss) as str);
    xss.foreach((e) => {
        out = pack_strs(out, e);
    });
    out
};

// ── a body's ITEMS, as a pack or an object carries them ──────────────────
def pack_word(out: [str], v: long) -> [str] {
    if (v >= 0 && v < 126) {
        out += chr(v);
    } else if (v < 0 && v > -65536) {
        let u = 65536 + v;
        out += chr(127);
        out += chr(u & 255);
        out += chr((u >> 8) & 255);
    } else if (v >= 0 && v <= 65535) {
        // v >= 0 matters: without it every value below -65535 landed here (it is
        // <= 65535 too), was written as two bytes, and read back as a small
        // POSITIVE number -- a silent corruption of every large negative
        // immediate. A packed crypto unit is what finally exercised it.
        out += chr(126);
        out += chr(v & 255);
        out += chr((v >> 8) & 255);
    } else {
        out += chr(255);
        let sh = 0;
        for i in 0..8 {
            out += chr((v >> sh) & 255);
            sh += 8;
        };
    };
    out
};

def pack_lbl(out: [str], id: long) -> [str] {
    if (id < 0) {
        out += chr(0);
    } else {
        let nm = lname(id);
        out += chr(1);
        out = pack_word(out, len(nm));
        out += nm;
    };
    out
};

// One body as the pack carries it: the items above, item by item.
def pack_body(u: Unit, b: long) -> str {
    pack_ir(u.bodies[b])
};

// Wire layouts come from the operand schema; unused IR fields remain zero.
def pack_ir(ir: [long]) -> str {
    let out: [str] = [];
    let at = 0;
    while (at < len(ir)) {
        let f = ir[at];
        out += chr(f & 255);
        let wire = insn.ir_layout(f);
        for w in 0..len(wire) {
            let v = ir[at + 1 + w];
            out = wire[w] == 'l' ? pack_lbl(out, v) : pack_word(out, v);
        };
        at += insn.IR_W;
    };
    join(out, "")
};

type IrCursor = { data: [byte], at: long };

def ir_read(cur: IrCursor, label: bool) -> long {
    let at = cur.at;
    cur.at += label ? lbl_w(cur.data, at) : word_w(cur.data, at);
    label ? unpack_lbl(cur.data, at) : unpack_word(cur.data, at)
};

// Decode kept bodies only; the cursor owns the byte position for both field kinds.
def unpack_body(blob: str) -> [long] {
    let cur: IrCursor = { data: bytes(blob), at: 0 };
    let ir: [long] = [];
    while (cur.at < len(cur.data)) {
        let f = cur.data[cur.at];
        cur.at++;
        ir += f;
        let wire = insn.ir_layout(f);
        for w in 0..insn.IR_W - 1 {
            ir += w < len(wire) ? ir_read(cur, wire[w] == 'l') : 0;
        };
    };
    ir
};

// How many bytes the word at `at` takes: its tag byte says (see pack_word).
def word_w(b: [byte], at: long) -> long {
    let t = b[at];
    if (t < 126) { 1 } else if (t == 255) { 9 } else { 3 }
};

def unpack_word(b: [byte], at: long) -> long {
    let t = b[at];
    let v = 0;
    if (t < 126) {
        v = t;
    } else if (t == 255) {
        let sh = 0;
        for i in 0..8 {
            v += b[at + 1 + i] * (1 << sh);
            sh += 8;
        };
    } else {
        v = b[at + 1] + b[at + 2] * 256;
        if (t == 127) { v -= 65536; };
    };
    v
};

// A label field: none (tag 0) or a name -- an id of this run, interned as the
// text path interned `call y_alloc`'s operand.
def unpack_lbl(b: [byte], at: long) -> long {
    if (b[at] == 0) {
        -1
    } else {
        lbl_new(from_bytes(b[at + 1 + word_w(b, at + 1):at + 1 + word_w(b, at + 1) + (unpack_word(b, at + 1))]))
    }
};

// How many bytes the label field at `at` takes.
def lbl_w(b: [byte], at: long) -> long {
    if (b[at] == 0) { 1 } else { 1 + word_w(b, at + 1) + unpack_word(b, at + 1) }
};

def blob_refs(blob: str) -> [str] {
    let b = bytes(blob);
    let out: [str] = [];
    let at = 0;
    while (at < len(b)) {
        let f = b[at];
        at++;
        let wire = insn.ir_layout(f);
        for w in 0..len(wire) {
            if (wire[w] == 'l') {
                at = blob_ref(blob, b, at, out, f != insn.IR_LABEL);
            } else {
                at += word_w(b, at);
            };
        };
    };
    out
};

// The label field at `at` of a packed body (b is blob's bytes): its name
// appended to out when it has one and `keep`, sliced once out of the blob; the
// position after the field.
def blob_ref(blob: str, b: [byte], at: long, out: [str], keep: bool) -> long {
    if (b[at] == 0) { at + 1 } else {
        let s = at + 1 + word_w(b, at + 1);
        let e = s + unpack_word(b, at + 1);
        if (keep && e > s) { out += blob[s:e]; };
        e
    }
};

// A type as text (for a pack or an object): a letter per kind, then its
// parts -- names as netstrings, lists as a count and their items. Unlike
// types.tstr it spells every type a unit may export (none, unknown and
// the like too) and reads back exactly (tdecode).
def tcode(t: Type) -> str {
    tcode_refs = [];
    let out: [str] = [];
    out = tcode_go(out, t);
    join(out, "")
};

def tcode_go(out: [str], t: Type) -> [str] {
    let k: long = t.k;
    // A declaration identity is interface metadata, not a layout or a
    // runtime type tag. Recursive references carry it on the unfolded type.
    if (k != K.tref) {
        let identity = types.type_identity(t);
        if (identity != "") { out += "A"; out = pack_put(out, identity); };
    };
    if (tcode_simple(out, t)) { out }
    else if (k == K.tref) {
        let ref = t as TRef;
        // a recursive alias: spelled out where it is met first, "q" and
        // its unit id inside (tcode_refs: the trefs being spelled out)
        let tmp: str = ref.tmp;
        if (name_in(tcode_refs, tmp)) {
            out += "q";
            pack_put(out, tmp)
        } else {
            out += "Q";
            out = pack_put(out, ref.name);
            out = pack_put(out, tmp);
            tcode_refs += tmp;
            out = tcode_go(out, ref.to);
            tcode_refs.remove(len(tcode_refs) - 1);
            out
        }
    }
    else if (k == K.trec) {
        let rec = t as TRec;
        out += "R";
        let fs: [Field] = rec.fields;
        out = pack_put(out, len(fs) as str);
        for i in 0..len(fs) {
            let f = fs[i];
            // an optional field is `name?` (tdecode_go)
            let fname: str = f.name;
            if (f.opt) { fname += "?"; };
            if let some(init) = f.init { fname += "=" + init }
            out = pack_put(out, fname);
            out = tcode_go(out, f.typ);
        };
        out
    }
    else if (k == K.tpack) {
        // K, the backing bytes, the field count, then each field: its name and
        // its type (a bitmap's field: its width in bits)
        let pk = t as TPack;
        out += "K";
        out = pack_put(out, pk.bk as str);
        let pfs: [Field] = pk.fields;
        out = pack_put(out, len(pfs) as str);
        for i in 0..len(pfs) {
            let pf = pfs[i];
            let pfname: str = pf.name;
            out = pack_put(out, pfname);
            if (pk.bk > 0) {
                let pw = pf.typ as TInt;
                out = pack_put(out, pw.w as str);
            } else {
                out = tcode_go(out, pf.typ);
            };
        };
        out
    }
    else {
        eprint("ycc: internal error: no code for type kind " + ktag(k) + "\n");
        exit(1);
        out
    }
};

def tcode_list(out: [str], ts: [Type]) -> [str] {
    out = pack_put(out, len(ts) as str);
    ts.foreach((e) => {
        out = tcode_go(out, e);
    });
    out
};

def tdecode(s: str) -> Type {
    tdecode_go({ s: s, p: 0 })
};

def tdecode_special(cur: Cursor, c: str) -> Type {
    if (c == "A") {
        let name = pack_get(cur);
        let t = tdecode_go(cur);
        types.note_identity(t, name, 0);
        return t;
    };
    if (c == "Q") {
        // a tref (tcode): a fresh unit id, `to` read with the "q"s inside
        // it pointing back at it (tdec_encs/tdec_refs)
        let name = pack_get(cur);
        let enc = pack_get(cur);
        tdec_n++;
        let tref: TRef = { k: K.tref, name: name, tmp: "~" + tdec_n as str, to: type_node({ k: K.tnone }) };
        tdec_encs += enc;
        tdec_refs += tref;
        tref.to = tdecode_go(cur);
        tdec_encs.remove(len(tdec_encs) - 1);
        tdec_refs.remove(len(tdec_refs) - 1);
        normtype(tref)
    }
    else if (c == "q") {
        let enc = pack_get(cur);
        let i = len(tdec_encs) - 1;
        while (i > 0 && tdec_encs[i] != enc) { i = i - 1; };
        normtype(tdec_refs[i])
    }
    else if (c == "K") {
        let pbk = pack_num(cur);
        let pfields: [Field] = [];
        for i in 0..pack_num(cur) {
            let pfname = pack_get(cur);
            if (pbk > 0) {
                let bw: TInt = { k: K.tint, w: pack_num(cur), sg: false, be: false };
                let bt: Type = bw;
                pfields += { name: pfname, opt: false, typ: bt };
            } else {
                pfields += { name: pfname, opt: false, typ: tdecode_go(cur) };
            };
        };
        let pk: TPack = { k: K.tpack, fields: pfields, bk: pbk };
        let pr: Type = pk;
        pr
    }
    else {
        let fields: [Field] = [];
        for i in 0..pack_num(cur) {
            let fname = pack_get(cur);
            // `name?`: an optional field (tcode_go)
            let init: str? = none;
            let eq = index_of(fname, "=");
            if eq > 0 { init = some(fname[eq + 1:]); fname = fname[:eq] }
            let fopt = len(fname) > 0 && fname[len(fname) - 1] == '?';
            if (fopt) { fname = fname[0:len(fname) - 1]; };
            fields += { name: fname, opt: fopt, typ: tdecode_go(cur), init };
        };
        normtype({ k: K.trec, fields: fields })
    }
};

def tdecode_list(cur: Cursor) -> [Type] {
    let out: [Type] = [];
    for i in 0..pack_num(cur) {
        out += tdecode_go(cur);
    };
    out
};

def pack_exports(out: [str], xs: [Sym]) -> [str] {
    out = pack_put(out, len(xs) as str);
    foreach (x in xs) {
        out = pack_put(out, x.name);
        out = pack_put(out, x.label);
        out = pack_put(out, tcode(x.typ));
    };
    out
};

def pack_get_exports(cur: Cursor, bound: bool) -> [Sym] {
    let xs: [Sym] = [];
    for i in 0..pack_num(cur) {
        let name = pack_get(cur);
        let label = pack_get(cur);
        let tc = pack_get(cur);
        xs += { name: name, label: label, typ: bound ? tdecode(tc) : normtype({ k: K.tnone }) };
    };
    xs
};

def pack_defaults(out: [str], ds: [DflCode]) -> [str] {
    out = pack_put(out, len(ds) as str);
    foreach (d in ds) {
        out = pack_put(out, d.name);
        out = pack_strs(out, d.params);
        out = pack_strs(out, d.vals);
    };
    out
};

def pack_get_defaults(cur: Cursor) -> [DflCode] {
    let ds: [DflCode] = [];
    for i in 0..pack_num(cur) { ds += { name: pack_get(cur), params: pack_get_strs(cur), vals: pack_get_strs(cur) }; };
    ds
};

// A polymorphic std definition is compiled in the consuming unit. Store
// its lexical tokens, not source text or a fixed list of instantiations.
def std_generic_names() -> [str] { ["sort", "collections", "sync", "par", "ffi", "test"] };

def std_generic_pack(name: str) -> str {
    let ts = lexer.tokenize(std_unit_src(name + ".generic"));
    let out: [str] = [];
    out = pack_put(out, len(ts) as str);
    foreach (t in ts) {
        // Generic bodies are relocated to their use site. Keep statement
        // boundaries independently of their diagnostic coordinates.
        out = pack_put(out, t.t as str);
        out = pack_put(out, t.newline ? "1" : "0");
        out = pack_put(out, t.v);
    };
    join(out, "")
};

// Entry `name` of the pack, or "" when the pack is another version's or
// lacks it.
def pack_entry(pack: str, name: str) -> str {
    let ver = pack_version();
    if pack.starts_with(ver) {
        let cur = { s: pack, p: len(ver) };
        let count = pack_num(cur);
        for i in 0..count {
            let nm = pack_get(cur);
            let size = pack_len(cur);
            if nm == name { return pack_plain(pack[cur.p:cur.p + size]) }
            cur.p += size
        }
    }
    ""
}

def std_generic_data(name: str, pack: str) -> str {
    let packed = pack_entry(pack, "generic." + name);
    if packed != "" { packed } else { std_generic_pack(name) }
}

def std_generic_digest(snames: [str], pack: str) -> str {
    let out = "";
    for name in std_generic_names() {
        if name in snames { out += name + "=" + asm.hash_str(std_generic_data(name, pack)) as str }
    }
    out
}

def std_pack(units: [Unit]) -> str {
    let out: [str] = [];
    out += pack_version();
    let sets = arch_set_names();
    let us = std_pack_variants(units);
    let templates = std_generic_names();
    let assets: [str] = [];
    for name in web_asset_names() { assets += "web/" + name; }
    for name in macos_asset_names() { assets += "c/" + name; }
    out = pack_put(out, (len(us) + len(templates) + len(sets) + len(assets)) as str);
    us.foreach((u) => {
        out = pack_put(out, u.name);
        out = pack_put(out, pack_store(pack_unit_fields(u)));
    });
    foreach (name in templates) {
        out = pack_put(out, "generic." + name);
        out = pack_put(out, pack_store(std_generic_pack(name)));
    };
    let linux = arch_blocks(arch_lines_of("linux"));
    let whole: [PBlk] = [];
    sets.foreach((w) => {
        out = pack_put(out, "arch." + w);
        if (w == "linux") {
            out = pack_put(out, pack_store(arch_pack_set(check_os_call_names(linux, w), whole)));
        } else if (("arch." + w) in arch_delta_names()) {
            out = pack_put(out, pack_store(arch_pack_set(check_os_call_names(arch_blocks(arch_lines_of(w)), w), linux)));
        } else {
            out = pack_put(out, pack_store(arch_pack_set(arch_blocks(arch_lines_of(w)), whole)));
        };
    });
    foreach (name in assets) {
        let text = (match (fs.read_text("src/" + name)) { { value: v } => some(v), { error: _ } => none });
        if (text == none) { eprint("error: cannot read src/" + name + " for the std pack\n"); exit(1); };
        out = pack_put(out, name);
        out = pack_put(out, pack_store(unwrap(text)));
    };
    join(out, "")
};

// The preludes the pack writes as differences from the Linux one. The writer
// (std_pack) and the reader (arch_unpack) must agree on this list.
def arch_delta_names() -> [str] { ["arch.win", "arch.web", "arch.kernel", "arch.macos"] };

def macos_asset_names() -> [str] {
    ["ui_macos.m", "ui_macos_arm64.s", "ui_macos.mk"]
};

// The web host's files (src/web): the page a site is written from and the
// modules that run it. The pack carries each as "web/NAME", so an installed
// compiler builds for the web without its sources.
def web_asset_names() -> [str] {
    ["abi.js", "audio.js", "browser.js", "bytes.js", "core.js", "gui.js", "memfs.js", "page.css",
        "page.html", "page.js", "sched.js", "store.js", "tty.js", "vfs.js", "web.js", "yhost.js"]
};

// Every arch block set the pack carries (arch_set).
def arch_set_names() -> [str] {
    ["linux", "win", "web", "kernel", "macos", "wselftest", "threads", "wthreads", "math", "regions", "own", "ffi"]
};

// A block set's fields: the count, then per block a tag and the block. Tag
// "b": the block -- its name, whether it falls through, its references, its
// items and the raw lines their IR_TEXT items index. Tag "r": block N of
// `base` (the Linux prelude, for the Windows one), given by N alone.
def arch_pack_set(blks: [PBlk], base: [PBlk]) -> str {
    let bkeys: [str] = [];
    base.foreach((e) => {
        let bb: PBlk = e;
        bkeys += arch_block_key(bb);
    });
    let out: [str] = [];
    out = pack_put(out, len(blks) as str);
    blks.foreach((e) => {
        let bk: PBlk = e;
        let key = arch_block_key(bk);
        let at = -1;
        let i = 0;
        while (at < 0 && i < len(bkeys)) {
            if (bkeys[i] == key) { at = i; };
            i++;
        };
        if (at >= 0) {
            out = pack_put(out, "r");
            out = pack_put(out, at as str);
        } else {
            out = pack_put(out, "b");
            out = pack_put(out, bk.name);
            out = pack_put(out, bk.falls ? "1" : "0");
            out = pack_strs(out, bk.refs);
            out = pack_put(out, arch_block_items(bk));
            out = pack_strs(out, bk.txt);
        };
    });
    join(out, "")
};

// A block's items as the pack carries them, whether it holds them decoded or
// still packed.
def arch_block_items(bk: PBlk) -> str {
    if (len(bk.ir) == 0 && len(bk.blob) > 0) { bk.blob } else { pack_ir(bk.ir) }
};

// Everything a block is, as one string: two blocks with the same key are the
// same block.
def arch_block_key(bk: PBlk) -> str {
    let out: [str] = [];
    out = pack_put(out, bk.name);
    out = pack_put(out, bk.falls ? "1" : "0");
    out = pack_strs(out, bk.refs);
    out = pack_put(out, arch_block_items(bk));
    out = pack_strs(out, bk.txt);
    join(out, "")
};

type ArchGot = { ok: bool, blks: [PBlk] };

// Entry `entry` of `pack` as blocks; ok is false when the pack is not this
// version's, lacks the entry, or does not decode (the caller builds the
// blocks from the text).
def arch_unpack(pack: str, entry: str) -> ArchGot {
    let blks: [PBlk] = [];
    let ok = false;
    let ver = pack_version();
    if (len(pack) > 0 && pack[:len(ver)] == ver) {
        let cur = { s: pack, p: len(ver) };
        let n = pack_num(cur);
        let i = 0;
        while (!ok && i < n) {
            let nm = pack_get(cur);
            let ul = pack_len(cur);
            let at = cur.p;
            if (nm == entry) {
                let raw = pack[at:at + ul];
                raw = pack_plain(raw);
                if (len(raw) > 0) {
                    let c = { s: raw, p: 0 };
                    let nb = pack_num(c);
                    // a Windows block shared with the Linux prelude is a
                    // reference to it (arch_pack_set)
                    let base: [PBlk] = [];
                    if (entry != "arch.linux" && entry in arch_delta_names()) { base = arch_set("linux"); };
                    ok = true;
                    for b in 0..nb {
                        if (pack_get(c) == "r") {
                            let k = pack_num(c);
                            if (k >= 0 && k < len(base)) { blks += base[k]; } else { ok = false; };
                        } else {
                            let bn = pack_get(c);
                            let bf = pack_get(c) == "1";
                            let br = pack_get_strs(c);
                            let bb = pack_get(c);
                            let bt = pack_get_strs(c);
                            let noir: [long] = [];
                            blks += { name: bn, falls: bf, refs: br, ir: noir, blob: bb, txt: bt };
                        };
                    };
                };
            };
            cur.p = at + ul;
            i++;
        };
    };
    { ok: ok, blks: blks }
};

// Reading a pack: `cur` is the text and the position in it. pack_len
// reads a netstring's length, leaving the cursor at its text.
def pack_len(cur: Cursor) -> long {
    let s = cur.s;
    let p = cur.p;
    let n = 0;
    // The bound FIRST: a cut-off object (ycc build's cache) can end right
    // after a complete field, and reading the next byte was past the end. With
    // no ':' the cursor stops at the end, where every later read is empty.
    let end = len(s);
    let c = if (p < end) { s[p] } else { ':' };
    while (c != ':') {
        n = n * 10 + c - '0';
        p = p + 1;
        c = if (p < end) { s[p] } else { ':' };
    };
    cur.p = if (p < end) { p + 1 } else { p };
    n
};

def pack_get(cur: Cursor) -> str {
    let n = pack_len(cur);
    let p = cur.p;
    let s = cur.s;
    cur.p = p + n;
    s[p:p + n]
};

def pack_num(cur: Cursor) -> long {
    leading_long(pack_get(cur))
};

def pack_get_strs(cur: Cursor) -> [str] {
    let n = pack_num(cur);
    let out: [str] = [];
    for i in 0..n {
        out += pack_get(cur);
    };
    out
};

def pack_get_strss(cur: Cursor) -> [[str]] {
    let out: [[str]] = [];
    for i in 0..pack_num(cur) { out += [pack_get_strs(cur)]; };
    out
};

// A build's summary table contains no code. Its standard units are keyed
// by the running packed compiler and variant; package rows also require the
// exact validated object key and checksum. Keep the original bytes alive
// until the first binary that needs them, not a path that could be replaced.
type PendingBody = { text: str, start: long, end: long, packed: bool, argv: bool };
type UnitMeta = { init: str, argv: bool, iface: str };
type UnitShelf = { path: str, header: str, old: {str => UnitMeta}, used: {str => UnitMeta}, changed: bool };

def unit_shelf(path: str, cid: str) -> UnitShelf {
    let header = "ycc-units 1\n" + cid + "\n" + res_target + "\n" + res_arch + "\n";
    let shelf: UnitShelf = { path, header, old: {}, used: {}, changed: false };
    let text = match fs.read_text(path) { { value: v } => v, { error: _ } => "" };
    if !text.starts_with(header) { return shelf }
    let cur = { s: text, p: len(header) };
    if !obj_list(cur, len(text), 4) || text[cur.p:] != asm.hash_str(text[:cur.p]) as str { return shelf }
    cur.p = len(header);
    for i in 0..pack_num(cur) {
        let key = pack_get(cur);
        let init = pack_get(cur);
        let argv = pack_num(cur) == 1;
        shelf.old[key] = { init, argv, iface: pack_get(cur) }
    }
    shelf
}

def unit_save(shelf: UnitShelf) -> void {
    if !shelf.changed && len(shelf.used) == len(shelf.old) { return }
    let out: [str] = [shelf.header];
    pack_put(out, len(shelf.used) as str);
    for key, row in shelf.used {
        pack_put(out, key);
        pack_put(out, row.init);
        pack_put(out, row.argv ? "1" : "0");
        pack_put(out, row.iface)
    }
    let text = join(out, "");
    pkg.pk_publish(shelf.path, text + asm.hash_str(text) as str);
}

def unit_argv(u: Unit) -> bool {
    if let some(body) = u.pending { return body.argv }
    u.refs.some(refs => "y_argv" in refs || "y_os_environ" in refs)
}

def unit_remember(shelf: UnitShelf, key: str, u: Unit) -> void {
    shelf.used[key] = { init: u.init, argv: unit_argv(u), iface: unit_iface(u) };
    shelf.changed = true
}

def unit_summary(shelf: UnitShelf, key: str, name: str, text: str, start: long, end: long, packed: bool) -> Unit? {
    if let some(row) = shelf.old[key] {
        let cur = { s: row.iface, p: 0 };
        if !check_iface(cur, len(row.iface)) { return none }
        let u = unit_empty(name);
        cur.p = 0;
        read_iface(cur, u, !packed || std_unit_bound(name));
        u.iface = row.iface;
        u.init = row.init;
        u.pending = some({ text, start, end, packed, argv: row.argv });
        shelf.used[key] = row;
        return some(u)
    }
    none
}

// Shared by all bins. Restore only link fields; decoding the exports again
// would also assign new identities to recursive types.
def unit_materialize(units: [Unit]) -> void {
    for u in units {
        if let some(body) = u.pending {
            let cur = { s: body.text, p: body.start };
            let end = body.end;
            if body.packed {
                cur.s = pack_plain(body.text[body.start:end]);
                cur.p = 0;
                end = len(cur.s)
            }
            if !read_link(cur, u, end) {
                eprintln("error: invalid cached unit '", u.name, "'");
                exit(1)
            }
            u.pending = none
        }
    }
}

// The units `names` from a pack, in that order; [] for a pack of another
// version, or one missing any of them.
def std_unpack(pack: str, names: [str], shelf: UnitShelf?) -> [Unit] {
    let out: [Unit] = [];
    let ver = pack_version();
    if (pack[:len(ver)] == ver) {
        let cur = { s: pack, p: len(ver) };
        let n = pack_num(cur);
        let got: [Unit] = [];
        let bad = false;
        for i in 0..n {
            let nm = pack_get(cur);
            let ul = pack_len(cur);
            let at = cur.p;
            if (name_in(names, nm)) {
                let bn = std_base_name(nm);
                let key = "std:" + nm;
                if let some(table) = shelf {
                    if let some(u) = unit_summary(table, key, bn, pack, at, at + ul, true) {
                        got += u;
                        cur.p = at + ul;
                        continue
                    }
                }
                // Stored compressed? The method byte says so (a unit's plain
                // fields start with a digit); a failed decode leaves "", and
                // the pack is then not used -- the caller compiles from source
                // rather than reading a corrupt stream.
                let raw = pack[at:at + ul];
                raw = pack_plain(raw);
                if (len(raw) == 0) {
                    bad = true;
                } else {
                    let u = unit_read({ s: raw, p: 0 }, bn, std_unit_bound(bn));
                    if let some(table) = shelf { unit_remember(table, key, u) }
                    got += u;
                };
            };
            cur.p = at + ul;
        };
        if (bad) { got = []; };
        names.foreach((el) => {
            let want: str = std_base_name(el);
            got.foreach((u) => {
                if (u.name == want) { out += u; }
            });
        });
        if (len(out) != len(names)) { out = []; }
    }
    out
};

// A package's object (`ycc build` keeps one per package): its unit's
// fields, after a version line and the key it was compiled under (ycc.y
// build_key) -- an object of another key, or a cut-off one, is no hit.
def obj_version() -> str {
    "ycc-unit 10\n"
};

def pack_diags(out: [str], warnings: [Diag]) -> [str] {
    out = pack_put(out, len(warnings) as str);
    for w in warnings {
        out = pack_put(out, w.msg)
        out = pack_put(out, w.line as str)
        out = pack_put(out, w.col as str)
        out = pack_put(out, w.code)
    }
    out
}

def pack_get_diags(cur: Cursor) -> [Diag] {
    let warnings: [Diag] = [];
    let count = pack_num(cur);
    for i in 0..count {
        let msg = pack_get(cur);
        let line = pack_num(cur);
        let col = pack_num(cur);
        warnings += { msg, line, col, code: pack_get(cur) }
    }
    warnings
}

// Bind the key, size attribution, diagnostics and image together. Validate
// framing and checksum before decoding any counts or handing bytes to the
// executable writer.
def image_obj(image: [byte], key: str, warnings: [Diag], stats: str = "") -> str {
    let out: [str] = ["ycc-image 2\n"];
    out = pack_put(out, key);
    out = pack_put(out, stats);
    out = pack_diags(out, warnings);
    out = pack_put(out, from_bytes(image));
    let body = join(out, "");
    body + asm.hash_str(body) as str
};

type CachedImage = { image: [byte], warnings: [Diag], stats: str };

def image_unobj(text: str, key: str) -> CachedImage {
    let miss: CachedImage = { image: [], warnings: [], stats: "" };
    let prefix = "ycc-image 2\n" + len(key) as str + ":" + key;
    if !text.starts_with(prefix) { return miss }
    let end_all = len(text);
    let cur = { s: text, p: len(prefix) };
    let stats_len = obj_len(cur, end_all);
    if stats_len < 0 { return miss }
    let stats = text[cur.p:cur.p + stats_len];
    cur.p += stats_len;
    let warn_at = cur.p;
    if !obj_list(cur, end_all, 4) { return miss }
    let size = obj_len(cur, end_all);
    if size <= 0 { return miss }
    let at = cur.p;
    let end = at + size;
    if text[end:] != asm.hash_str(text[:end]) as str { return miss }
    cur.p = warn_at;
    let warnings = pack_get_diags(cur);
    { image: bytes(text[at:end]), warnings, stats }
};

def unit_obj(u: Unit, key: str, warnings: [Diag], shelf: UnitShelf?) -> str {
    let out: [str] = [];
    out += obj_version();
    out = pack_put(out, key);
    let at_fields = len(join(out, ""));
    out = pack_put(out, u.name);
    out = pack_put(out, pack_unit_fields(u));
    out = pack_diags(out, warnings);
    let body = join(out, "");
    let sum = asm.hash_str(body[at_fields:]) as str;
    if let some(table) = shelf { unit_remember(table, key + ":" + sum, u) }
    out = pack_put(out, sum);
    join(out, "")
};

// Read a cache field length without overflow and within its enclosing frame.
def obj_len(cur: Cursor, end: long) -> long {
    let at = cur.p;
    let i = at;
    let size = 0;
    while (i < end && cur.s[i] != 58) {
        let digit = cur.s[i] - 48;
        if (digit < 0 || digit > 9 || size > (end - digit) / 10) { return -1; };
        size = size * 10 + digit;
        i++;
    };
    if (i == at || i >= end || size > end - i - 1) { return -1; };
    cur.p = i + 1;
    size
};

def obj_fields(cur: Cursor, end: long, count: long) -> bool {
    for i in 0..count {
        let size = obj_len(cur, end);
        if (size < 0) { return false; };
        cur.p += size;
    };
    true
};

def obj_count(cur: Cursor, end: long) -> long {
    let size = obj_len(cur, end);
    if (size <= 0) { return -1; };
    let from = cur.p;
    cur.p += size;
    let count = 0;
    let max = (end - cur.p) / 2;
    for i in from..cur.p {
        let digit = cur.s[i] - 48;
        if (digit < 0 || digit > 9 || digit > max || count > (max - digit) / 10) { return -1; };
        count = count * 10 + digit;
    };
    count
};

def obj_list(cur: Cursor, end: long, fields: long) -> bool {
    let count = obj_count(cur, end);
    count >= 0 && count <= (end - cur.p) / 2 / fields && obj_fields(cur, end, count * fields)
};

def obj_lists(cur: Cursor, end: long, named: bool) -> bool {
    let count = obj_count(cur, end);
    if (count < 0) { return false; };
    for i in 0..count {
        if (named && (!obj_fields(cur, end, 1) || !obj_list(cur, end, 1))) { return false; };
        if (!obj_list(cur, end, 1)) { return false; };
    };
    true
};

def unit_unobj(text: str, key: str, shelf: UnitShelf?) -> { ok: bool, unit: Unit, warnings: [Diag] } {
    let empty: [Diag] = [];
    let miss = { ok: false, unit: unit_empty(""), warnings: empty };
    let ver = obj_version();
    if (text[:len(ver)] != ver) { return miss; };
    let cur = { s: text, p: len(ver) };
    let end = len(text);
    let key_len = obj_len(cur, end);
    if (key_len != len(key) || text[cur.p:cur.p + key_len] != key) { return miss; };
    cur.p += key_len;
    let body_at = cur.p;
    let name_len = obj_len(cur, end);
    if (name_len <= 0) { return miss; };
    let name = text[cur.p:cur.p + name_len];
    cur.p += name_len;
    let size = obj_len(cur, end);
    if (size <= 0) { return miss; };
    let body = cur.p;
    let body_end = body + size;
    cur.p = body_end;
    if !obj_list(cur, end, 4) { return miss }
    let checksum_at = cur.p;
    let checksum_len = obj_len(cur, end);
    if (checksum_len <= 0 || cur.p + checksum_len != end) { return miss; };
    let sum = text[cur.p:];
    if sum != asm.hash_str(text[body_at:checksum_at]) as str { return miss }
    if let some(table) = shelf {
        if let some(unit) = unit_summary(table, key + ":" + sum, name, text, body, body_end, false) {
            cur.p = body_end;
            return { ok: true, unit, warnings: pack_get_diags(cur) }
        }
    }
    cur.p = body;
    if (!check_unit_fields(cur, body_end) || cur.p != body_end) { return miss; };
    cur.p = body;
    let unit = unit_read(cur, name, true);
    if cur.p != body_end { return miss }
    if let some(table) = shelf { unit_remember(table, key + ":" + sum, unit) }
    let warnings = pack_get_diags(cur);
    { ok: cur.p == checksum_at, unit, warnings }
};

// A published interface is immutable, and may be hashed by several importers.
def unit_iface(u: Unit) -> str {
    if u.iface == "" { u.iface = join(pack_iface([], u), "") }
    u.iface
};
