// Native final-link input. Only the current function needs a writable,
// expanded IR. The output aliases the workspace until the next load.
import insn from "./ir.y";
import optim from "./optimize.y";
import asm from "./asm.y";
import labels from "./labels.y";

type BodyStream = { scratch: [long], out: [long], jumps: [long], policy: OptPolicy,
    dupmap: [AsmLabel], replacements: [str] };

// Within a compilation labels are already interned. Keep their numeric
// identities and omit only the unused operand slots. A negative first word
// cannot be an instruction; it stores the expanded word count. The public
// object format continues to use names, not process-local label numbers.
def compact_items(dst: [long], items: [long]) -> void {
    let at = 0;
    while at < len(items) {
        let end = at + 1 + len(insn.ir_layout(items[at]));
        for i in at..end { dst += items[i] }
        at += insn.IR_W
    }
}

def compact_body(prefix: [long], body: [long], scratch: [long]) -> [long] {
    if !len(prefix) && !len(body) { return [] }
    reset_body(scratch);
    scratch += -(len(prefix) + len(body));
    compact_items(scratch, prefix);
    compact_items(scratch, body);
    scratch[:]
}

def compact_ir(ir: [long]) -> bool { len(ir) > 0 && ir[0] < 0 }

def expand_body(src: [long], dst: [long]) -> [long] {
    if !len(src) { reset_body(dst); return dst }
    let size = -src[0];
    while len(dst) < size { dst += 0 }
    while len(dst) > size { dst.remove(len(dst) - 1) }
    let at = 1;
    let wp = 0;
    while at < len(src) {
        let width = 1 + len(insn.ir_layout(src[at]));
        for i in 0..width { dst[wp + i] = src[at + i] }
        for i in width..insn.IR_W { dst[wp + i] = 0 }
        at += width;
        wp += insn.IR_W
    }
    dst
}

def read_body(source: [long], blob: str, scratch: [long]) -> [long] {
    if !len(source) { return unpack_into(blob, scratch) }
    if compact_ir(source) { return expand_body(source, scratch) }
    source
}

def load_body(s: BodyStream, source: [long], blob: str) -> [long] {
    if len(source) && !compact_ir(source) {
        reset_body(s.scratch);
        s.scratch += source;
    } else { read_body(source, blob, s.scratch); }
    if len(s.replacements) { ir_relabel(s.scratch, s.dupmap, s.replacements); }
    optim.rewrite_body(s.scratch, s.policy, s.out, s.jumps)
}

def reset_body(ir: [long]) -> void {
    while len(ir) { ir.remove(len(ir) - 1) }
}

type IrCursor = { data: [byte], at: long };

def ir_read(cur: IrCursor, label: bool) -> long {
    let at = cur.at;
    cur.at += label ? lbl_w(cur.data, at) : word_w(cur.data, at);
    label ? unpack_lbl(cur.data, at) : unpack_word(cur.data, at)
};

def unpack_body(blob: str) -> [long] {
    unpack_into(blob, [])
}

// Borrowed by linker scans. Never publish the reusable array as a unit body.
def unpack_into(blob: str, ir: [long]) -> [long] {
    reset_body(ir);
    let cur: IrCursor = { data: bytes(blob), at: 0 };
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

// A label field: none (tag 0) or a name interned in this run.
def unpack_lbl(b: [byte], at: long) -> long {
    if b[at] == 0 { return -1 }
    let start = at + 1 + word_w(b, at + 1);
    lbl_new(from_bytes(b[start:start + unpack_word(b, at + 1)]))
}

def lbl_w(b: [byte], at: long) -> long {
    if (b[at] == 0) { 1 } else { 1 + word_w(b, at + 1) + unpack_word(b, at + 1) }
};

// Point references at the winner of literal interning. Of the memory
// operands, only lea can name a literal.
def ir_relabel(ir: [long], m: [AsmLabel], dup_new: [str]) -> [long] {
    let at = 0;
    while (at < len(ir)) {
        let f = ir[at];
        if (f < insn.IR_LABEL) {
            let kinds = insn.ir_form(f).kinds;
            let wp = at + 1;
            for ki in 0..len(kinds) {
                let k = kinds[ki];
                if (k == insn.O_LBL) {
                    ir[wp] = ir_relabel_one(ir[wp], m, dup_new);
                } else if (k == insn.O_DIFF) {
                    ir[wp] = ir_relabel_one(ir[wp], m, dup_new);
                    ir[wp + 1] = ir_relabel_one(ir[wp + 1], m, dup_new);
                } else if (k == insn.O_MEM || k == insn.O_MEM0) {
                    if (insn.ir_form(f).mn == "lea") {
                        ir[wp + 4] = ir_relabel_one(ir[wp + 4], m, dup_new);
                    };
                };
                wp = wp + insn.ir_kind_words(k);
            };
        };
        at += insn.IR_W;
    };
    ir
};

def ir_relabel_one(id: long, m: [AsmLabel], dup_new: [str]) -> long {
    let g = asm.labmap_get(m, lname(id));
    if (g.sec > 0) { lbl_new(dup_new[g.off]) } else { id }
};
