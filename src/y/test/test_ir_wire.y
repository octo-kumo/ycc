// Wire compatibility and round-trips across every instruction form.
import wintgt from "../target.y";
import tags from "../tags.y";
import wiretest from "../native.y";
import wir from "../ir.y";
import assembler from "../asm.y";
import lab from "../labels.y";
import optim from "../optimize.y";
import stream from "../body_stream.y";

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
    { ir: [wir.IR_SPEED, 0, 0, 0, 0, 0, 0, 0], tail: "", refs: [] },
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
    let short = stream.compact_body(all[:8], all[8:], [])
    assert len(short) < len(all)
    assert stream.expand_body(short, []) == all
    assert wiretest.pack_ir(short) == packed
    assert wiretest.ir_refs(short) == wiretest.ir_refs(all)
    assert !len(stream.compact_body([], [], []))
    assert wiretest.unpack_body(packed) == all
    assert wiretest.blob_refs(packed) == wiretest.ir_refs(all)
}

test streamed_bodies {
    let names = assembler.labmap_new(8)
    assert assembler.labmap_put(names, "foo", 1, 0)
    let call = samples[0].ir
    let packed = wiretest.pack_ir(call)
    let ret = [wir.F_RET, 0, 0, 0, 0, 0, 0, 0]
    let imm = [wir.F_MOV_I_R, 42, wir.R_RAX, 64, 0, 0, 0, 0]
    let large = call + imm + imm + ret
    let original = large[:]
    for mode in ["size", "speed"] {
        let policy = optim.policy_for("x86-64", mode)
        let s: BodyStream = { scratch: [], out: [], jumps: [], policy, dupmap: names, replacements: ["bar"] }
        let expected = original[:]
        expected[1] = bar
        for _ in 0..3 {
            assert stream.load_body(s, large, "") == optim.optimize_with(expected, policy)
            assert stream.load_body(s, [], packed) == [wir.F_CALL_L, bar, 0, 0, 0, 0, 0, 0]
            assert stream.load_body(s, ret, "") == ret
            assert stream.load_body(s, [], "") == []
            assert large == original, "relabel and optimization leave the unit untouched"
        }
    }
}

test optional_speed_path {
    // Packed and compact bodies must select the path at link time.
    let marker = [wir.IR_SPEED, 0, 0, 0, 0, 0, 0, 0]
    let branch = [wir.F_JMP_L, foo, 0, 0, 0, 0, 0, 0]
    let grow = [wir.IR_LABEL, bar, 0, 0, 0, 0, 0, 0]
    let done = [wir.IR_LABEL, foo, 0, 0, 0, 0, 0, 0]
    let fallback = [wir.F_MOV_I_R, 512, wir.R_RAX, 64, 0, 0, 0, 0] + done
    let body = marker + branch + grow + fallback
    let compact = stream.compact_body([], body, [])
    let packed = wiretest.pack_ir(compact)
    for input in [stream.expand_body(compact, []), wiretest.unpack_body(packed)] {
        assert optim.optimize(input, "speed") == branch + grow + fallback
        assert optim.optimize(input, "size") == fallback
    }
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
    u.readers = "1"
    let iface = "1:13:foo3:foo1:l1:13:foo1:11:x1:12:n3"
    let call_blob = chr(wir.F_CALL_L) + samples[0].tail
    let unit_blob = "1:13:f.y" + iface + "4:init1:1" + len(call_blob) as str + ":" + call_blob +
        "1:11:01:13:foo1:11:21:L1:71:14:cell1:15:Alias1:11:x1:1"
    assert wiretest.pack_unit_fields(u) == unit_blob
    assert wiretest.unit_iface(u) == iface + "1:15:Alias1:11:x1:1"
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
    assert decoded.readers == u.readers
    let unbound = wiretest.unit_read({ s: unit_blob, p: 0 }, "probe", false)
    assert unbound.exports[0].typ.k == K.tnone
}

test alias_graph {
    // x -> y -> x, y again after its definition has finished, then
    // a different view of x. An alias name or ID is not a node key.
    let x: TRef = { k: K.tref, name: "X", tmp: "x", to: type_node({ k: K.tnone }) }
    let y: TRef = { k: K.tref, name: "Y", tmp: "y", to: type_node({ k: K.topt, of: x }) }
    x.to = type_node({ k: K.tarr, of: y })
    let view: TRef = { ...x, to: type_node({ k: K.tstr }) }
    let args: [Type] = [x, y, view]
    let sig = type_node({ k: K.tfunc, args, ret: x, eff: 0 })
    let u = wiretest.unit_empty("graph")
    u.exports = [{ name: "f", label: "f", typ: sig }, { name: "g", label: "g", typ: sig }]
    let data = join(wiretest.pack_exports([], u.exports), "")
    let code = ">1:3Q1:X1:x[Q1:Y1:y?q1:0q1:1Q1:X1:xsq1:01:0"
    assert data == "1:21:f1:f" + len(code) as str + ":" + code + "1:g1:g" + len(code) as str + ":" + code
    let read = wiretest.pack_get_exports({ s: data, p: 0 }, true)
    for item in read {
        let f = item.typ as TFunc
        let a = f.args[0] as TRef
        let b = f.args[1] as TRef
        let v = f.args[2] as TRef
        assert (a.to as TOf).of == f.args[1] && (b.to as TOf).of == f.ret
        assert f.ret == f.args[0] && a != v && a.tmp == v.tmp && v.to.k == K.tstr
    }
    let first = (read[0].typ as TFunc).ret as TRef
    let second = (read[1].typ as TFunc).ret as TRef
    assert first != second && first.tmp != second.tmp
}

test frame_unit_count {
    let frame = wiretest.pack_version() + "1:21:a1:x1:b0:"
    assert wiretest.pack_plain_frame(frame) == frame
}
