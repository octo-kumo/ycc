// Online outliner for the final x64 size link. The encoder consumes a
// body before the next one arrives: remember frequencies, not bodies.
import op from "./ir.y";
import lab from "./labels.y";
import live from "./x64_live.y";

type SizeLeaf = { pattern: [long], label: long }
type LeafTable = {
    seen: [long], seeds: [long], leaves: { long => SizeLeaf }, group_end: long, position: long,
    ids: { long => long }, scratch: [long], gains: [long], plan: [long]
}

def new_table() -> LeafTable {
    { seen: [], seeds: [], leaves: {}, group_end: -1, position: 0, ids: {}, scratch: [], gains: [], plan: [] }
}

// Interning order differs between packed and source builds. Even a
// collision in the frequency table can change what gets emitted. Hash
// labels by first encounter in the link, never by process-local ID.
def link_id(t: LeafTable, id: long) -> long {
    if let some(n) = t.ids[id] { return n }
    let n = len(t.ids)
    t.ids[id] = n
    n
}

def hash_instruction(t: LeafTable, ir: [long], p: long, key: long) -> long {
    let wire = op.ir_layout(ir[p])
    key = ((key * 65599) ^ ir[p]) & 0xffffffff
    for i in 1..op.IR_W {
        let v = ir[p + i]
        if v >= 0 && i <= len(wire) && wire[i - 1] == 'l' { v = link_id(t, v) }
        key = ((key * 65599) ^ v) & 0xffffffff
    }
    key
}

// Only scalar scratch registers can change. Allow ordinary memory operands
// (including RIP relocations) but no stack operand other than a saved word.
// No branches, implicit stack effects or raw/directive boundaries.
// Also estimate the inline bytes: opcode, ModRM, prefixes and displacement.
def inline_bytes(ir: [long], p: long, seed: bool = false) -> long {
    let f = ir[p]
    if f >= op.IR_LABEL { return 0 }
    // A register argument supplied directly to a tail call need not
    // survive it. Only accept a frame address or push/pop immediate;
    // neither changes the stack depth at the jump.
    if p + op.IR_W < len(ir) && ir[p + op.IR_W] == op.F_CALL_L {
        if f == op.F_LEA_D_R && ir[p + 1] == op.R_RBP && ir[p + 2] == -1 && ir[p + 3] == 1
            && ir[p + 5] == -1 && ir[p + 6] == op.R_RDI && ir[p + 7] == 64 {
            return ir[p + 4] >= -128 && ir[p + 4] <= 127 ? 4 : 7
        }
        if f == op.F_POP_R && p >= op.IR_W && ir[p - op.IR_W] == op.F_PUSH_I
            && ir[p + 1] == op.R_RDI && ir[p + 2] == 64 { return 1 }
    }
    if f == op.F_POP_R || f == op.F_PUSH_R {
        // Most intermediate pushes change during local folding. Only
        // forecast a final register argument in the raw link scan.
        if seed && f == op.F_PUSH_R && (p + op.IR_W >= len(ir) || ir[p + op.IR_W] != op.F_CALL_L) { return 0 }
        return ir[p + 1] >= op.R_RAX && ir[p + 1] <= op.R_RDX && ir[p + 2] == 64 ? 1 : 0
    }
    if f == op.F_PUSH_I { return ir[p + 1] >= -128 && ir[p + 1] <= 127 ? 2 : 0 }
    if f == op.F_PUSH_M {
        if seed || ir[p + 1] == op.R_RSP || ir[p + 2] != -1 || ir[p + 3] != 1 { return 0 }
        let disp = ir[p + 4]
        if ir[p + 5] >= 0 { return ir[p + 1] == -1 && disp == 0 ? 6 : 0 }
        if ir[p + 1] < 0 { return 0 }
        if disp < -128 || disp > 127 { return 6 }
        return disp || ir[p + 1] == op.R_RBP ? 3 : 2
    }
    // Stop before the locked operations and LEAVE. Newly appended
    // forms need an explicit audit of their implicit effects.
    if f == op.F_ENDBR64 || f >= op.F_LOCK_XADD_R_0 { return 0 }
    let form = op.ir_form(f)
    if form.flags == "fb" || form.implicit & (1 << op.R_RSP) { return 0 }
    let size = 2
    let extra = 0
    for i in 0..len(form.kinds) {
        let k = form.kinds[i]
        let a = p + form.offsets[i]
        if k == op.O_REG {
            let r = ir[a]
            let width = ir[a + 1]
            if width == 128 {
                if r >= 6 && form.access[i] != "r" { return 0 }
                size = max(size, 4)
            } else {
                if r == op.R_RSP || (form.access[i] != "r" && r > op.R_RDX && r != op.R_R8
                    && r != op.R_R10 && r != op.R_R11) { return 0 }
                if width == 64 { size = max(size, 3) }
            }
        } else if k == op.O_MEM || k == op.O_MEM0 {
            if ir[a + 1] == op.R_RSP { return 0 }
            if ir[a] == op.R_RSP {
                if (f != op.F_MOV_D_R && f != op.F_MOV_0_R) || ir[a + 1] != -1 || ir[a + 4] != -1 { return 0 }
                if k == op.O_MEM && (ir[a + 3] < 0 || ir[a + 3] > 127) { return 0 }
            }
            let disp = k == op.O_MEM0 ? 0 : ir[a + 3]
            if ir[a + 4] >= 0 || disp < -128 || disp > 127 { extra += 4 }
            else if disp || ir[a] == op.R_RBP { extra++ }
            if ir[a + 1] >= 0 || ir[a] == op.R_RSP { extra++ }
        } else if k == op.O_IMM {
            // Unlike ALU immediates, a word store always carries imm32.
            if f == op.F_MOV_I_0 || f == op.F_MOV_I_D || f == op.F_MOV_I_M {
                size = 3
                extra += 4
            } else { extra += ir[a] >= -128 && ir[a] <= 127 ? 1 : 4 }
        } else { return 0 }
    }
    // enc_mov uses a byte, a zero-extending imm32, a sign-extending
    // imm32 or movabs. In particular a frame index in cl/dl costs two.
    if f == op.F_MOV_I_R {
        if ir[p + 3] == 8 { return ir[p + 2] < 4 ? 2 : 3 }
        if ir[p + 3] == 32 || (ir[p + 1] >= 0 && ir[p + 1] <= 4294967295) {
            return ir[p + 2] < 8 ? 5 : 6
        }
        return ir[p + 1] < -2147483648 || ir[p + 1] > 2147483647 ? 10 : 7
    }
    if f == op.F_MOVQ_R_R || f == op.F_CVTSI2SD_R_R || f == op.F_CVTTSD2SI_R_R { return 5 }
    size + extra
}

// The caller reserves the peak extra stack depth before CALL. Simulate
// the old rsp at helper rsp + base: a push lowers base before its store,
// a pop raises it after its load. The return address stays at offset zero.
// No call or safepoint intervenes before the slots hold their real values.
def emit_size_leaf(code: [long], t: LeafTable, ir: [long], at: long, end: long, peak: long) -> long {
    // Adjacent frameless leaves share a single empty PE unwind description.
    let name = len(code) == t.group_end ? "yL_size_leaf_" : "y_size_leaf_"
    let id = lab.lbl_new(name + len(code) as str)
    op.ir_push(code, op.IR_LABEL, id, 0, 0, 0, 0, 0, 0)
    let p = at
    let base = 8 + 8 * peak
    while p < end {
        let f = ir[p]
        if f == op.F_CALL_L {
            // Always last, with base == 8. The callee sees the original
            // return address followed immediately by the arguments.
            op.ir_push(code, op.F_JMP_L, ir[p + 1], 0, 0, 0, 0, 0, 0)
        } else if f == op.F_PUSH_R || f == op.F_PUSH_M {
            let r = ir[p + 1]
            if f == op.F_PUSH_M {
                r = op.R_RAX
                let load = ir[p + 5] >= 0 ? op.F_MOV_P_R : op.F_MOV_D_R
                op.ir_push(code, load, ir[p + 1], -1, 1, ir[p + 4], ir[p + 5], r, 64)
            }
            base -= 8
            op.ir_push(code, op.F_MOV_R_D, r, 64, op.R_RSP, -1, 1, base, -1)
        } else if f == op.F_PUSH_I {
            if p + op.IR_W < end && ir[p + op.IR_W] == op.F_POP_R {
                op.ir_push(code, op.F_MOV_I_R, ir[p + 1], ir[p + op.IR_W + 1], 64, 0, 0, 0, 0)
                p += op.IR_W
            } else {
                base -= 8
                op.ir_push(code, op.F_MOV_I_D, ir[p + 1], op.R_RSP, -1, 1, base, -1, 0)
            }
        } else if f == op.F_POP_R {
            op.ir_push(code, op.F_MOV_D_R, op.R_RSP, -1, 1, base, -1, ir[p + 1], 64)
            base += 8
        } else if (f == op.F_MOV_D_R || f == op.F_MOV_0_R) && ir[p + 1] == op.R_RSP {
            let off = f == op.F_MOV_D_R ? ir[p + 4] : 0
            op.ir_push(code, op.F_MOV_D_R, op.R_RSP, -1, 1, base + off, -1, ir[p + 6], ir[p + 7])
        } else {
            for i in p..p + op.IR_W { code += ir[i] }
        }
        p += op.IR_W
    }
    if ir[end - op.IR_W] != op.F_CALL_L {
        let drop = base - 8
        op.ir_push(code, drop ? op.F_RET_I : op.F_RET, drop, 0, 0, 0, 0, 0, 0)
    }
    t.group_end = len(code)
    id
}

// Collisions can change a profitability decision, never instruction
// identity: compare all eight words including the label IDs.
def match_leaf(t: LeafTable, code: [long], ir: [long], at: long, end: long, key: long, peak: long) -> long {
    if let some(old) = t.leaves[key] {
        if len(old.pattern) != end - at { return -1 }
        for i in at..end { if old.pattern[i - at] != ir[i] { return -1 } }
        return old.label
    }
    let id = emit_size_leaf(code, t, ir, at, end, peak)
    t.leaves[key] = { pattern: ir[at:end], label: id }
    id
}

// Keep a bounded set of direct-mapped counters even on a stream of unique
// windows. Pack a 32-bit key, 22-bit instruction position, local repeat
// bit and 8-bit count. Ignore overlaps. Position wrap, like a collision,
// can change the estimate but never bypass match_leaf.
def leaf_hits(t: LeafTable, counts: [long], key: long, at: long, length: long, count: bool) -> long {
    let slot = (key ^ (key >> 16)) & (len(counts) - 1)
    let n = counts[slot]
    let hits = n >> 31 == key ? n & 255 : 0
    if count {
        let start = ((t.position + at) / op.IR_W) & 0x3fffff
        let distance = ((start - (n >> 9)) & 0x3fffff) * op.IR_W
        if !hits || distance >= length {
            let local = hits && distance <= at ? 256 : 0
            counts[slot] = (key << 31) | (start << 9) | local | min(255, hits + 1)
        }
        return 0
    }
    // Like a local repeat, two matches in the raw link scan may both
    // still be available. Never add the counts: a singleton seen by
    // both scans is still a singleton. Later rewrites may remove sites.
    if len(t.seeds) {
        let raw = t.seeds[slot]
        if raw >> 31 == key && (raw & 255) >= 2 { return max(hits, (raw & 255) + 1) }
    }
    if hits && (n & 256) { return hits + 1 }
    hits >= 5 ? hits : 0
}

def outline_body(ir: [long], code: [long], t: LeafTable, seed: bool = false) -> void {
    let w = op.IR_W
    // Only ordinary framed Y bodies. No rewriting the prologue, process
    // entry, or a frameless leaf. Stack slots are live above rsp.
    let at = w
    while at < len(ir) && ir[at] == op.IR_LOC { at += w }
    if at + 3 * w >= len(ir) || ir[0] != op.IR_LABEL { return }
    if ir[at] != op.F_PUSH_R || ir[at + 1] != op.R_RBP || ir[at + 2] != 64 { return }
    if ir[at + w] != op.F_MOV_R_R || ir[at + w + 1] != op.R_RSP || ir[at + w + 2] != 64 { return }
    if ir[at + w + 3] != op.R_RBP || ir[at + w + 4] != 64 { return }
    at += 2 * w
    if ir[at] == op.F_SUB_I_R && ir[at + 2] == op.R_RSP { at += w }
    while at < len(ir) && ir[at] == op.F_PUSH_R { at += w }
    let counts = seed ? t.seeds : t.seen
    if !len(counts) {
        let empty: [long] = [0; 262144]
        counts = empty
        if seed { t.seeds = counts } else { t.seen = counts }
    }
    // Overlapping windows in both scans share one hash and size estimate
    // per instruction. Reuse scratch without retaining the body itself.
    let info = t.scratch
    while len(info) <= len(ir) / w { info += 0; t.gains += 0; t.plan += 0 }
    t.gains[len(ir) / w] = 0
    let first = len(ir)
    let memory = false
    let p = at
    while p < len(ir) {
        let size = ir[p] == op.F_CALL_L ? 5 : inline_bytes(ir, p, seed)
        if size && ir[p] == op.F_PUSH_M { memory = true }
        // Labels and locations may separate the prologue's pushes. A
        // reservation needs an earlier non-push body instruction.
        if size && p < first && ir[p] != op.F_PUSH_R { first = p }
        info[p / w] = size ? (hash_instruction(t, ir, p, 0) << 8) | size : 0
        p += w
    }
    if memory { region { live.guard_pushes(ir, info) } }
    outline_scan(ir, t, counts, first, true)
    t.position += len(ir)
    if seed { return }
    outline_scan(ir, t, counts, first, false)
    apply_plan(ir, code, t, first)
    share_tails(ir, at, t)
}

// Count forwards, then plan backwards. At each instruction compare
// skipping it with taking a window plus the best saving after that window.
// A cheap prefix can otherwise hide a better match one instruction later.
def outline_scan(ir: [long], t: LeafTable, counts: [long], start: long, count: bool) -> void {
    let w = op.IR_W
    let at = count ? start : len(ir) - w
    while at >= start && at < len(ir) {
        let p = at
        let key = 0
        let bytes = 0
        let best = at
        let chosen = 0
        let depth = 0
        let peak = 0
        // Estimate overhead over the inline bytes: RET, longer stack
        // reads in place of pops, RET imm16 and materialized immediates.
        let penalty = 1
        let score = count ? 0 : t.gains[at / w + 1]
        while p < len(ir) && p - at < 12 * w {
            let f = ir[p]
            let tail = f == op.F_CALL_L
            // A tail jump cannot discard any unused stack reservation.
            if tail && (depth != peak || p == at) { break }
            let info = t.scratch[p / w]
            let size = info & 255
            if !size { break }
            let pair = f == op.F_PUSH_I && p + w < len(ir) && ir[p + w] == op.F_POP_R
            if f == op.F_PUSH_R || f == op.F_PUSH_M || (f == op.F_PUSH_I && !pair) {
                // Never extend the PE prologue or overwrite an incoming
                // word. A leading register push costs as much as its slot.
                if at == start || depth < 0 || (p == at && f == op.F_PUSH_R) { break }
                depth++
                peak = max(peak, depth)
                penalty += f == op.F_PUSH_R ? 4 : f == op.F_PUSH_M ? 6 : 7
            } else if f == op.F_POP_R {
                if p != at && ir[p - w] == op.F_PUSH_I { penalty += 2 }
                else { depth--; penalty += 4 }
            }
            bytes += size
            key = ((key * 65599) ^ (info >> 8)) & 0xffffffff
            p += w
            // A write to rdi must be followed by the tail jump.
            if (f == op.F_LEA_D_R && ir[p - w + 6] == op.R_RDI)
                || (f == op.F_POP_R && ir[p - w + 1] == op.R_RDI) { continue }
            // The reserved pushes plus CALL must fit in the old IR.
            // Never split a push-immediate/pop register load.
            if (bytes >= 10 || tail) && bytes > 5 + peak && !pair && f != op.F_PUSH_R && p > at + max(1, peak) * w {
                // An emitted leaf costs no more code even if its
                // frequency counter has since been evicted.
                let known = !count && key in t.leaves
                let hits = known ? 0 : leaf_hits(t, counts, key, at, p - at, count)
                if known || hits {
                    // Pay for the call, any reserved word, and a share
                    // of a new leaf. Charge an extra copy of its inline
                    // bytes for overlaps and already streamed-out sites.
                    let cost = known ? 0 : (2 * bytes + penalty + (depth < peak ? 2 : 0)) / hits
                    let gain = bytes - 5 - peak - cost + t.gains[p / w]
                    if gain > score {
                        score = gain
                        best = p
                        chosen = (key << 4) | peak
                    }
                }
            }
            if tail { break }
        }
        if count { at += w }
        else {
            t.gains[at / w] = score
            // Low byte: IR words (<= 12 * IR_W); next nibble: slots (<= 12).
            t.plan[at / w] = (chosen << 8) | (best - at)
            at -= w
        }
    }
}

def apply_plan(ir: [long], code: [long], t: LeafTable, at: long) -> void {
    let w = op.IR_W
    let wp = at
    while at < len(ir) {
        let plan = t.plan[at / w]
        if plan {
            let best = at + (plan & 255)
            let peak = (plan >> 8) & 15
            let id = match_leaf(t, code, ir, at, best, plan >> 12, peak)
            if id >= 0 {
                // Keep the final argument push when available. Only the
                // stack effect matters: the leaf overwrites every slot.
                let r = ir[best - 2 * w] == op.F_PUSH_R ? ir[best - 2 * w + 1] : op.R_RAX
                for _ in 0..peak {
                    ir[wp] = op.F_PUSH_R
                    ir[wp + 1] = r
                    ir[wp + 2] = 64
                    for i in 3..w { ir[wp + i] = 0 }
                    wp += w
                }
                ir[wp] = op.F_CALL_L
                ir[wp + 1] = id
                for i in 2..w { ir[wp + i] = 0 }
                at = best
                wp += w
                continue
            }
        }
        if wp != at { for i in 0..w { ir[wp + i] = ir[at + i] } }
        at += w
        wp += w
    }
    while len(ir) > wp { ir.remove(len(ir) - 1) }
}

// Only the last instruction and outgoing label are hashed. Compare every
// word while extending a hit backwards. Each matched instruction is then
// removed, so even unbounded runs take linear time in the body length.
def common_tail(ir: [long], start: long, at: long, end: long) -> long {
    let w = op.IR_W
    let p = at
    let bytes = 0
    while p > start {
        let f = ir[p - w]
        if f >= op.IR_LABEL || f == op.F_LEAVE { break }
        let form = op.ir_form(f)
        if f != op.F_CALL_L && (form.flags == "fb" || (len(form.kinds) && form.kinds[0] == op.O_LBL)) { break }
        let q = p - w
        while q < p && ir[q] == ir[end - at + q] { q++ }
        if q != p { break }
        p -= w
        // Even a short jump can grow by three bytes after retargeting.
        if bytes < 4 { bytes += f == op.F_CALL_L ? 5 : max(1, inline_bytes(ir, p)) }
    }
    bytes >= 4 ? at - p : 0
}

// Identical straight-line suffixes going to the same label may include
// pushes and calls. Jump into a later copy, with the original stack depth,
// rather than putting another return address between arguments. A run
// falling through to the label is also a candidate, but never redirected.
def share_tails(ir: [long], start: long, t: LeafTable) -> void {
    let w = op.IR_W
    let at = start
    let jumps = false
    while at < len(ir) {
        // Don't change source attribution or cross raw assembly.
        if ir[at] > op.IR_LABEL { return }
        if ir[at] == op.F_JMP_L { jumps = true }
        at += w
    }
    if !jumps { return }
    let runs: { long => long } = {}
    let joins: { long => long } = {}
    while at > start + w {
        at -= w
        if ir[at] != op.F_JMP_L && ir[at] != op.IR_LABEL { continue }
        let key = hash_instruction(t, ir, at - w, link_id(t, ir[at + 1]))
        if !(key in runs) { runs[key] = at; continue }
        let end = runs[key]!
        if ir[at] != op.F_JMP_L || ir[end + 1] != ir[at + 1] { continue }
        let drop = common_tail(ir, start, at, end)
        if !drop { continue }
        let match_at = end - drop
        if !(match_at in joins) {
            joins[match_at] = lab.lbl_new("yL_size_join_" + link_id(t, ir[1]) as str + "_" + match_at as str)
        }
        ir[at + 1] = joins[match_at]!
        while drop > 0 { at -= w; ir[at] = -1; drop -= w }
    }
    if !len(joins) { return }
    // Each inserted label follows at least one deleted instruction, so
    // forward compaction never overtakes the unread part of the body.
    let wp = start
    at = start
    while at < len(ir) {
        if ir[at] != -1 {
            if let some(id) = joins[at] {
                ir[wp] = op.IR_LABEL
                ir[wp + 1] = id
                for i in 2..w { ir[wp + i] = 0 }
                wp += w
            }
            if wp != at { for i in 0..w { ir[wp + i] = ir[at + i] } }
            wp += w
        }
        at += w
    }
    while len(ir) > wp { ir.remove(len(ir) - 1) }
}

export { LeafTable, new_table, hash_instruction, outline_body };
