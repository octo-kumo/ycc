// Scalar expression transfers on the private x64 link body. Keep the
// order of the memory reads and of both SSE operands (including for + and
// *: two NaNs can have different payloads). None of these moves set flags.
import op from "./ir.y";

def from_rax(ir: [long], p: long, x: long) -> bool {
    ir[p] == op.F_MOVQ_R_R && ir[p + 1] == op.R_RAX && ir[p + 2] == 64
        && ir[p + 3] == x && ir[p + 4] == 128
}

def to_rax(ir: [long], p: long, x: long) -> bool {
    ir[p] == op.F_MOVQ_R_R && ir[p + 1] == x && ir[p + 2] == 128
        && ir[p + 3] == op.R_RAX && ir[p + 4] == 64
}

def zero_extend_eax(ir: [long], p: long) -> bool {
    ir[p] == op.F_MOVL_R_R && ir[p + 1] == op.R_RAX && ir[p + 2] == 32
        && ir[p + 3] == op.R_RAX && ir[p + 4] == 32
}

// The consuming operation often returns its bits to rax. A comparison
// writes only al, but movzbq from that same byte discards the rest.
def scalar_kills_rax(ir: [long], p: long) -> bool {
    let w = op.IR_W
    let stop = min(len(ir), p + 8 * w)
    while p < stop {
        let f = ir[p]
        if f >= op.F_SETE_R && f <= op.F_SETP_R && ir[p + 1] == op.R_RAX && ir[p + 2] == 8 {
            p += w
            if p < stop && ir[p] >= op.F_SETE_R && ir[p] <= op.F_SETP_R && ir[p + 2] == 8 { p += w }
            return p < stop && ir[p] == op.F_MOVZBQ_R_R && ir[p + 1] == op.R_RAX && ir[p + 2] == 8
                && ir[p + 3] == op.R_RAX && ir[p + 4] == 64
        }
        if !(f == op.IR_LOC || (f >= op.F_ADDSS_R_R && f <= op.F_CVTSD2SS_R_R)
            || (f >= op.F_DIVSD_R_R && f <= op.F_UCOMISD_R_R) || f == op.F_SQRTSD_R_R
            || f == op.F_MOVSD_R_R || (f >= op.F_ADDSD_D_R && f <= op.F_UCOMISD_0_R)) {
            return op.ir_kills_reg(ir, p, op.R_RAX)
        }
        if op.ir_reads_reg(ir, p, op.R_RAX) { return false }
        p += w
    }
    false
}

// MOVL zero-extends the low single; MOVQ into an XMM also clears its
// upper 64 bits. Bypass both only if no bit above bit 31 can be observed
// before a full overwrite. In particular ADDSS preserves those bits.
// Labels can add predecessors, but no exits: we inspect fallthrough,
// never move an instruction across a label.
def high_dead(ir: [long], p: long, x: long) -> bool {
    let w = op.IR_W
    let stop = min(len(ir), p + 16 * w)
    while p < stop {
        let f = ir[p]
        if f == op.F_MOVQ_R_R {
            if ir[p + 2] == 128 && ir[p + 1] == x {
                if !to_rax(ir, p, x) || p + w >= stop || !zero_extend_eax(ir, p + w) { return false }
                p += w
            } else if ir[p + 4] == 128 && ir[p + 3] == x { return true }
        } else if f == op.F_MOVSD_D_R || f == op.F_MOVSD_0_R {
            if ir[p + 6] == x && ir[p + 7] == 128 { return true }
        } else if f == op.F_RET_I {
            // Only the callers are rewritten, not the outlined helpers.
            // Y functions using callee cleanup return in rax.
            return true
        } else if !(f == op.F_PUSH_R || f == op.F_POP_R || f == op.F_PUSH_M || f == op.F_MOV_D_R
            || f == op.F_MOV_I_R || f == op.F_MOVL_R_R || f == op.F_MOV_R_R || f == op.IR_LABEL
            || f == op.IR_LOC || (f >= op.F_ADDSS_R_R && f <= op.F_UCOMISS_R_R)) { return false }
        p += w
    }
    false
}

// No scalar IR instruction observes bits 127:64. Prove a straight path
// to a Y return (result in rax), rejecting even a possible use of xmm2.
const XMM_TMP = 2
def scalar_tail(ir: [long], p: long) -> bool {
    let stop = min(len(ir), p + 48 * op.IR_W)
    while p < stop {
        let f = ir[p]
        if f == op.F_RET_I { return true }
        if f != op.IR_LOC && f != op.IR_LABEL {
            if f >= op.IR_LABEL { return false }
            let form = op.ir_form(f)
            if form.flags != "fn" { return false }
            for i in 0..len(form.kinds) {
                let r = p + form.offsets[i]
                if form.kinds[i] == op.O_REG && ir[r + 1] == 128 && ir[r] == XMM_TMP { return false }
            }
        }
        p += op.IR_W
    }
    false
}

def frame_operand(ir: [long], p: long, x: long) -> bool {
    ir[p + 1] == op.R_RBP && ir[p + 2] == -1 && ir[p + 5] == -1
        && ir[p + 6] == x && ir[p + 7] == 128
}

def xmm_pair(ir: [long], p: long, src: long, dst: long) -> bool {
    ir[p + 1] == src && ir[p + 2] == 128 && ir[p + 3] == dst && ir[p + 4] == 128
}

// For a sum of products or a widened slot, compute the right operand
// directly in xmm1. Single-precision arithmetic needs a second source
// register; double-precision arithmetic already uses a memory operand.
def subtree(ir: [long], pop: long, next: long) -> long {
    let w = op.IR_W
    let end = pop - w
    if end < 3 * w || ir[end] != op.F_MOVSD_R_R || !xmm_pair(ir, end, op.R_XMM0, op.R_XMM1) { return -1 }
    let rhs = end - w
    let f = ir[rhs]
    let single = f >= op.F_ADDSS_R_R && f <= op.F_DIVSS_R_R
    if single {
        if !xmm_pair(ir, rhs, op.R_XMM1, op.R_XMM0) || ir[rhs - w] != op.F_MOVSD_D_R
            || !frame_operand(ir, rhs - w, op.R_XMM1) { return -1 }
        rhs -= 2 * w
    } else {
        if f >= op.F_ADDSD_D_R && f <= op.F_DIVSD_0_R && frame_operand(ir, rhs, op.R_XMM0) { rhs -= w }
        if ir[rhs] == op.F_CVTSS2SD_R_R && xmm_pair(ir, rhs, op.R_XMM0, op.R_XMM0) { rhs -= w }
    }
    if rhs < 2 * w || ir[rhs] != op.F_MOVSD_D_R || !frame_operand(ir, rhs, op.R_XMM0)
        || ir[rhs - w] != op.F_PUSH_R || ir[rhs - w + 1] != op.R_RAX || ir[rhs - w + 2] != 64 { return -1 }
    let lhs = rhs - 2 * w
    if zero_extend_eax(ir, lhs) {
        if !lhs || !high_dead(ir, next, op.R_XMM0) { return -1 }
        lhs -= w
    }
    if !to_rax(ir, lhs, op.R_XMM0) || !scalar_tail(ir, next) { return -1 }
    ir[rhs + 6] = op.R_XMM1
    if single {
        ir[rhs + w + 6] = XMM_TMP
        ir[end - w + 1] = XMM_TMP
        ir[end - w + 3] = op.R_XMM1
    } else {
        let p = rhs + w
        if p < end && ir[p] == op.F_CVTSS2SD_R_R {
            ir[p + 1] = op.R_XMM1
            ir[p + 3] = op.R_XMM1
            p += w
        }
        if p < end { ir[p + 6] = op.R_XMM1 }
    }
    for i in 0..end - rhs { ir[lhs + i] = ir[rhs + i] }
    lhs + end - rhs
}

// The right operand is a literal or a frame slot. No stack addressing,
// writes or left-register uses intervene. Put the left word directly in
// xmm0 instead of pushing it just to pop it back into rax.
def operands(ir: [long], pop: long, next: long) -> long {
    let w = op.IR_W
    let rhs = pop - w
    if rhs < w { return -1 }
    if from_rax(ir, rhs, op.R_XMM1) {
        rhs -= w
        if rhs < w || ir[rhs] != op.F_MOV_I_R || ir[rhs + 2] != op.R_RAX || ir[rhs + 3] != 64 { return -1 }
    } else if ir[rhs] != op.F_MOVSD_D_R || !frame_operand(ir, rhs, op.R_XMM1) { return -1 }
    let lhs = rhs - w
    if ir[lhs] == op.F_PUSH_M && ir[lhs + 1] != op.R_RSP && ir[lhs + 2] != op.R_RSP {
        ir[lhs] = op.F_MOVSD_D_R
        ir[lhs + 6] = op.R_XMM0
        ir[lhs + 7] = 128
    } else if ir[lhs] == op.F_PUSH_R && ir[lhs + 1] == op.R_RAX && ir[lhs + 2] == 64 {
        if lhs >= 2 * w && zero_extend_eax(ir, lhs - w) && to_rax(ir, lhs - 2 * w, op.R_XMM0)
            && high_dead(ir, next, op.R_XMM0) {
            for i in rhs..pop { ir[i - 3 * w] = ir[i] }
            return pop - 3 * w
        }
        ir[lhs] = op.F_MOVQ_R_R
        ir[lhs + 3] = op.R_XMM0
        ir[lhs + 4] = 128
    } else { return -1 }
    pop
}

// At a movq from rax, the prefix ends at wp and the unprocessed suffix
// starts at at + IR_W. Return the shorter prefix length, or -1 on a miss.
def transfer(ir: [long], wp: long, at: long) -> long {
    let w = op.IR_W
    let p = wp - w
    let next = at + w
    let x = ir[at + 3]
    if p < 0 || (x != op.R_XMM0 && x != op.R_XMM1)
        || !from_rax(ir, at, x) || !scalar_kills_rax(ir, next) { return -1 }
    let f = ir[p]
    if (f == op.F_MOV_D_R || f == op.F_MOV_0_R || f == op.F_MOV_P_R || f == op.F_MOV_M_R)
        && ir[p + 6] == op.R_RAX && ir[p + 7] == 64 {
        // A memory MOVSD reads exactly eight bytes and, like MOVQ from
        // a GPR, clears bits 127:64. Never widen a packed f32 load.
        ir[p] = f == op.F_MOV_0_R ? op.F_MOVSD_0_R : op.F_MOVSD_D_R
        ir[p + 6] = x
        ir[p + 7] = 128
        return wp
    }
    if f == op.F_POP_R && ir[p + 1] == op.R_RAX && ir[p + 2] == 64 && x == op.R_XMM0 {
        let end = operands(ir, p, next)
        if end >= 0 { return end }
        return subtree(ir, p, next)
    }
    if p >= w && zero_extend_eax(ir, p) && to_rax(ir, p - w, op.R_XMM0) && high_dead(ir, next, x) {
        if x == op.R_XMM0 { return p - w }
        ir[p - w] = op.F_MOVSD_R_R
        ir[p - w + 3] = x
        ir[p - w + 4] = 128
        return p
    };
    -1
}

// After frame omission, accept only two incoming words and straight-line
// double arithmetic. Assign each argument its own register. A register
// source needs a prior load; a stack source needs the original argument
// still in that register. Keep operand order, including for + and *.
def scalar_leaf(ir: [long], leaves: {long => [long]}) -> void {
    let w = op.IR_W
    let last = len(ir) - w
    if last < 4 * w || ir[0] != op.IR_LABEL || ir[last] != op.F_RET_I || ir[last + 1] != 16 { return }
    let end = last - w
    while end > 0 && (ir[end] == op.IR_LABEL || ir[end] == op.IR_LOC) { end -= w }
    if !to_rax(ir, end, op.R_XMM0) { return }
    let steps: [long] = []
    let loaded = 0
    let changed = 0
    let p = w
    while p < end {
        let a = p
        p += w
        let f = ir[a]
        if f == op.IR_LABEL || f == op.IR_LOC { continue }
        let src = ir[a + 1]
        let dst = ir[a + 3]
        if f == op.F_MOVSD_D_R || f == op.F_ADDSD_D_R || f == op.F_SUBSD_D_R || f == op.F_MULSD_D_R || f == op.F_DIVSD_D_R {
            if src != op.R_RSP || ir[a + 2] != -1 || ir[a + 3] != 1 || ir[a + 5] != -1 || ir[a + 7] != 128 { return }
            if ir[a + 4] != 8 && ir[a + 4] != 16 { return }
            src = ir[a + 4] == 16 ? 0 : 1
            if changed & (1 << src) { return }
            dst = ir[a + 6]
            if f == op.F_MOVSD_D_R {
                if dst != src { return }
                loaded |= 1 << dst
                continue
            }
            if f == op.F_ADDSD_D_R { f = op.F_ADDSD_R_R }
            else if f == op.F_SUBSD_D_R { f = op.F_SUBSD_R_R }
            else if f == op.F_MULSD_D_R { f = op.F_MULSD_R_R }
            else { f = op.F_DIVSD_R_R }
        } else if f < op.F_DIVSD_R_R || f > op.F_SUBSD_R_R || ir[a + 2] != 128 || ir[a + 4] != 128
            || src < 0 || src > 1 || !(loaded & (1 << src)) { return }
        if dst < 0 || dst > 1 || !(loaded & (1 << dst)) || len(steps) == 4 * w { return }
        changed |= 1 << dst
        op.ir_push(steps, f, src, 128, dst, 128, 0, 0, 0)
    }
    if loaded == 3 && (changed & 1) { leaves[ir[1]] = steps + ir[end:end + w] }
}

// Both arguments must come from MOVSD loads (zero high lane) and scalar
// arithmetic. Only the right expression moves: no writes, labels, live-in
// rax, or stack operands except frame words. Check address chains backwards.
def scalar_arg(ir: [long], push: long, right: bool) -> long {
    let w = op.IR_W
    if push < 2 * w || ir[push] != op.F_PUSH_R || ir[push + 1] != op.R_RAX || ir[push + 2] != 64
        || !to_rax(ir, push - w, op.R_XMM0) { return -1 }
    let p = push - w
    let load = false
    let uses_rax = false
    while p >= w && push - p < 16 * w {
        p -= w
        let f = ir[p]
        if f == op.IR_LOC { continue }
        if f == op.F_PUSH_R { return load && !uses_rax ? p : -1 }
        if f == op.F_MOV_D_R || f == op.F_MOV_0_R {
            if ir[p + 6] != op.R_RAX || ir[p + 7] != 64 { return -1 }
            uses_rax = false
        } else {
            if ir[p + 6] != op.R_XMM0 || ir[p + 7] != 128 { return -1 }
            load = f == op.F_MOVSD_D_R || f == op.F_MOVSD_0_R
            if !load && (f < op.F_ADDSD_D_R || f > op.F_DIVSD_0_R) { return -1 }
            if !right && load { return p }
        }
        if ir[p + 2] != -1 || ir[p + 3] != 1 || ir[p + 5] != -1 { return -1 }
        if ir[p + 1] == op.R_RAX { uses_rax = true }
        else if ir[p + 1] != op.R_RBP { return -1 }
    };
    -1
}

// Keep the left expression in xmm0 and compute the right in xmm1.
// The two transfers, two pushes and call leave room for at most four
// arithmetic operations plus the return transfer. Never grow the body.
def inline_pair(ir: [long], wp: long, steps: [long]) -> long {
    let w = op.IR_W
    let first = scalar_arg(ir, wp - w, true)
    if first < 0 || scalar_arg(ir, first, false) < 0 { return -1 }
    let p = first + w
    while p < wp - 2 * w {
        if ir[p] != op.IR_LOC && ir[p + 7] == 128 { ir[p + 6] = op.R_XMM1 }
        for i in 0..w { ir[p - 2 * w + i] = ir[p + i] }
        p += w
    }
    let end = wp - 4 * w
    for v in steps { ir[end] = v; end++ }
    end
}

// Run after size outlining: keep shared conversion helpers intact and
// fold only the unshared transfers left in the caller.
def fold_scalar(ir: [long], leaves: {long => [long]}) -> void {
    let at = 0
    let wp = 0
    while at < len(ir) {
        if ir[at] == op.F_CALL_L && len(leaves) {
            if let some(steps) = leaves[ir[at + 1]] {
                let end = inline_pair(ir, wp, steps)
                if end >= 0 { wp = end; at += op.IR_W; continue }
            }
        }
        if ir[at] == op.F_MOVQ_R_R && ir[at + 2] == 64 {
            let end = transfer(ir, wp, at)
            if end >= 0 { wp = end; at += op.IR_W; continue }
        }
        if wp != at { for i in 0..op.IR_W { ir[wp + i] = ir[at + i] } }
        wp += op.IR_W
        at += op.IR_W
    }
    while len(ir) > wp { ir.remove(len(ir) - 1) }
}

export { fold_scalar, scalar_leaf };
