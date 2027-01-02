// Final x64 size link only. Replace long literal push lists and enum
// name chains with ordered, position-independent tables in rodata.
import op from "./ir.y";
import lab from "./labels.y";

type AddressTables = { ids: { str => long }, serial: long }

// Lengths in IR words of the three input rows, before unit_address.
const STRING_PUSH = 2 * op.IR_W
const UNIT_PUSH = 3 * op.IR_W
const NAME_ARM = 7 * op.IR_W

def table_address(ir: [long], at: long, reg: long, prefix: str) -> bool {
    if ir[at] != op.F_LEA_P_R || ir[at + 1] != -1 || ir[at + 2] != -1 || ir[at + 3] != 1
    || ir[at + 4] != 0 || ir[at + 6] != reg || ir[at + 7] != 64 { return false }
    let name = lab.lname(ir[at + 5])
    name.starts_with(prefix) && !("+" in name) && !("-" in name)
}

def table_unit(ir: [long], at: long, reg: long) -> bool {
    let add = at + op.IR_W
    ir[add] == op.F_ADD_I_R && ir[add + 1] == 8 && ir[add + 2] == reg && ir[add + 3] == 64
    && table_address(ir, at, reg, "ytt_")
}

def push_list_end(ir: [long], at: long, stride: long) -> long {
    while at + stride <= len(ir) {
        let push = at + stride - op.IR_W
        if ir[push] != op.F_PUSH_R || ir[push + 1] != op.R_RAX || ir[push + 2] != 64 { break }
        if stride == STRING_PUSH {
            if !table_address(ir, at, op.R_RAX, "ystr_") { break }
        } else if !table_unit(ir, at, op.R_RAX) { break }
        at += stride
    }
    at
}

// Leave every staged word, allocation and GC root in its original place.
// y_alloc overwrites rax, rcx, rdx and flags before using them or entering
// the collector. Do not assume that for arbitrary calls or indirect ones.
def table_allocator(ir: [long], p: long) -> bool {
    let w = op.IR_W
    if p + w >= len(ir) { return false }
    if ir[p] == op.F_MOV_I_R && ir[p + 2] == op.R_RDI && ir[p + 3] == 64 { p += w }
    else if ir[p] == op.F_PUSH_I && ir[p + w] == op.F_POP_R && ir[p + w + 1] == op.R_RDI && ir[p + w + 2] == 64 { p += 2 * w }
    else { return false }
    p < len(ir) && ir[p] == op.F_CALL_L && lab.lname(ir[p + 1]) == "y_alloc"
}

// After local liveness folding, each arm reads the same live frame slot,
// branches over a string literal on a miss, and jumps to a join on a hit.
def name_arm(ir: [long], at: long, slot: long) -> bool {
    let w = op.IR_W
    let cmp = at + 2 * w
    let branch = cmp + w
    let next = at + 6 * w
    next < len(ir) && ir[cmp] == op.F_CMP_M_R && ir[cmp + 1] == op.R_RBP
    && ir[cmp + 2] == -1 && ir[cmp + 3] == 1 && ir[cmp + 4] == slot && slot < 0 && !(slot % 8)
    && ir[cmp + 5] == -1 && ir[cmp + 6] == op.R_RDX && ir[cmp + 7] == 64 && table_unit(ir, at, op.R_RDX)
    && ir[branch] == op.F_JNE_L && ir[next] == op.IR_LABEL && ir[branch + 1] == ir[next + 1]
    && ir[next - w] == op.F_JMP_L && table_address(ir, at + 4 * w, op.R_RAX, "ystr_")
}

// Only private miss labels may disappear. Count all uses once per body,
// including address-taken labels; reject opaque assembly altogether.
def count_local(uses: { str => long }, id: long) -> void {
    let name = lab.lname(id)
    if !name.starts_with("yL_") { return; }
    let plus = index_of(name, "+")
    if plus > 0 { name = name[:plus] }
    uses[name] = (uses[name] ?? 0) + 1
}

def local_uses(ir: [long], uses: { str => long }) -> void {
    let p = 0
    while p < len(ir) {
        let f = ir[p]
        if f == op.IR_TEXT { uses[""] = 1; return; }
        if f < op.IR_LABEL {
            let form = op.ir_form(f)
            for i in 0..len(form.kinds) {
                let k = form.kinds[i]
                let a = p + form.offsets[i]
                if k == op.O_DIFF { count_local(uses, ir[a + 1]) }
                if k == op.O_LBL || k == op.O_DIFF { count_local(uses, ir[a]) }
                if k == op.O_MEM || k == op.O_MEM0 { count_local(uses, ir[a + 4]) }
            }
        }
        p += op.IR_W
    }
}

// The fallback must also produce a string, and every successful arm
// must join immediately after it. Keep the join labels themselves.
def name_chain(ir: [long], start: long, end: long, uses: { str => long }) -> bool {
    let n = (end - start) / NAME_ARM
    if end + n * op.IR_W >= len(ir) || !table_address(ir, end, op.R_RAX, "ystr_") { return false }
    if !len(uses) { local_uses(ir, uses) }
    if "" in uses { return false }
    for i in 0..n {
        let p = start + i * NAME_ARM
        let miss = lab.lname(ir[p + 6 * op.IR_W + 1])
        let join = end + (n - i) * op.IR_W
        if (uses[miss] ?? 0) != 1 || ir[join] != op.IR_LABEL || ir[join + 1] != ir[p + 5 * op.IR_W + 1] { return false }
    }
    true
}

// Reverse the rows so a countdown visits them in source order. For a
// name chain, index zero selects the fallback string after the last miss.
// Intern by final symbol spelling, never retaining the streaming buffer.
def address_table(ir: [long], end: long, stride: long, n: long, data: [long], text: [str], tables: AddressTables) -> long {
    let labels: [str] = []
    if stride == NAME_ARM { labels += lab.lname(ir[end + 5]) }
    for i in 0..n {
        let row = end - (i + 1) * stride
        labels += lab.lname(ir[row + 5]) + (stride == STRING_PUSH ? "" : "+8")
        if stride == NAME_ARM { labels += lab.lname(ir[row + 4 * op.IR_W + 5]) }
    }
    let key = join(labels, "\n")
    if let some(id) = tables.ids[key] { return id }
    let name = "y_size_table_" + len(text) as str
    let id = lab.lbl_new(name)
    tables.ids[key] = id
    op.ir_push(data, op.IR_LABEL, id, 0, 0, 0, 0, 0, 0)
    for label in labels {
        op.ir_push(data, op.IR_TEXT, len(text), 0, 0, 0, 0, 0, 0)
        text += ".long " + label + "-" + name
    }
    id
}

// Compare full-width relative addresses; sign-extend each diff32, never
// truncate the input. Start with MOV so the temporary saves cannot become
// part of a PE prologue. The loop has no calls or indirect branches.
def table_loop(ir: [long], at: long, n: long, id: long, lookup: bool, serial: long) -> [long] {
    let tag = "yL_size_table_" + serial as str
    let loop = lab.lbl_new(tag)
    let done = lookup ? lab.lbl_new(tag + "_done") : -1
    let code: [long] = []
    let cmp = at + 2 * op.IR_W
    op.ir_push(code, op.F_MOV_I_R, n, op.R_RAX, 64, 0, 0, 0, 0)
    if lookup {
        op.ir_push(code, op.F_PUSH_R, op.R_RCX, 64, 0, 0, 0, 0, 0)
        op.ir_push(code, op.F_PUSH_R, op.R_R8, 64, 0, 0, 0, 0, 0)
    }
    op.ir_push(code, op.F_LEA_P_R, -1, -1, 1, 0, id, op.R_RCX, 64)
    if lookup {
        op.ir_push(code, op.F_MOV_D_R, op.R_RBP, -1, 1, ir[cmp + 4], -1, op.R_R8, 64)
        op.ir_push(code, op.F_SUB_R_R, op.R_RCX, 64, op.R_R8, 64, 0, 0, 0)
    }
    op.ir_push(code, op.IR_LABEL, loop, 0, 0, 0, 0, 0, 0)
    op.ir_push(code, op.F_MOVSLQ_M_R, op.R_RCX, op.R_RAX, lookup ? 8 : 4, -4, -1, op.R_RDX, 64)
    if lookup {
        op.ir_push(code, op.F_CMP_R_R, op.R_R8, 64, op.R_RDX, 64, 0, 0, 0)
        op.ir_push(code, op.F_JE_L, done, 0, 0, 0, 0, 0, 0)
    } else {
        op.ir_push(code, op.F_ADD_R_R, op.R_RCX, 64, op.R_RDX, 64, 0, 0, 0)
        op.ir_push(code, op.F_PUSH_R, op.R_RDX, 64, 0, 0, 0, 0, 0)
    }
    op.ir_push(code, op.F_DEC_R, op.R_RAX, 64, 0, 0, 0, 0, 0)
    op.ir_push(code, op.F_JNZ_L, loop, 0, 0, 0, 0, 0, 0)
    if lookup {
        op.ir_push(code, op.IR_LABEL, done, 0, 0, 0, 0, 0, 0)
        op.ir_push(code, op.F_MOVSLQ_M_R, op.R_RCX, op.R_RAX, 8, 0, -1, op.R_RAX, 64)
        op.ir_push(code, op.F_ADD_R_R, op.R_RCX, 64, op.R_RAX, 64, 0, 0, 0)
        // Restore the tested tag and the original comparison's flags on
        // both paths, including when the default string was selected.
        op.ir_push(code, op.F_ADD_R_R, op.R_RCX, 64, op.R_RDX, 64, 0, 0, 0)
        op.ir_push(code, op.F_POP_R, op.R_R8, 64, 0, 0, 0, 0, 0)
        op.ir_push(code, op.F_POP_R, op.R_RCX, 64, 0, 0, 0, 0, 0)
        for i in cmp..cmp + op.IR_W { code += ir[i] }
    }
    code
}

def fold_tables(ir: [long], data: [long], text: [str], tables: AddressTables) -> void {
    if len(ir) < 8 * STRING_PUSH { return; }
    let at = 0
    let wp = 0
    let uses: { str => long } = {}
    while at < len(ir) {
        let end = at + op.IR_W
        if ir[at] == op.F_LEA_P_R && at + 8 * STRING_PUSH <= len(ir) {
            let lookup = ir[at + 6] == op.R_RDX
            let stride = lookup ? NAME_ARM : ir[at + op.IR_W] == op.F_PUSH_R ? STRING_PUSH : UNIT_PUSH
            let p = at
            if lookup {
                while name_arm(ir, p, ir[at + 2 * op.IR_W + 4]) { p += NAME_ARM }
            } else { p = push_list_end(ir, at, stride) }
            let n = (p - at) / stride
            // Eight pushes save >=32 bytes before the 26-byte loop;
            // six name arms save >=84 before the lookup and fallback.
            if lookup ? n >= 6 && name_chain(ir, at, p, uses) : n >= 8 && table_allocator(ir, p) {
                let id = address_table(ir, p, stride, n, data, text, tables)
                let code = table_loop(ir, at, n, id, lookup, tables.serial)
                tables.serial++
                for item in code { ir[wp] = item; wp++ }
                at = lookup ? p + op.IR_W : p
                continue
            }
            // Skip the whole rejected run, not every suffix in turn.
            if n { end = p }
        }
        if at != wp { for i in at..end { ir[wp + i - at] = ir[i] } }
        wp += end - at
        at = end
    }
    while len(ir) > wp { ir.remove(len(ir) - 1) }
}

export { AddressTables, fold_tables };
