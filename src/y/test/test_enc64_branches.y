// The two branch forms (E1), and the fixup each one carries.
//
// A branch whose target is within rel8 of it is two bytes instead of five or
// six: `EB rel8` against `E9 rel32` for jmp, `70+cc rel8` against
// `0F 80+cc rel32` for a conditional. Which form an instruction gets is not
// the encoder's decision -- an instruction's length has to be settled before
// the addresses are -- so `enc_insn` takes it as a parameter, and the
// assembler asks for short everywhere and grows what does not reach
// (asm.y's asm_relax). These are the bytes each form is, checked one at a
// time, plus the fixup offset: the field starts after the opcode, and after
// the two-byte `0F` prefix for the long conditional.
import enc64 from "../enc64.y";
import tags from "../tags.y";
import std.struct;

def lbl(name: str) -> Operand {
    { k: K.lbl, n: 0, size: 0, v: 0, a: "", b: "", name, base: -1, idx: -1,
      scale: 1, disp: 0, rip: false, lbl: "" }
}

// Compare both encodings and the assembler's re-encoding against GNU as.
def branch(mn: str, opcode: long, short: str, near: str) -> void {
    for wide in [false, true] {
        let buf = enc64.scratch()
        let e = enc64.enc_insn(buf, 0, mn, [lbl("dest")], wide)
        assert e.err == "", mn
        assert buf[:e.at] == struct.unhex(wide ? near : short), mn
        assert len(e.fix) == 1, mn
        let f = e.fix[0]
        assert f.kind == (wide ? "rel32" : "rel8"), mn
        assert f.off == (wide && opcode != 0 ? 2 : 1), mn
        assert f.lbl == "dest", mn
        if !wide { assert e.br == opcode, mn }
    }
    let buf = enc64.scratch()
    let grown = enc64.enc_branch_long(buf, 0, opcode, "dest")
    assert buf[:grown.at] == struct.unhex(near), mn
    assert len(grown.fix) == 1
    assert grown.fix[0].kind == "rel32"
    assert grown.fix[0].off == (opcode == 0 ? 1 : 2)
    assert grown.fix[0].lbl == "dest"
}

test unconditional { branch("jmp", 0, "eb 00", "e9 00 00 00 00") }

test conditional {
    branch("je", 132, "74 00", "0f 84 00 00 00 00")
    branch("jne", 133, "75 00", "0f 85 00 00 00 00")
    branch("jg", 143, "7f 00", "0f 8f 00 00 00 00")
    branch("js", 136, "78 00", "0f 88 00 00 00 00")
}

test indirect_call {
    let op = lbl("")
    op.k = K.ind
    op.n = 3
    op.size = 64
    let buf = enc64.scratch()
    let e = enc64.enc_insn(buf, 0, "call", [op], false)
    assert e.err == ""
    assert buf[:e.at] == struct.unhex("ff d3")
    assert e.br == -1
    assert len(e.fix) == 0
}

test invalid_jump {
    let op = lbl("")
    op.k = K.reg
    op.size = 64
    let e = enc64.enc_insn(enc64.scratch(), 0, "jmp", [op], false)
    assert e.err == "jmp target"
}