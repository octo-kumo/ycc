// Wire compatibility and round-trips across every instruction form.
import wintgt from "../target.y";
import tags from "../tags.y";
import wiretest from "../native.y";
import wir from "../ir.y";
import assembler from "../asm.y";
import lab from "../labels.y";

def octets(xs: [long]) -> str {
    let data: [byte] = [];
    foreach (v in xs) { data += v as byte; };
    from_bytes(data)
};

let word_cases = [
    { value: 0, data: [0] }, { value: 125, data: [125] },
    { value: 126, data: [126, 126, 0] }, { value: 65535, data: [126, 255, 255] },
    { value: -1, data: [127, 255, 255] }, { value: -65535, data: [127, 1, 0] },
    { value: 65536, data: [255, 0, 0, 1, 0, 0, 0, 0, 0] },
    { value: -65536, data: [255, 0, 0, 255, 255, 255, 255, 255, 255] },
    { value: 9223372036854775807, data: [255, 255, 255, 255, 255, 255, 255, 255, 127] },
    { value: -9223372036854775807 - 1, data: [255, 0, 0, 0, 0, 0, 0, 0, 128] },
];
test numeric_boundaries {
    for c in word_cases {
        let expected = bytes(octets(c.data))
        let packed = join(wiretest.pack_word([], c.value), "")
        assert bytes(packed) == expected, c.value as str
        assert wiretest.unpack_word(expected, 0) == c.value
        assert wiretest.word_w(expected, 0) == len(expected), c.value as str
    }
}

let foo = lab.lbl_new("foo");
let bar = lab.lbl_new("bar");
let samples = [
    { ir: [wir.F_CALL_L, foo, 0, 0, 0, 0, 0, 0], tail: octets([1, 3]) + "foo", refs: ["foo"] },
    { ir: [wir.F_MOV_X_R, foo, bar, 0, 64, 0, 0, 0], tail: octets([1, 3]) + "foo" + octets([1, 3]) + "bar" + octets([0, 64]), refs: ["foo", "bar"] },
    { ir: [wir.F_LEA_P_R, -1, -1, 1, 0, foo, 0, 64], tail: octets([127, 255, 255, 127, 255, 255, 1, 0, 1, 3]) + "foo" + octets([0, 64]), refs: ["foo"] },
    { ir: [wir.IR_LABEL, bar, 0, 0, 0, 0, 0, 0], tail: octets([1, 3]) + "bar", refs: [] },
    { ir: [wir.IR_LOC, 1, 126, 0, 0, 0, 0, 0], tail: octets([1, 126, 126, 0]), refs: [] },
    { ir: [wir.IR_TEXT, 125, 0, 0, 0, 0, 0, 0], tail: octets([125]), refs: [] },
];
test instruction_bytes {
    for s in samples {
        let packed = chr(s.ir[0]) + s.tail
        assert bytes(wiretest.pack_ir(s.ir)) == bytes(packed), s.ir as str
        assert wiretest.unpack_body(packed) == s.ir
        assert wiretest.blob_refs(packed) == s.refs
        assert wiretest.ir_refs(s.ir) == s.refs
    }
}

test all_forms {
    let all: [long] = []
    for f in 0..wir.ir_nforms() {
        let fields: [long] = []
        for kind in wir.ir_form(f).kinds {
            if kind == wir.O_LBL { fields += foo }
            else if kind == wir.O_DIFF { fields += [foo, bar] }
            else if kind == wir.O_MEM || kind == wir.O_MEM0 { fields += [5, -1, 1, -65536, bar] }
            else if kind == wir.O_REG || kind == wir.O_IND { fields += [0, 64] }
            else { fields += 65536 }
        }
        assert len(fields) < wir.IR_W, f as str
        all += f
        for i in 0..(wir.IR_W - 1) { all += i < len(fields) ? fields[i] : 0 }
    }
    let packed = wiretest.pack_ir(all)
    assert wiretest.unpack_body(packed) == all
    assert wiretest.blob_refs(packed) == wiretest.ir_refs(all)
}

test reused_operands {
    // Changing addressing mode must clear fields from the previous load.
    let load = wir.F_MOV_D_R
    let operands = assembler.ir_operands(load)
    let kinds = wir.ir_form(load).kinds
    let based = [load, wir.R_RBP, wir.R_RCX, 8, -24, -1, wir.R_RAX, 64]
    let relative = [load, -1, -1, 1, 0, foo, wir.R_RDX, 32]
    assembler.ir_decode(based, 0, kinds, operands)
    assembler.ir_decode(relative, 0, kinds, operands)
    assert operands[0].rip
    assert operands[0].lbl == "foo"
    assert operands[0].disp == 0
    assert operands[1].n == wir.R_RDX
    assert operands[1].size == 32
    assembler.ir_decode(based, 0, kinds, operands)
    assert !operands[0].rip
    assert operands[0].lbl == ""
    assert operands[0].base == wir.R_RBP
    assert operands[0].idx == wir.R_RCX
    assert operands[0].scale == 8
    assert operands[0].disp == -24
    assert operands[1].n == wir.R_RAX
    assert operands[1].size == 64
}

test unit_fields {
    let u = wiretest.unit_empty("probe")
    u.files = ["f.y"]
    u.exports = [{ name: "foo", label: "foo", typ: type_node({ k: K.tlong }) }]
    u.dfl = [{ name: "foo", params: ["x"], vals: ["n3"] }]
    u.init = "init"
    u.bodies = [samples[0].ir]
    u.btext = [[]]
    u.labels = ["foo"]
    u.rodata = [["L", "7"]]
    u.globals = ["cell"]
    u.tys = ["Alias"]
    u.fx = ["x"]
    let iface = "1:13:foo3:foo1:l1:13:foo1:11:x1:12:n3"
    let call_blob = chr(wir.F_CALL_L) + samples[0].tail
    let unit_blob = "1:13:f.y" + iface + "4:init1:1" + len(call_blob) as str + ":" + call_blob +
        "1:11:01:13:foo1:11:21:L1:71:14:cell1:15:Alias1:11:x"
    assert wiretest.pack_unit_fields(u) == unit_blob
    assert wiretest.unit_iface(u) == iface + "1:15:Alias1:11:x"
    let cur: Cursor = { s: unit_blob, p: 0 }
    let decoded = wiretest.unit_read(cur, "probe", true)
    assert cur.p == len(unit_blob)
    assert decoded.name == "probe"
    assert decoded.files == u.files
    assert decoded.init == u.init
    assert len(decoded.exports) == 1
    assert decoded.exports[0].name == "foo"
    assert decoded.exports[0].label == "foo"
    assert decoded.exports[0].typ.k == K.tlong
    assert len(decoded.dfl) == 1
    assert decoded.dfl[0].name == "foo"
    assert decoded.dfl[0].params == ["x"]
    assert decoded.dfl[0].vals == ["n3"]
    assert decoded.blob == [call_blob]
    assert len(decoded.bodies) == 0
    assert decoded.refs == [["foo"]]
    assert decoded.btext == u.btext
    assert decoded.labels == u.labels
    assert decoded.rodata == u.rodata
    assert decoded.globals == u.globals
    assert decoded.tys == u.tys
    assert decoded.fx == u.fx
    let unbound = wiretest.unit_read({ s: unit_blob, p: 0 }, "probe", false)
    assert unbound.exports[0].typ.k == K.tnone
}

test frame_unit_count {
    let frame = wiretest.pack_version() + "1:21:a1:x1:b0:"
    assert wiretest.pack_plain_frame(frame) == frame
}
