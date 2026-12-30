// One planning pass for both directions of the bridge, independent of
// instruction selection. Each Y argument occupies one word (a pointer to
// packed bytes for a record). Each C argument occupies either entire
// registers or an aligned slot on the native stack. Lanes 0..7 are integer
// registers, 8..15 FP, 16 is AAPCS64's indirect result register x8.
import target from "./target.y";

type CField = { kind: str, width: long, packed_off: long, native_off: long };
type CLayout = { kind: str, size: long, width: long, alignment: long, fields: [CField] };
type CSlot = { typ: CLayout, lanes: [long], stack: long, indirect: bool, temp: long };
type CPlan = { args: [CSlot], result: CSlot, space: long };
type CCursor = { gp: long, fp: long, stack: long };

def c_align(n: long, a: long) -> long { (n + a - 1) & -a }
def c_float(kind: str) -> bool { kind == "f" || kind == "d" }

def c_width(kind: str) -> long {
    if kind in ["b", "c", "C"] { 1 }
    else if kind in ["s", "S"] { 2 }
    else if kind in ["f", "i", "I"] { 4 }
    else { 8 }
}

// Nested records have their own tail padding. Fixed-size array elements
// have already been repeated in the signature including those boundaries.
def c_layout(code: str, pos: long = 0) -> { typ: CLayout, next: long } {
    let kind = code[pos:pos + 1];
    let fields: [CField] = [];
    let at = pos + 1;
    let width = c_width(kind);
    let size = width;
    let alignment = width;
    if kind == "R" {
        width = 0;
        size = 0;
        alignment = 1;
        while code[at] != 'E' {
            let item = self(code, at);
            let child = item.typ;
            at = item.next;
            if child.alignment > alignment { alignment = child.alignment }
            size = c_align(size, child.alignment);
            if child.kind == "R" {
                for field in child.fields {
                    fields += {...field, packed_off: width + field.packed_off, native_off: size + field.native_off }
                }
            } else {
                fields += { kind: child.kind, width: child.width, packed_off: width, native_off: size }
            }
            width += child.width;
            size += child.size
        }
        size = c_align(size, alignment);
        at++
    }
    { typ: { kind, size, width, alignment, fields }, next: at }
}

def c_hfa(t: CLayout) -> bool {
    if !target_is_aarch64() || !len(t.fields) || len(t.fields) > 4 { return false }
    let kind = t.fields[0].kind;
    c_float(kind) && t.fields.all(field => field.kind == kind)
}

// System V AMD64 classifies aligned aggregates one eightbyte at a time.
// Here fields can only have INTEGER or SSE class; INTEGER wins a merge.
def c_classes(t: CLayout) -> [bool] {
    if t.kind != "R" { return [c_float(t.kind)] }
    let classes: [bool] = [];
    if c_hfa(t) {
        for field in t.fields { classes += true }
    } else {
        let sysv = !target_is_windows() && !target_is_aarch64();
        for i in 0.. ((t.size + 7) / 8) { classes += sysv }
        for field in t.fields {
            if !c_float(field.kind) { classes[field.native_off / 8] = false }
        }
    }
    classes
}

def c_slot(t: CLayout, cur: CCursor, result: bool) -> CSlot {
    let slot: CSlot = { typ: t, lanes: [], stack: -1, indirect: false, temp: 0 };
    if t.kind == "v" { return slot }
    if target_is_windows() {
        // Four positional slots, even for a mix of integers and floats.
        slot.indirect = t.kind == "R" && !(t.size in [1, 2, 4, 8]);
        if cur.gp < 4 {
            slot.lanes += cur.gp + (c_float(t.kind) ? 8 : 0);
            cur.gp++
        } else {
            slot.stack = cur.stack;
            cur.stack += 8
        }
        return slot
    }
    let arm = target_is_aarch64();
    let large = t.size > 16 && !c_hfa(t);
    slot.indirect = large && (result || arm);
    if result && slot.indirect {
        slot.lanes += arm ? 16 : 0;
        return slot
    }

    let classes = slot.indirect ? [false] : c_classes(t);
    let gp = cur.gp;
    let fp = cur.fp;
    for is_fp in classes {
        if is_fp { slot.lanes += 8 + fp; fp++ }
        else { slot.lanes += gp; gp++ }
    }
    if (!arm && large) || gp > (arm ? 8 : 6) || fp > 8 {
        // AMD64 rolls back both counts. AAPCS64 exhausts the affected
        // bank, even when only a single register would have been left.
        if arm && gp > 8 { cur.gp = 8 }
        if arm && fp > 8 { cur.fp = 8 }
        slot.lanes = [];
        slot.stack = cur.stack;
        cur.stack += slot.indirect ? 8 : c_align(t.size, 8)
    } else {
        cur.gp = gp;
        cur.fp = fp
    }
    slot
}

def c_plan(signature: str) -> CPlan {
    let parts = split(signature, "_");
    let ret = c_slot(c_layout(parts[0]).typ, { gp: 0, fp: 0, stack: 0 }, true);
    let cur: CCursor = { gp: ret.indirect && !target_is_aarch64() ? 1 : 0, fp: 0, stack: target_is_windows() ? 32 : 0 };
    let args: [CSlot] = [];
    for i in 1..len(parts) { args += c_slot(c_layout(parts[i]).typ, cur, false) }
    let space = c_align(cur.stack, 16);
    // Callers pass private copies for by-reference aggregate arguments.
    // Win64 requires even a 3-byte copy to have 16-byte alignment.
    for slot in [ret] + args {
        if slot.indirect {
            slot.temp = space;
            space += c_align(slot.typ.size, 16)
        }
    }
    { args, result: ret, space }
}

export { CField, CLayout, CSlot, CPlan, c_plan, c_hfa, c_align };
