// Lay out reusable local words before inline temporaries are resolved and
// before the unit is packed. A disp8 instead of disp32 saves three bytes per
// reference in either optimization mode. No instructions or slots are added
// or removed: the same permutation applies to every use, including reuse by
// disjoint blocks, initialization stores and cleanup paths.
import op from "./ir.y"

const SHORT_WORDS = 16

// Choose groups by references per word. At most 16 scans; ties prefer the
// original order. Stable-partition the winners to preserve adjacency within
// each reservation and disturb common instruction sequences as little as
// possible. A group straddling the boundary can make the old layout cheaper.
def layout(uses: [long], linked: [bool], offsets: [long]) -> bool {
    let count = 0
    while count < SHORT_WORDS {
        let best = 0
        let width = 1
        let weight = 0
        let i = 1
        while i < len(uses) {
            let start = i
            let sum = uses[i]
            i++
            while i < len(uses) && linked[i] { sum += uses[i]; i++ }
            let n = i - start
            if !offsets[start] && count + n <= SHORT_WORDS && sum * width > weight * n {
                best = start
                width = n
                weight = sum
            }
        }
        if !best { break }
        for j in best..best + width { offsets[j] = 1 }
        count += width
    }
    let gain = 0
    let next = 0
    for i in 1..len(uses) {
        if offsets[i] { next++; offsets[i] = -8 * next }
        else { count++; offsets[i] = -8 * count }
        if offsets[i] >= -8 * SHORT_WORDS { gain += uses[i] }
        if i <= SHORT_WORDS { gain -= uses[i] }
    }
    gain > 0
}

// Each negative LEA must correspond to a known reservation in emission
// order. An address taken by user code, raw text, indexed frame operands
// or an unexpected form leave the entire function unchanged. Positive
// offsets are incoming words or the still-symbolic inline area.
def pack_slots(ir: [long], slots: long, spans: [long]) -> void {
    if slots <= SHORT_WORDS { return; }
    let uses: [long] = []
    let linked: [bool] = []
    let offsets: [long] = []
    for _ in 0..slots + 1 { uses += 0; linked += false; offsets += 0 }
    let refs: [long] = []
    let span = 0
    let at = 0
    while at < len(ir) {
        let f = ir[at]
        if f == op.IR_TEXT { return; }
        if f < op.IR_LABEL {
            let form = op.ir_form(f)
            if form.implicit >= 0 && (form.implicit & (1 << op.R_RBP)) != 0 { return; }
            for i in 0..len(form.kinds) {
                let k = form.kinds[i]
                let p = at + form.offsets[i]
                if k == op.O_REG || k == op.O_IND {
                    if ir[p] == op.R_RBP && ir[p + 1] != 128 { return; }
                    continue
                }
                if k != op.O_MEM && k != op.O_MEM0 { continue }
                if ir[p + 1] == op.R_RBP { return; }
                if ir[p] != op.R_RBP { continue }
                if k != op.O_MEM || ir[p + 1] != -1 || ir[p + 4] != -1 { return; }
                let off = ir[p + 3]
                if off >= 0 { continue }
                if off < -8 * slots || off % 8 { return; }
                let word = off / -8
                if form.access[i] == "a" {
                    if span + 1 >= len(spans) || spans[span] != off { return; }
                    let n = spans[span + 1]
                    if n <= 0 || n > word { return; }
                    // Link adjacent words, not just the endpoints: different
                    // blocks can reserve partially overlapping ranges.
                    let first = word - n + 1
                    for j in first + 1..word + 1 { linked[j] = true }
                    span += 2
                }
                refs += p + 3
                uses[word]++
            }
        }
        at += op.IR_W
    }
    if span != len(spans) || !layout(uses, linked, offsets) { return; }
    for p in refs { ir[p] = offsets[ir[p] / -8] }
}

// The optimizer can only change the stack layout around an exact match
// for the compiler's frame setup and shared return sequence.
def frame_start(body: [long], tail: long) -> long {
    let w = op.IR_W
    let start = 0
    while start < tail && (body[start] == op.IR_LABEL || body[start] == op.IR_LOC) { start += w }
    if start + 2 * w > tail || body[start] != op.F_PUSH_R
    || body[start + 1] != op.R_RBP || body[start + 2] != 64
    || body[start + w] != op.F_MOV_R_R || body[start + w + 1] != op.R_RSP
    || body[start + w + 2] != 64 || body[start + w + 3] != op.R_RBP
    || body[start + w + 4] != 64 { return -1 }
    start
}

def return_tail(body: [long]) -> long {
    let w = op.IR_W
    let at = len(body) - 3 * w
    if at >= w && body[at] == op.F_MOV_R_R
    && body[at + 1] == op.R_RBP && body[at + 2] == 64
    && body[at + 3] == op.R_RSP && body[at + 4] == 64
    && body[at + w] == op.F_POP_R
    && body[at + w + 1] == op.R_RBP && body[at + w + 2] == 64
    && (body[at + 2 * w] == op.F_RET || body[at + 2 * w] == op.F_RET_I) { return at }
    return -1
}

// RBX and R14 are nonvolatile in the hosted x64 ABI. Keep a frequently
// read immutable argument in RBX (the original word is still a GC root)
// and use R14 as a base for the 32 words beyond RBP's disp8 range, or
// a second hot argument. Positive offsets load words; negative offsets
// form addresses. Zero leaves the corresponding register untouched.
// Each save before the ordinary frame shifts all incoming words (including
// hidden result and closure pointers) by eight, but no local. Record those
// references before the final-link outliner can hide any of them.
const CACHE = 3
const WINDOW = -256
type FrameCache = { slot: long, aux: long }

def cache_plan(ir: [long]) -> FrameCache {
    let none_used: FrameCache = { slot: 0, aux: 0 }
    let w = op.IR_W
    let tail = return_tail(ir)
    if tail < 6 * w || ir[0] != op.IR_LABEL || ir[tail + 2 * w] != op.F_RET_I { return none_used }
    let start = w
    while start < tail && ir[start] == op.IR_LOC { start += w }
    if frame_start(ir, tail) != start { return none_used }
    let args = ir[tail + 2 * w + 1]
    // Word 14 is at +112. Leave room for the save without widening disp8.
    let gains: [long] = [0; 15]
    let last = (len(gains) - 1) * 8
    if args <= 0 || args % 8 || args > last - 8 { return none_used }
    let refs: [long] = []
    let at = start + 2 * w
    let deep = 0
    let large = ir[at] == op.F_SUB_I_R && ir[at + 2] == op.R_RSP && ir[at + 3] == 64 && ir[at + 1] > 128
    let room = true
    while at < tail {
        let f = ir[at]
        if f == op.IR_LABEL || f == op.IR_LOC { at += w; continue }
        // No other exit or teardown (including self-tail recursion),
        // raw text, register conflicts, or opaque frame addressing.
        if f >= op.IR_LABEL || f == op.F_JMP_IND { return none_used }
        let form = op.ir_form(f)
        if f != op.F_CALL_L && f != op.F_CALL_IND && form.implicit & ((1 << CACHE) | (1 << op.R_RBP) | (1 << op.R_R14)) { return none_used }
        for i in 0..len(form.kinds) {
            let p = at + form.offsets[i]
            let k = form.kinds[i]
            if k == op.O_REG || k == op.O_IND {
                if ir[p + 1] != 128 && (ir[p] == CACHE || ir[p] == op.R_RBP || ir[p] == op.R_R14) { return none_used }
            } else if k == op.O_MEM || k == op.O_MEM0 {
                if ir[p] == CACHE || ir[p + 1] == CACHE || ir[p + 1] == op.R_RBP
                    || ir[p] == op.R_R14 || ir[p + 1] == op.R_R14 { return none_used }
                if ir[p] != op.R_RBP { continue }
                if k != op.O_MEM || ir[p + 1] != -1 || ir[p + 2] != 1 || ir[p + 4] != -1 { return none_used }
                let off = ir[p + 3]
                if off % 8 { return none_used }
                if off < 0 {
                    // Copy destinations often disappear into indexed_copy.
                    if off < -128 && off >= WINDOW - 128 && !(f == op.F_LEA_D_R && ir[at + 6] == op.R_RDX) { deep++ }
                    continue
                }
                if off < 16 || off > last || form.access[i] != "r" { return none_used }
                if off == last { room = false }
                refs += p + 3
                if off > args + 8 { continue }
                // Estimate two bytes for a push, four for an adjacent
                // field access and one for an ordinary register copy.
                if f == op.F_PUSH_M { gains[off / 8] += 2 }
                if f == op.F_MOV_D_R && ir[at + 7] == 64 {
                    let next = at + w
                    let base = ir[at + 6] <= op.R_RDX && ir[next + 1] == ir[at + 6]
                    let field = ir[next] == op.F_MOV_D_R || ir[next] == op.F_PUSH_M || ir[next] == op.F_MOV_0_R
                    gains[off / 8] += base && field ? 4 : base && ir[next] == op.F_PUSH_R ? 2 : 1
                }
            }
        }
        at += w
    }
    let best = 0
    let second = 0
    for i in 2..len(gains) {
        if gains[i] > gains[best] { second = best; best = i }
        else if gains[i] > gains[second] { second = i }
    }
    // RBX costs six bytes. The window costs eleven; a short displacement
    // saves three, or two with a new REX prefix. A second argument costs
    // eight bytes but can save as little as half the estimate (push r14).
    let slot = gains[best] > 6
    let window = room && large && deep >= 8
    let pair = room && gains[second] > 16
    if !slot && !window { return none_used }
    let shift = slot && (window || pair) ? 16 : 8
    for p in refs { ir[p] += shift }
    { slot: slot ? best * 8 + shift : 0, aux: window ? WINDOW : pair ? second * 8 + shift : 0 }
}

// Only rebase surviving references. In particular indexed_copy retains
// the original frame offsets and the outliner can still match RBP loads.
def rebase(ir: [long], at: long) -> void {
    if ir[at] >= op.IR_LABEL { return }
    let form = op.ir_form(ir[at])
    for i in 0..len(form.kinds) {
        if form.kinds[i] != op.O_MEM { continue }
        let p = at + form.offsets[i]
        let off = ir[p + 3]
        if ir[p] == op.R_RBP && off < -128 && off >= WINDOW - 128 {
            ir[p] = op.R_R14
            ir[p + 3] = off - WINDOW
        }
    }
}

// Keep the standard prefix visible to the outliner. Insert the saves,
// initializers and reverse-order restores only after it has finished.
def cache_frame(ir: [long], off: long, aux: long) -> void {
    let w = op.IR_W
    let at = 3 * w
    if ir[at] == op.F_SUB_I_R && ir[at + 2] == op.R_RSP { at += w }
    let ret = len(ir) - w
    let extra = off && aux ? 2 * w : w
    for _ in 0..3 * extra { ir += 0 }
    let i = ret + w
    while i > w {
        i -= w
        if aux == WINDOW && i >= at { rebase(ir, i) }
        let dst = i + (i == ret ? 3 * extra : i >= at ? 2 * extra : extra)
        for j in 0..w { ir[dst + j] = ir[i + j] }
    }
    for j in 0..extra / w {
        let primary = off && !j
        let reg = primary ? CACHE : op.R_R14
        let src = primary ? off : aux
        let save = w + j * w
        let load = at + extra + j * w
        let restore = ret + 3 * extra - (j + 1) * w
        for k in 0..w {
            ir[save + k] = 0
            ir[restore + k] = 0
        }
        ir[save] = op.F_PUSH_R
        ir[restore] = op.F_POP_R
        ir[save + 1] = reg
        ir[restore + 1] = reg
        ir[save + 2] = 64
        ir[restore + 2] = 64
        ir[load] = src > 0 ? op.F_MOV_D_R : op.F_LEA_D_R
        ir[load + 1] = op.R_RBP
        ir[load + 2] = -1
        ir[load + 3] = 1
        ir[load + 4] = src
        ir[load + 5] = -1
        ir[load + 6] = reg
        ir[load + 7] = 64
    }
}

export { pack_slots, SHORT_WORDS, frame_start, return_tail, cache_plan, cache_frame, CACHE }
