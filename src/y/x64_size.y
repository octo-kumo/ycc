// Size-mode transforms on final x64 machine IR. Never serialize the local
// labels or rewrite the source unit: packed std also targets other ISAs.
import insn from "./ir.y";
import lab from "./labels.y";
import hard from "./harden.y";
import live from "./x64_live.y";
import frame from "./x64_frame.y";
import outline from "./x64_outline.y";
import tables from "./x64_tables.y";

type Outline = { pattern: [long], label: long, uses: long }

type SizePool = {
    debug: bool, code: [long], copies: {long => long}, frames: {str => long}, outlines: {long => Outline},
    data: [long], text: [str], uses: {long => long}, words: {long => long}, cleanup: {long => long},
    leaves: LeafTable, addresses: AddressTables
}

def new_pool(debug: bool = true) -> SizePool {
    { debug, code: [], copies: {}, frames: {}, outlines: {}, data: [], text: [], uses: {}, words: {},
        cleanup: {}, leaves: outline.new_table(), addresses: { ids: {}, serial: 0 } }
}

// Count whole-word constants in the existing link scan, before the
// streaming encoder reuses its scratch buffer. Exclude values encodable
// by sign/zero-extension: these never need a ten-byte movabs.
def count_word(pool: SizePool, ir: [long], at: long) -> void {
    let v = ir[at + 1]
    if ir[at + 3] == 64 && ir[at + 2] != insn.R_RSP && (v < -2147483648 || v > 4294967295) {
        pool.uses[v] = (pool.uses[v] ?? 0) + 1
    }
}

// An ordinary RIP-relative load saves three bytes, so three uses pay
// for the eight-byte entry. Emit only on first surviving use.
def word_label(pool: SizePool, v: long) -> long {
    if (pool.uses[v] ?? 0) < 3 { return -1 }
    if let some(id) = pool.words[v] { return id }
    let id = lab.lbl_new("y_size_word_" + len(pool.text) as str)
    pool.words[v] = id
    insn.ir_push(pool.data, insn.IR_LABEL, id, 0, 0, 0, 0, 0, 0)
    insn.ir_push(pool.data, insn.IR_TEXT, len(pool.text), 0, 0, 0, 0, 0, 0)
    pool.text += ".quad " + v as str
    id
}

// These scalar loads and operations only write SSE registers or flags.
// The memory forms may still read a general-purpose address register.
def scalar_read(f: long) -> bool {
    f == insn.F_MOVSD_D_R || f == insn.F_MOVSD_0_R || f == insn.F_MOVSD_R_R
        || (f >= insn.F_DIVSD_R_R && f <= insn.F_UCOMISD_R_R)
        || (f >= insn.F_ADDSD_D_R && f <= insn.F_UCOMISD_0_R)
}

// Look only past independent argument setup. Y callees and the stack
// cleanup thunks in x64_live.y take only stack arguments and clobber RAX.
def dead_rax(ir: [long], p: long) -> bool {
    let limit = p + 32 * insn.IR_W
    while p < len(ir) && p < limit {
        let f = ir[p]
        if f == insn.F_CALL_L {
            let callee = lab.lname(ir[p + 1])
            return callee.starts_with("yfn_") || callee.starts_with("y_size_pop_")
        }
        if f != insn.F_PUSH_I && f != insn.IR_LOC {
            if insn.ir_kills_reg(ir, p, insn.R_RAX) { return true }
            let load = f == insn.F_MOV_D_R || f == insn.F_MOV_0_R || f == insn.F_MOV_P_R
                || f == insn.F_LEA_D_R || f == insn.F_LEA_P_R
            if !(f == insn.F_PUSH_M || f == insn.F_PUSH_R || scalar_read(f)
                || (load && ir[p + 7] == 64) || (f == insn.F_POP_R && ir[p + 2] == 64)
                || (f == insn.F_MOV_I_R && ir[p + 3] == 64)) || insn.ir_reads_reg(ir, p, insn.R_RAX) { return false }
        }
        p += insn.IR_W
    }
    false
}

def dead_flags(ir: [long], p: long) -> bool {
    let limit = p + 32 * insn.IR_W
    while p < len(ir) && p < limit {
        let f = ir[p]
        if insn.ir_kills_flags(f) || (f == insn.F_CALL_L && lab.lname(ir[p + 1]).starts_with("yfn_")) {
            return true
        }
        if insn.ir_reads_flags(f) { break }
        p += insn.IR_W
    }
    false
}

// Unit values live eight bytes past their descriptors. Fold the adjustment
// into the RIP relocation after tree shaking (which needs the bare name).
// Unlike ADD, LEA does not set flags. Stop at any potential consumer or
// control-flow boundary except the stack-only Y calling convention.
def unit_address(ir: [long], at: long) -> bool {
    let add = at + insn.IR_W
    if add >= len(ir) || ir[add] != insn.F_ADD_I_R || ir[add + 1] != 8
        || ir[add + 2] != ir[at + 6] || ir[add + 3] != 64 || ir[at + 7] != 64
        || ir[at + 1] != -1 || ir[at + 2] != -1 || ir[at + 4] != 0 { return false }
    let name = lab.lname(ir[at + 5])
    if !name.starts_with("ytt_") || "+" in name { return false }
    if !dead_flags(ir, add + insn.IR_W) { return false }
    ir[at + 5] = lab.lbl_new(name + "+8")
    true
}

// A field list often pushes several words from a single record. A push
// writes below rsp, never into a live frame slot or stack parameter.
def frame_load(ir: [long], p: long) -> long {
    if ir[p] == insn.F_MOV_D_R && ir[p + 1] == insn.R_RBP && ir[p + 2] == -1
        && ir[p + 5] == -1 && ir[p + 6] == insn.R_RAX && ir[p + 7] == 64 {
        return ir[p + 4]
    }
    0
}

// Fold the consumer only when the old register cannot be observed.
// The memory forms, like movabs, preserve all flags.
def load_word(ir: [long], at: long, wp: long, id: long) -> long {
    let f = insn.F_MOV_P_R
    let dst = ir[at + 2]
    let width = 64
    let next = at + insn.IR_W
    if dst == insn.R_RAX && next < len(ir) && ir[next + 1] == dst && ir[next + 2] == 64
        && dead_rax(ir, next + insn.IR_W) {
        if ir[next] == insn.F_PUSH_R {
            f = insn.F_PUSH_M
            dst = 0
            width = 0
            next += insn.IR_W
        } else if ir[next] == insn.F_MOVQ_R_R && ir[next + 4] == 128 {
            f = insn.F_MOVSD_D_R
            dst = ir[next + 3]
            width = 128
            next += insn.IR_W
        }
    }
    ir[wp] = f
    ir[wp + 1] = -1
    ir[wp + 2] = -1
    ir[wp + 3] = 1
    ir[wp + 4] = 0
    ir[wp + 5] = id
    ir[wp + 6] = dst
    ir[wp + 7] = width
    next
}

// view_copy emits forward word copies, then returns the destination. Match
// the entire register contract, not just the byte count. Labels, raw text,
// locations and non-contiguous offsets all stop a match.
def copy_end(ir: [long], at: long) -> long {
    let w = insn.IR_W
    let p = at
    let off = 0
    while p + 2 * w < len(ir) {
        let s = p + w
        if ir[p] != insn.F_MOV_D_R || ir[p + 1] != insn.R_RAX || ir[p + 2] != -1
            || ir[p + 3] != 1 || ir[p + 4] != off || ir[p + 5] != -1 || ir[p + 6] != insn.R_RCX || ir[p + 7] != 64
            || ir[s] != insn.F_MOV_R_D || ir[s + 1] != insn.R_RCX || ir[s + 2] != 64
            || ir[s + 3] != insn.R_RDX || ir[s + 4] != -1 || ir[s + 5] != 1 || ir[s + 6] != off || ir[s + 7] != -1 { break }
        p += 2 * w
        off += 8
    }
    if off >= 16 && ir[p] == insn.F_MOV_R_R && ir[p + 1] == insn.R_RDX && ir[p + 2] == 64
        && ir[p + 3] == insn.R_RAX && ir[p + 4] == 64 { return p + w }
    at
}

// These leaves use no slots or scratch registers beyond the original
// rcx. A real call/ret preserves flags and works with the shadow stack.
// Only copy words into the link's storage; never retain a borrowed body.
def copy_label(pool: SizePool, ir: [long], at: long, end: long) -> long {
    let bytes = (end - at - insn.IR_W) / (2 * insn.IR_W) * 8
    if let some(id) = pool.copies[bytes] { return id }
    let id = lab.lbl_new("y_size_copy_" + bytes as str)
    pool.copies[bytes] = id
    let code = pool.code
    insn.ir_push(code, insn.IR_LABEL, id, 0, 0, 0, 0, 0, 0)
    if hard.enabled(hard.CET) { insn.ir_push(code, insn.F_ENDBR64, 0, 0, 0, 0, 0, 0, 0) }
    for i in at..end { code += ir[i] }
    insn.ir_push(code, insn.F_RET, 0, 0, 0, 0, 0, 0, 0)
    id
}

def put_index(ir: [long], p: long, reg: long, index: long) -> void {
    ir[p] = insn.F_MOV_I_R
    ir[p + 1] = index
    ir[p + 2] = reg
    ir[p + 3] = 8
    for i in 4..insn.IR_W { ir[p + i] = 0 }
}

// A value-returning call often pushes its result address immediately
// before the first argument's copy, whose destination ends at that
// address. Reserve the same stack word and let the copy entry fill it.
def adjacent_result(ir: [long], wp: long, addr: long) -> bool {
    let lea = wp - 3 * insn.IR_W
    let push = lea + insn.IR_W
    lea >= 0 && addr < 0 && ir[lea] == insn.F_LEA_D_R && ir[lea + 1] == insn.R_RBP
        && ir[lea + 2] == -1 && ir[lea + 3] == 1 && ir[lea + 4] == addr && ir[lea + 5] == -1
        && ir[lea + 6] == insn.R_RAX && ir[lea + 7] == 64
        && ir[push] == insn.F_PUSH_R && ir[push + 1] == insn.R_RAX && ir[push + 2] == 64
}

// Value arguments often copy from a pointer in a frame slot to a deep
// frame temporary. Pass word indices in dl and (optionally) cl instead of
// repeating two full displacements. A short entry reconstructs the exact
// operands and tail-jumps to the existing leaf. Only rcx is scratch there;
// neither flags nor stack depth change. The frame slots are live above
// rsp, so the call's return address can't alias the delayed source load.
def indexed_copy(ir: [long], pool: SizePool, at: long, end: long, wp: long) -> long {
    let w = insn.IR_W
    let off = ir[at + 4]
    if ir[at + 1] != insn.R_RBP || ir[at + 2] != -1 || ir[at + 3] != 1 || ir[at + 5] != -1
        || ir[at + 6] != insn.R_RDX || ir[at + 7] != 64 || off >= 0 || off < -2147483648 || off % 8 { return wp }
    let start = at + w
    let src = wp >= w ? frame_load(ir, wp - w) : 0
    let load = src != 0 && src >= -1024 && src < 1024 && src % 8 == 0
    let base = off & -2048
    let target = copy_label(pool, ir, start, end)
    let bytes = (end - start - w) / (2 * w) * 8
    let save = load && adjacent_result(ir, wp, off + bytes)
    let name = lab.lname(target) + (save ? "_result_" : load ? "_slots_" : "_slot_") + (-base) as str
    // Wait for reuse before paying for the entry and its PE unwind data.
    let uses = (pool.frames[name] ?? 0) + 1
    pool.frames[name] = uses
    if uses < 6 { return wp }
    let id = lab.lbl_new(name)
    if uses == 6 {
        let code = pool.code
        insn.ir_push(code, insn.IR_LABEL, id, 0, 0, 0, 0, 0, 0)
        if load {
            insn.ir_push(code, insn.F_MOVSBQ_R_R, insn.R_RCX, 8, insn.R_RCX, 64, 0, 0, 0)
            insn.ir_push(code, insn.F_MOV_M_R, insn.R_RBP, insn.R_RCX, 8, 0, -1, insn.R_RAX, 64)
        }
        insn.ir_push(code, insn.F_MOVZBQ_R_R, insn.R_RDX, 8, insn.R_RDX, 64, 0, 0, 0)
        insn.ir_push(code, insn.F_LEA_M_R, insn.R_RBP, insn.R_RDX, 8, base, -1, insn.R_RDX, 64)
        if save {
            // The source slot was read above rsp. Replace the reserved
            // word before dereferencing the pointer or writing the copy.
            insn.ir_push(code, insn.F_LEA_D_R, insn.R_RDX, -1, 1, bytes, -1, insn.R_RCX, 64)
            insn.ir_push(code, insn.F_MOV_R_D, insn.R_RCX, 64, insn.R_RSP, -1, 1, 8, -1)
        }
        insn.ir_push(code, insn.F_JMP_L, target, 0, 0, 0, 0, 0, 0)
    }
    if save {
        put_index(ir, wp - 3 * w, insn.R_RCX, src / 8)
        // Keep the original push between the two index loads.
        put_index(ir, wp - w, insn.R_RDX, (off - base) / 8)
        put_call(ir, wp, id)
        return wp + w
    }
    if load { put_index(ir, wp - w, insn.R_RCX, src / 8) }
    put_index(ir, wp, insn.R_RDX, (off - base) / 8)
    put_call(ir, wp + w, id)
    wp + 2 * w
}

// Fixed-size allocations use a register argument. Match only this ABI:
// neither a stack-argument call nor an arbitrary direct call can move
// behind an extra return address.
def allocation(ir: [long], at: long) -> bool {
    let pop = at + insn.IR_W
    let call = pop + insn.IR_W
    call < len(ir) && ir[at] == insn.F_PUSH_I && ir[pop] == insn.F_POP_R
        && ir[pop + 1] == insn.R_RDI && ir[pop + 2] == 64
        && ir[call] == insn.F_CALL_L && lab.lname(ir[call + 1]) == "y_alloc"
}

def store_word(ir: [long], p: long, src: long, base: long) -> bool {
    (ir[p] == insn.F_MOV_R_D || ir[p] == insn.F_MOV_R_M) && ir[p + 1] == src && ir[p + 2] == 64
        && ir[p + 3] == base && ir[p + 4] == -1 && ir[p + 5] == 1 && ir[p + 7] == -1
}

// Keep early instances inline. Short scalar/access sequences need more
// evidence of reuse than constructors to justify a helper (and PE unwind
// metadata). Compare the complete stream: a hash collision just misses the
// optimization. Copy the bounded pattern, never retain streaming scratch.
def outline_label(pool: SizePool, ir: [long], at: long, end: long, parked: bool, args: long, threshold: long) -> long {
    let key = 0
    let cursor = at
    while cursor < end {
        key = outline.hash_instruction(pool.leaves, ir, cursor, key)
        cursor += insn.IR_W
    }
    if !(key in pool.outlines) {
        pool.outlines[key] = { pattern: ir[at:end], label: -1, uses: 1 }
        return -1
    }
    let entry = pool.outlines[key]!
    if len(entry.pattern) != end - at { return -1 }
    for i in at..end { if entry.pattern[i - at] != ir[i] { return -1 } }
    if entry.label >= 0 { return entry.label }
    entry.uses++
    if entry.uses < threshold { return -1 }

    let code = pool.code
    // Only scalar and checked sequences are frameless. They can share
    // the preceding leaf's empty PE unwind description, not a constructor's.
    let alloc = ir[at] == insn.F_PUSH_I
    let prefix = alloc ? "y_size_new_" : len(code) == pool.leaves.group_end ? "yL_size_seq_" : "y_size_seq_"
    let id = lab.lbl_new(prefix + len(code) as str)
    entry.label = id
    insn.ir_push(code, insn.IR_LABEL, id, 0, 0, 0, 0, 0, 0)
    if hard.enabled(hard.CET) { insn.ir_push(code, insn.F_ENDBR64, 0, 0, 0, 0, 0, 0, 0) }
    let p = at
    let drop = 0
    while p < end {
        if p >= args && ir[p] == insn.F_POP_R {
            // Read the caller's words in pop order; ret imm16 consumes them.
            drop += 8
            insn.ir_push(code, insn.F_MOV_D_R, insn.R_RSP, -1, 1, drop, -1, ir[p + 1], 64)
        } else if !parked || p != at + 3 * insn.IR_W {
            for i in p..p + insn.IR_W { code += ir[i] }
        }
        p += insn.IR_W
    }
    insn.ir_push(code, drop ? insn.F_RET_I : insn.F_RET, drop, 0, 0, 0, 0, 0, 0)
    if !alloc { pool.leaves.group_end = len(code) }
    id
}

def put_call(ir: [long], wp: long, id: long) -> void {
    ir[wp] = insn.F_CALL_L
    ir[wp + 1] = id
    for i in 2..insn.IR_W { ir[wp + i] = 0 }
}

// Box: allocate, pop the payload and store it. Array: allocate backing
// storage, keep it rooted across the header allocation, then initialize
// the header and consecutive elements. Record: install the descriptor;
// if parked, the caller pushes the identical pointer from rcx afterwards.
def constructor(ir: [long], pool: SizePool, at: long, wp: long) -> long {
    let w = insn.IR_W
    let p = at + 3 * w
    if p + w >= len(ir) || !allocation(ir, at) { return at }
    let parked = ir[p] == insn.F_PUSH_R && ir[p + 1] == insn.R_RAX && ir[p + 2] == 64
    if parked { p += w }
    let args = len(ir)
    if ir[p] == insn.F_MOV_R_R && ir[p + 1] == insn.R_RAX && ir[p + 2] == 64
        && ir[p + 3] == insn.R_RCX && ir[p + 4] == 64 {
        let tag = p + w
        let store = tag + w
        if store >= len(ir) || ir[tag] != insn.F_LEA_P_R || ir[tag + 1] != -1 || ir[tag + 2] != -1
            || ir[tag + 6] != insn.R_RAX || ir[tag + 7] != 64
            || !store_word(ir, store, insn.R_RAX, insn.R_RCX) || ir[store + 6] != 0 { return at }
        p = store + w
    } else if parked {
        if !allocation(ir, p) { return at }
        parked = false
        p += 3 * w
        if p >= len(ir) || ir[p] != insn.F_POP_R || ir[p + 2] != 64 { return at }
        let data = ir[p + 1]
        if data != insn.R_RDX && data != insn.R_R11 { return at }
        p += w
        while p < len(ir) && p - at < 10 * w && (ir[p] == insn.F_MOV_I_D || ir[p] == insn.F_MOV_I_0)
            && ir[p + 2] == insn.R_RAX && ir[p + 3] == -1 && ir[p + 6] == -1 { p += w }
        if p >= len(ir) || !store_word(ir, p, data, insn.R_RAX) { return at }
        p += w
        args = p
        while p + w < len(ir) && p - args < 32 * w && ir[p] == insn.F_POP_R
            && ir[p + 1] == insn.R_RDX && ir[p + 2] == 64 && data == insn.R_R11
            && store_word(ir, p + w, insn.R_RDX, data) { p += 2 * w }
        if p < len(ir) && ir[p] == insn.F_OR_I_D && ir[p + 2] == data
            && ir[p + 3] == -1 && ir[p + 6] == -1 { p += w }
    } else {
        if ir[p] != insn.F_POP_R || ir[p + 1] != insn.R_RDX || ir[p + 2] != 64
            || !store_word(ir, p + w, insn.R_RDX, insn.R_RAX) { return at }
        args = p
        p += 2 * w
    }
    let id = outline_label(pool, ir, at, p, parked, args, 2)
    if id < 0 { return at }
    put_call(ir, wp, id)
    if parked {
        // Leave the replacement push as the next unread instruction.
        p -= w
        ir[p] = insn.F_PUSH_R
        ir[p + 1] = insn.R_RCX
        ir[p + 2] = 64
        for i in 3..w { ir[p + i] = 0 }
    }
    p
}

// A later argument can kill rax even when the instruction immediately
// following a push or a GP-to-SSE transfer does not. Read the same memory
// once, before the push changes rsp. MOVSD from memory clears the high
// lane just like MOVQ from a GP register.
def memory_arg(ir: [long], at: long) -> bool {
    let p = at + insn.IR_W
    if p >= len(ir) || ir[at + 6] != insn.R_RAX || ir[at + 7] != 64
        || ir[p + 1] != insn.R_RAX || ir[p + 2] != 64 { return false }
    let push = ir[p] == insn.F_PUSH_R
    if !push && !(ir[p] == insn.F_MOVQ_R_R && ir[p + 4] == 128) { return false }
    if !dead_rax(ir, p + insn.IR_W) { return false }
    if ir[at] == insn.F_MOV_0_R { ir[at + 4] = 0 }
    ir[at] = push ? insn.F_PUSH_M : insn.F_MOVSD_D_R
    ir[at + 6] = push ? 0 : ir[p + 3]
    ir[at + 7] = push ? 0 : 128
    true
}

// Small constants were already shortened to push/pop. Remove the round
// trip when the next push is the only use, or zero the register directly
// when subsequent instructions overwrite the flags.
def small_arg(ir: [long], at: long) -> long {
    let pop = at + insn.IR_W
    let next = pop + insn.IR_W
    if pop >= len(ir) || ir[pop] != insn.F_POP_R || ir[pop + 2] != 64 || ir[pop + 1] == insn.R_RSP { return 0 }
    let r = ir[pop + 1]
    if next < len(ir) && r == insn.R_RAX && ir[next] == insn.F_PUSH_R
        && ir[next + 1] == r && ir[next + 2] == 64 && dead_rax(ir, next + insn.IR_W) { return 2 }
    if ir[at + 1] != 0 || !dead_flags(ir, next) { return 0 }
    ir[at] = insn.F_XOR_R_R
    ir[at + 1] = r
    ir[at + 2] = 32
    ir[at + 3] = r
    ir[at + 4] = 32
    1
}

// The high half of the XMM register is untouched. A single movsd store
// writes the same low 64 bits; keep movq if rax is live or addresses memory.
def scalar_store(ir: [long], p: long) -> bool {
    let store = p + insn.IR_W
    if store >= len(ir) || ir[p + 2] != 128 || ir[p + 3] != insn.R_RAX || ir[p + 4] != 64
        || ir[store] != insn.F_MOV_R_D || ir[store + 1] != insn.R_RAX || ir[store + 2] != 64
        || ir[store + 3] == insn.R_RAX || ir[store + 4] == insn.R_RAX
        || !dead_rax(ir, store + insn.IR_W) { return false }
    ir[store] = insn.F_MOVSD_R_D
    ir[store + 1] = ir[p + 1]
    ir[store + 2] = 128
    true
}

// Fuse a frame-slot update only when neither the old nor the new rax
// value is needed. Memory add/sub sets the same flags, including overflow.
def frame_update(ir: [long], p: long, slot: long) -> bool {
    let op = p + insn.IR_W
    let store = op + insn.IR_W
    if store >= len(ir) || (ir[op] != insn.F_ADD_I_R && ir[op] != insn.F_SUB_I_R)
        || ir[op + 2] != insn.R_RAX || ir[op + 3] != 64
        || !store_word(ir, store, insn.R_RAX, insn.R_RBP) || ir[store + 6] != slot
        || !dead_rax(ir, store + insn.IR_W) { return false }
    ir[store] = ir[op] == insn.F_ADD_I_R ? insn.F_ADD_I_D : insn.F_SUB_I_D
    ir[store + 1] = ir[op + 1]
    ir[store + 2] = insn.R_RBP
    ir[store + 3] = -1
    ir[store + 4] = 1
    ir[store + 5] = slot
    ir[store + 6] = -1
    ir[store + 7] = 0
    true
}

// Only the runtime's non-returning traps may branch out of a leaf. Keep
// the compare, branch and dereference together, with the original flags
// and registers. Never move a call, a stack address or a location marker.
def checked_end(ir: [long], at: long) -> long {
    let start = at
    // A checked assignment restores the index and array after evaluating
    // the RHS. Include both pops: outline_label reads the same two words
    // above its return address, then RET $16 consumes them on success.
    if ir[at] == insn.F_POP_R {
        let array = at + insn.IR_W
        at += 2 * insn.IR_W
        if at >= len(ir) || ir[start + 1] != insn.R_RCX || ir[start + 2] != 64
            || ir[array] != insn.F_POP_R || ir[array + 1] != insn.R_RDX || ir[array + 2] != 64
            || ir[at] != insn.F_CMP_M_R || ir[at + 1] != insn.R_RDX { return start }
    }
    let jump = at + insn.IR_W
    let data = jump + insn.IR_W
    if data >= len(ir) { return start }
    if ir[at] == insn.F_TEST_R_R {
        if ir[at + 1] == insn.R_RAX && ir[at + 2] == 64 && ir[at + 3] == insn.R_RAX && ir[at + 4] == 64
            && ir[jump] == insn.F_JZ_L && lab.lname(ir[jump + 1]) == "y_opt_unwrap"
            && ir[data] == insn.F_MOV_0_R && ir[data + 1] == insn.R_RAX && ir[data + 2] == -1
            && ir[data + 5] == -1 && ir[data + 6] == insn.R_RAX && ir[data + 7] == 64 {
            return data + insn.IR_W
        }
        return start
    }
    let elem = data + insn.IR_W
    if elem >= len(ir) || ir[jump] != insn.F_JAE_L || lab.lname(ir[jump + 1]) != "y_oob"
        || ir[data] != insn.F_MOV_D_R || ir[data + 2] != -1 || ir[data + 4] != 16
        || ir[data + 5] != -1 || ir[data + 7] != 64 { return start }
    let base = ir[data + 1]
    if ir[at] == insn.F_CMP_M_R {
        if ir[at + 1] != base || ir[at + 2] != -1 || ir[at + 4] != 0 || ir[at + 5] != -1
            || ir[at + 6] != insn.R_RCX || ir[at + 7] != 64 { return start }
    } else if ir[at] != insn.F_CMP_I_R || ir[at + 2] != insn.R_RCX || ir[at + 3] != 64 { return start }
    let op = ir[elem]
    if base == insn.R_RAX && ir[data + 6] == insn.R_RAX && ir[elem + 1] == insn.R_RAX
        && ir[elem + 2] == insn.R_RCX && ir[elem + 4] == 0 && ir[elem + 5] == -1
        && (ir[elem + 6] == insn.R_RAX || ir[elem + 6] == insn.R_RCX)
        && (op == insn.F_MOV_M_R || op == insn.F_MOVZBQ_M_R || op == insn.F_MOVL_M_R || op == insn.F_LEA_M_R) {
        return elem + insn.IR_W
    }
    if base == insn.R_RDX && ir[data + 6] == insn.R_R11 && ir[elem + 1] == insn.R_RAX
        && ir[elem + 3] == insn.R_R11 && ir[elem + 4] == insn.R_RCX && ir[elem + 6] == 0 && ir[elem + 7] == -1
        && (op == insn.F_MOV_R_M || op == insn.F_MOVB_R_M || op == insn.F_MOVL_R_M || op == insn.F_MOVW_R_M) {
        return elem + insn.IR_W
    }
    start
}

// Scalar expression tails are register-only except for restoring saved
// operands. Read those in order under the return address and consume them
// with ret imm16, as for constructors. No scratch or extra FP operations.
// Register numbers 0 and 1 denote rax/rcx or xmm0/xmm1 by operand width.
def scalar_end(ir: [long], at: long) -> long {
    let p = at
    let ops = 0
    while p < len(ir) && p - at < 12 * insn.IR_W {
        let f = ir[p]
        if ir[p + 1] != 0 && ir[p + 1] != 1 { break }
        if f == insn.F_POP_R {
            if ir[p + 2] != 64 { break }
        } else {
            if ir[p + 3] != 0 && ir[p + 3] != 1 { break }
            if !(f == insn.F_MOVQ_R_R || f == insn.F_MOVSD_R_R || f == insn.F_CVTSI2SD_R_R
                || (f >= insn.F_DIVSD_R_R && f <= insn.F_UCOMISD_R_R)
                || (f >= insn.F_ADDSS_R_R && f <= insn.F_CVTSD2SS_R_R)
                || f == insn.F_MOVL_R_R || f == insn.F_MOVZBQ_R_R || f == insn.F_AND_R_R || f == insn.F_OR_R_R
                || f == insn.F_MOV_R_R || f == insn.F_CMP_R_R || f == insn.F_TEST_R_R || f == insn.F_XOR_R_R
                || f == insn.F_IMUL_R_R || f == insn.F_ADD_R_R || f == insn.F_SUB_R_R
                || (f >= insn.F_SETE_R && f <= insn.F_SETP_R)) { break }
            ops++
        }
        p += insn.IR_W
    }
    if ops < 3 { return at }
    while ir[p - insn.IR_W] == insn.F_POP_R { p -= insn.IR_W }
    p
}

// LEAVE does both steps, including the full-width restore of rbp. Keep
// the explicit teardown for hardening: canary checks and scrubbing are
// inserted after this pass, using the mov as their anchor.
def teardown(ir: [long], at: long) -> bool {
    let pop = at + insn.IR_W
    pop < len(ir) && ir[at + 1] == insn.R_RBP && ir[at + 2] == 64
        && ir[at + 3] == insn.R_RSP && ir[at + 4] == 64
        && ir[pop] == insn.F_POP_R && ir[pop + 1] == insn.R_RBP && ir[pop + 2] == 64
}

// Jcc next; JMP other; next: can fall through on the original predicate.
// Complement the flag test, not the operands (notably for unordered FP).
// A long Jcc is still shorter than short Jcc + long JMP.
def branch_over_jump(ir: [long], at: long) -> bool {
    let jump = at + insn.IR_W
    let next = jump + insn.IR_W
    if next >= len(ir) || ir[jump] != insn.F_JMP_L || ir[next] != insn.IR_LABEL || ir[next + 1] != ir[at + 1] { return false }
    let f = ir[at]
    if f == insn.F_JE_L || f == insn.F_JZ_L { f = insn.F_JNE_L }
    else if f == insn.F_JNE_L || f == insn.F_JNZ_L { f = insn.F_JE_L }
    else if f == insn.F_JGE_L { f = insn.F_JL_L }
    else if f == insn.F_JL_L { f = insn.F_JGE_L }
    else if f == insn.F_JG_L { f = insn.F_JLE_L }
    else if f == insn.F_JLE_L { f = insn.F_JG_L }
    else if f == insn.F_JAE_L { f = insn.F_JB_L }
    else if f == insn.F_JB_L { f = insn.F_JAE_L }
    else if f == insn.F_JA_L { f = insn.F_JBE_L }
    else if f == insn.F_JBE_L { f = insn.F_JA_L }
    else if f == insn.F_JS_L { f = insn.F_JNS_L }
    else if f == insn.F_JNS_L { f = insn.F_JS_L }
    else if f == insn.F_JP_L { f = insn.F_JNP_L }
    else if f == insn.F_JNP_L { f = insn.F_JP_L }
    else { return false }
    ir[at] = f
    ir[at + 1] = ir[jump + 1]
    true
}

// Both the eager and streaming linkers own a compact, mutable body here.
def shrink(ir: [long], pool: SizePool) -> void {
    let cached = 0
    let aux = 0
    if !hard.mask {
        if !pool.debug {
            region {
                let plan = frame.cache_plan(ir)
                cached = plan.slot
                aux = plan.aux
            }
        }
        live.compact(ir, pool.debug, pool.cleanup, pool.code, cached, max(0, aux))
        tables.fold_tables(ir, pool.data, pool.text, pool.addresses)
    }
    let at = 0
    let wp = 0
    let slot = 0
    while at < len(ir) {
        let f = ir[at]
        let skip = 0
        if !hard.mask {
            let end = at
            if f == insn.F_CMP_M_R || f == insn.F_CMP_I_R || f == insn.F_TEST_R_R || f == insn.F_POP_R {
                end = checked_end(ir, at)
            }
            if end == at && (f == insn.F_MOVQ_R_R || f == insn.F_MOVSD_R_R || f == insn.F_CVTSI2SD_R_R
                || f == insn.F_TEST_R_R || f == insn.F_CMP_R_R || f == insn.F_MOV_R_R || f == insn.F_IMUL_R_R) {
                end = scalar_end(ir, at)
            }
            if end > at {
                let id = outline_label(pool, ir, at, end, false, at, 5)
                if id >= 0 {
                    put_call(ir, wp, id)
                    wp += insn.IR_W
                    at = end
                    slot = 0
                    continue
                }
            }
        }
        if f == insn.F_MOV_D_R {
            let prior = slot
            slot = frame_load(ir, at)
            if slot != 0 && frame_update(ir, at, slot) {
                slot = 0
                at += 2 * insn.IR_W
                continue
            }
            if slot != 0 && slot == prior {
                at += insn.IR_W
                continue
            }
        } else if f == insn.F_MOV_R_D && store_word(ir, at, insn.R_RAX, insn.R_RBP) {
            slot = ir[at + 6]
        } else if slot && f == insn.F_PUSH_M && ir[at + 1] == insn.R_RBP
            && ir[at + 2] == -1 && ir[at + 4] == slot && ir[at + 5] == -1 {
            ir[at] = insn.F_PUSH_R
            ir[at + 1] = insn.R_RAX
            ir[at + 2] = 64
            for i in 3..insn.IR_W { ir[at + i] = 0 }
        } else if slot && f != insn.F_PUSH_I && f != insn.F_PUSH_M && f != insn.F_PUSH_R && f != insn.IR_LOC && !scalar_read(f) {
            slot = 0
        }
        if !hard.mask && !pool.debug && ((f >= insn.F_JE_L && f <= insn.F_JNS_L)
            || (f >= insn.F_JAE_L && f <= insn.F_JNP_L)) && branch_over_jump(ir, at) {
            skip = 1
        } else if !hard.mask && f == insn.F_MOV_R_R && teardown(ir, at) {
            ir[at] = insn.F_LEAVE
            for i in 1..insn.IR_W { ir[at + i] = 0 }
            skip = 1
        } else if (f == insn.F_MOV_D_R || f == insn.F_MOV_0_R || f == insn.F_MOV_P_R) && memory_arg(ir, at) {
            skip = 1
            slot = 0
        } else if f == insn.F_CMP_I_R && ir[at + 1] == 0 && ir[at + 3] == 64 {
            // Test sets identical condition codes for all IR predicates.
            ir[at] = insn.F_TEST_R_R
            ir[at + 1] = ir[at + 2]
            ir[at + 2] = 64
            ir[at + 3] = ir[at + 1]
            ir[at + 4] = 64
        } else if f == insn.F_MOVQ_R_R && scalar_store(ir, at) {
            at += insn.IR_W
            continue
        } else if f == insn.F_PUSH_I {
            let end = constructor(ir, pool, at, wp)
            if end > at {
                wp += insn.IR_W
                at = end
                slot = 0
                continue
            }
            skip = small_arg(ir, at)
            if skip { slot = 0 }
        } else if !hard.mask && f == insn.F_LEA_D_R && ir[at + 6] == insn.R_RDX {
            let start = at + insn.IR_W
            let end = copy_end(ir, start)
            let next = end > start ? indexed_copy(ir, pool, at, end, wp) : wp
            if next > wp {
                wp = next
                at = end
                continue
            }
        } else if f == insn.F_LEA_P_R && unit_address(ir, at) {
            skip = 1
        } else if f == insn.F_MOV_I_R && ir[at + 3] == 64 && ir[at + 2] != insn.R_RSP {
            let id = word_label(pool, ir[at + 1])
            if id >= 0 {
                at = load_word(ir, at, wp, id)
                wp += insn.IR_W
                continue
            }
        } else if f == insn.F_MOV_D_R && ir[at + 1] == insn.R_RAX && ir[at + 4] == 0 {
            let end = copy_end(ir, at)
            if end > at {
                put_call(ir, wp, copy_label(pool, ir, at, end))
                wp += insn.IR_W
                at = end
                continue
            }
        }
        if wp != at { for i in 0..insn.IR_W { ir[wp + i] = ir[at + i] } }
        at += (skip + 1) * insn.IR_W
        wp += insn.IR_W
    }
    while len(ir) > wp { ir.remove(len(ir) - 1) }
    if !hard.mask { outline.outline_body(ir, pool.code, pool.leaves) }
    if cached || aux { frame.cache_frame(ir, cached, aux) }
}

export { SizePool, new_pool, count_word, shrink, dead_rax };
