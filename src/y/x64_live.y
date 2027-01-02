// Backward peepholes on a private x64 -Osize function, before outlining.
// Track only the three low scratch registers and arithmetic flags. A known
// forward edge joins its target's needs; a back edge or an opaque exit
// conservatively needs everything. No worklist or per-instruction tables.
import op from "./ir.y";
import lab from "./labels.y";
import frame from "./x64_frame.y";

const FLAGS = 8
const ALL = 15

// Stack-only helpers from rt/rt.y and the corresponding entries in
// native.STACK_ARGS from arch/prelude.s. None reads a scratch register
// or flags on entry; only rax is guaranteed overwritten on return.
const NUMERIC_PAIR = ["y_num_min", "y_num_max", "y_num_fmin", "y_num_fmax", "y_cast_float_int"]
const BINARY = ["y_str_eq", "y_str_cat", "y_str_join", "y_map_note_long", "y_map_reindex_long"]
const TERNARY = ["y_arr_push", "y_arr_push_pf", "y_arr_extend", "y_map_find_long", "y_map_find_str", "y_map_del_long",
    "y_str_slice", "y_str_app"]

// Only caller-pop helpers with this exact argument footprint. In
// particular a borrowed array header can make the cleanup much larger.
// Keep numeric operations direct rather than adding a second call.
def cleanup_bytes(name: str) -> long {
    if name in BINARY { return 16 }
    if name in TERNARY { return 24 }
    name == "y_arr_slice" ? 32 : 0
}

def bit(r: long) -> long { r >= 0 && r <= op.R_RDX ? 1 << r : 0 }

def before(ir: [long], at: long, live: long, targets: { long => long }) -> long {
    let f = ir[at]
    if f == op.IR_LABEL { targets[ir[at + 1]] = live; return live }
    if f == op.IR_LOC { return live }
    if f >= op.IR_LABEL { return ALL }
    if f == op.F_JMP_L { return targets[ir[at + 1]] ?? ALL }
    if f == op.F_CALL_L {
        let name = lab.lname(ir[at + 1])
        // Y calls take only stack arguments. The allocators take rdi and
        // overwrite all three scratch registers before any GC safepoint.
        if name.starts_with("yfn_") || name == "y_alloc" || name == "y_alloc_pf" { return 0 }
        // arch/regions.s: rdi points to the mark. Even the early exits
        // overwrite rax and flags, but may leave rcx and rdx untouched.
        if name == "y_region_auto_enter" || name == "y_region_tick" || name == "y_region_leave" {
            return live & ~(FLAGS | bit(op.R_RAX))
        }
        if name in NUMERIC_PAIR || name == "y_num_fabs" || name == "y_num_fclamp" || name == "y_long_tostr"
            || cleanup_bytes(name) { return live & ~bit(op.R_RAX) }
        return ALL
    }
    // Before outlining, only Y functions use callee cleanup (pops_args).
    // A scalar or the pointer to an inline result is returned in rax.
    if f == op.F_RET_I { return bit(op.R_RAX) }
    let form = op.ir_form(f)
    if form.flags == "fb" { return ALL }
    if form.flags == "fs" { live &= ~FLAGS }
    if form.flags == "fu" || form.flags == "fc" {
        live |= FLAGS
        if len(form.kinds) && form.kinds[0] == op.O_LBL { live |= targets[ir[at + 1]] ?? ALL }
    }
    if f == op.F_XOR_R_R && op.ir_self_xor(ir, at, ir[at + 1]) { return live & ~bit(ir[at + 1]) }
    // Accumulate inputs separately: a load may overwrite its own base.
    let reads = form.implicit & 7
    for i in 0..len(form.kinds) {
        let k = form.kinds[i]
        let p = at + form.offsets[i]
        if k == op.O_MEM || k == op.O_MEM0 {
            reads |= bit(ir[p]) | bit(ir[p + 1])
        } else if k == op.O_REG && ir[p + 1] != 128 {
            if form.access[i] != "w" { reads |= bit(ir[p]) }
            else if ir[p + 1] == 32 || ir[p + 1] == 64 { live &= ~bit(ir[p]) }
        }
    }
    live | reads
}

// Fold a single-use, adjacent load into the consuming instruction. No
// memory access is elided, duplicated, narrowed or moved past another one.
def consume(ir: [long], p: long, at: long, live: long) -> bool {
    let r = ir[p + 6]
    if ir[p + 7] != 64 || !(bit(r) & ~live) { return false }
    let f = ir[at]
    let zero = ir[p] == op.F_MOV_0_R
    // Keep the original stack argument at a block boundary. Elsewhere,
    // push the same word directly, including before allocator setup.
    if f == op.F_PUSH_R && ir[at + 1] == r && ir[at + 2] == 64 && ir[p + 1] != op.R_RSP && ir[p + 2] != op.R_RSP
    && at + op.IR_W < len(ir) && ir[at + op.IR_W] < op.IR_LABEL {
        ir[p] = op.F_PUSH_M
        if zero { ir[p + 4] = 0 }
        ir[p + 6] = 0
        ir[p + 7] = 0
    } else if f == op.F_CMP_R_R && ir[at + 1] == r && ir[at + 2] == 64 && ir[at + 3] != r && ir[at + 4] == 64 {
        ir[p] = op.F_CMP_M_R
        if zero { ir[p + 4] = 0 }
        ir[p + 6] = ir[at + 3]
    } else if (f == op.F_TEST_R_R && ir[at + 1] == r && ir[at + 2] == 64 && ir[at + 3] == r && ir[at + 4] == 64)
    || (f == op.F_CMP_I_R && ir[at + 2] == r && ir[at + 3] == 64) {
        // CMP $0 sets the same predicate flags as TEST r,r. The immediate
        // memory form uses the five address words starting at operand two.
        ir[p] = op.F_CMP_I_D
        for i in 0..5 { ir[p + 6 - i] = ir[p + 5 - i] }
        ir[p + 1] = f == op.F_TEST_R_R ? 0 : ir[at + 1]
        if zero { ir[p + 5] = 0 }
        ir[p + 7] = 0
    } else { return false }
    true
}

// Reverse a signed/equality compare only for a single adjacent predicate
// whose successors both discard flags. This puts a load on the source
// side of CMP, or avoids shuffling the two operands via a saved register.
def reversed(f: long) -> long {
    if f == op.F_JE_L || f == op.F_JNE_L || f == op.F_JZ_L || f == op.F_JNZ_L { return f }
    if f == op.F_JG_L { return op.F_JL_L }
    if f == op.F_JL_L { return op.F_JG_L }
    if f == op.F_JLE_L { return op.F_JGE_L }
    if f == op.F_JGE_L { return op.F_JLE_L }
    return -1
}

def compare_order(ir: [long], at: long, live: long) -> void {
    let w = op.IR_W
    let cmp = at - w
    let p = cmp - w
    if p < 0 || ir[cmp] != op.F_CMP_R_R || ir[cmp + 2] != 64 || ir[cmp + 4] != 64 { return }
    let left = ir[cmp + 3]
    let right = ir[cmp + 1]
    if left == right || !(bit(left) & ~live) { return }
    let branch = reversed(ir[at])
    if branch < 0 { return }
    if ir[p] == op.F_POP_R && ir[p + 1] == left && ir[p + 2] == 64 && p >= w
    && ir[p - w] == op.F_MOV_R_R && ir[p - w + 1] == left && ir[p - w + 2] == 64
    && ir[p - w + 3] == right && ir[p - w + 4] == 64 && bit(right) & ~live {
        // Swapping which register receives the pop already reverses
        // the operand values. Leave CMP's register numbers alone.
        ir[p - w] = -1
        ir[p + 1] = right
    } else if ir[p] == op.F_LEA_P_R || ir[p] == op.F_ADD_I_R {
        // Tag checks load the value before forming a RIP-relative
        // address (optionally adjusted past a descriptor). Delay the
        // load into CMP only if the address calculation is independent.
        if ir[p] == op.F_ADD_I_R {
            if ir[p + 2] != right || ir[p + 3] != 64 { return }
            p -= w
        }
        if p < w || ir[p] != op.F_LEA_P_R || ir[p + 1] != -1 || ir[p + 2] != -1
        || ir[p + 6] != right || ir[p + 7] != 64 || !bit(right) { return }
        p -= w
        if ir[p] != op.F_MOV_D_R || ir[p + 6] != left || ir[p + 7] != 64
        || ir[p + 1] == right || ir[p + 2] == right { return }
        ir[cmp] = op.F_CMP_M_R
        for i in 1..6 { ir[cmp + i] = ir[p + i] }
        ir[cmp + 6] = right
        ir[cmp + 7] = 64
        ir[p] = -1
    } else {
        if !(ir[p] == op.F_MOV_D_R || ir[p] == op.F_MOV_P_R || ir[p] == op.F_MOV_0_R)
        || ir[p + 6] != left || ir[p + 7] != 64 { return }
        ir[cmp + 1] = left
        ir[cmp + 3] = right
    }
    ir[at] = branch
}

// mov rax,rcx; load/pop rax; op rcx,rax -> load/pop rcx; op rcx,rax.
// Only commutative integer operations with identical defined flags.
// Do not redirect a load whose address needed the copy.
def commute(ir: [long], at: long, live: long) -> void {
    let load = at - op.IR_W
    let copy = load - op.IR_W
    if copy < 0 || live & bit(op.R_RCX) || ir[at + 1] != op.R_RCX || ir[at + 2] != 64
    || ir[at + 3] != op.R_RAX || ir[at + 4] != 64 || ir[copy] != op.F_MOV_R_R
    || ir[copy + 1] != op.R_RAX || ir[copy + 2] != 64 || ir[copy + 3] != op.R_RCX || ir[copy + 4] != 64 { return }
    if ir[load] == op.F_POP_R && ir[load + 1] == op.R_RAX && ir[load + 2] == 64 {
        ir[load + 1] = op.R_RCX
    } else if ir[load] == op.F_MOV_D_R && ir[load + 6] == op.R_RAX && ir[load + 7] == 64
    && ir[load + 1] != op.R_RCX && ir[load + 2] != op.R_RCX {
        ir[load + 6] = op.R_RCX
    } else { return }
    ir[copy] = -1
}

def fold(ir: [long], p: long, at: long, live: long) -> bool {
    let prev = ir[p]
    let f = ir[at]
    if prev == op.F_MOV_D_R || prev == op.F_MOV_0_R || prev == op.F_MOV_P_R {
        return consume(ir, p, at, live)
    }
    // Logical operations already set the same flags as TEST of the
    // full result. Arithmetic and shifts have different carry/overflow.
    if f == op.F_TEST_R_R && ir[at + 1] == ir[at + 3] && ir[at + 2] == 64 && ir[at + 4] == 64 {
        if (prev == op.F_AND_R_R || prev == op.F_OR_R_R || prev == op.F_XOR_R_R)
        && ir[p + 2] == 64 && ir[p + 3] == ir[at + 1] && ir[p + 4] == 64 { return true }
        if (prev == op.F_AND_I_R || prev == op.F_OR_I_R || prev == op.F_XOR_I_R)
        && ir[p + 2] == ir[at + 1] && ir[p + 3] == 64 { return true }
    }
    // A 32-bit XOR clears all 64 bits. Replace the push/pop immediate
    // only if no successor needs the incoming flags.
    if f == op.F_POP_R && prev == op.F_PUSH_I && ir[p + 1] == 0 && ir[at + 2] == 64
    && bit(ir[at + 1]) && !(live & FLAGS) {
        ir[p] = op.F_XOR_R_R
        ir[p + 1] = ir[at + 1]
        ir[p + 2] = 32
        ir[p + 3] = ir[at + 1]
        ir[p + 4] = 32
        return true
    }
    // A restored expression used only as a stack argument can stay put.
    if f == op.F_PUSH_R && ir[at + 2] == 64 && bit(ir[at + 1]) & ~live
    && prev == op.F_POP_R && ir[p + 1] == ir[at + 1] && ir[p + 2] == 64 {
        ir[p] = -1
        return true
    }
    // A left operand parked in rcx while the right one was loaded into
    // rax can stay in rax after the load becomes the compare's source.
    if f == op.F_CMP_M_R && prev == op.F_MOV_R_R && ir[p + 2] == 64 && ir[p + 4] == 64
    && ir[p + 3] == ir[at + 6] && ir[at + 7] == 64 && bit(ir[p + 3]) & ~live
    && ir[at + 1] != ir[p + 3] && ir[at + 2] != ir[p + 3] {
        let src = ir[p + 1]
        for i in 0..op.IR_W { ir[p + i] = ir[at + i] }
        ir[p + 6] = src
        return true
    }
    false
}

def frame_offset(ir: [long], p: long) -> long {
    if ir[p] == op.R_RBP && ir[p + 1] == -1 && ir[p + 2] == 1 && ir[p + 4] == -1 { return ir[p + 3] }
    0
}

// Like native.pop_thunk, forward the same words under a new return
// address. Keep a conventional frame across allocation and GC. LEAVE and
// RET imm16 preserve all helper results while dropping both sets of
// arguments. Wait for reuse before paying for a frame and PE unwind data.
def cleanup_label(dest: long, bytes: long, uses: {long => long}, code: [long]) -> long {
    let n = (uses[dest] ?? 0) + 1
    uses[dest] = n
    if n < 8 { return -1 }
    let id = lab.lbl_new("y_size_pop_" + lab.lname(dest))
    if n == 8 {
        op.ir_push(code, op.IR_LABEL, id, 0, 0, 0, 0, 0, 0)
        op.ir_push(code, op.F_PUSH_R, op.R_RBP, 64, 0, 0, 0, 0, 0)
        op.ir_push(code, op.F_MOV_R_R, op.R_RSP, 64, op.R_RBP, 64, 0, 0, 0)
        for i in 0..bytes / 8 {
            op.ir_push(code, op.F_PUSH_M, op.R_RBP, -1, 1, bytes + 8 - 8 * i, -1, 0, 0)
        }
        op.ir_push(code, op.F_CALL_L, dest, 0, 0, 0, 0, 0, 0)
        op.ir_push(code, op.F_LEAVE, 0, 0, 0, 0, 0, 0, 0)
        op.ir_push(code, op.F_RET_I, bytes, 0, 0, 0, 0, 0, 0)
    }
    id
}

const CLEANUP = -2
const POP_TWO = -3
const HIDDEN_LOC = -4

// ADD rsp has no tracked inputs. If its flags are dead, either mark it
// for the shared entry or discard the words in a dead scratch register.
// Defer emission until after liveness: we need the original call target.
def mark_cleanup(ir: [long], at: long, live: long) -> bool {
    let call = at - op.IR_W
    if call < 0 || live & FLAGS || ir[at + 2] != op.R_RSP || ir[at + 3] != 64 { return false }
    let bytes = ir[at + 1]
    if bytes == 8 {
        if ir[call] != op.F_CALL_L && ir[call] != op.F_CALL_IND { return false }
    } else {
        if bytes < 16 || ir[call] != op.F_CALL_L { return false }
        let name = lab.lname(ir[call + 1])
        if cleanup_bytes(name) == bytes { ir[at] = CLEANUP; return true }
        if bytes != 16 || !(name in NUMERIC_PAIR) { return false }
    }
    if (live & 7) == 7 { return false }
    ir[at] = bytes == 8 ? op.F_POP_R : POP_TWO
    ir[at + 1] = !(live & 2) ? op.R_RCX : !(live & 4) ? op.R_RDX : op.R_RAX
    ir[at + 2] = 64
    ir[at + 3] = 0
    true
}

// During compaction remember the frame word held in rax. A guard's
// fallthrough still has that word; its target label (or any other entry)
// clears the fact. Pushes write below the live frame. Reject other stores,
// calls, partial writes and opaque effects rather than guessing aliases.
def fallthrough(ir: [long], uses: {long => long}, code: [long]) -> void {
    let at = 0
    let wp = 0
    let slot = 0
    let hidden = 0
    while at < len(ir) {
        let p = at
        at += op.IR_W
        let f = ir[p]
        if f == -1 { continue }
        if f == HIDDEN_LOC { hidden += op.IR_W; continue }
        if f == POP_TWO {
            // Two one-byte pops fit only if a previous fold freed an IR
            // slot. Don't depend on extra .loc rows retained by packed std.
            if wp + hidden < p {
                ir[p] = op.F_POP_R
                for i in 0..op.IR_W { ir[wp + i] = ir[p + i] }
                wp += op.IR_W
            } else {
                ir[p] = op.F_ADD_I_R
                ir[p + 1] = 16
                ir[p + 2] = op.R_RSP
                ir[p + 3] = 64
            }
        } else if f == CLEANUP {
            // The adjacent direct call was just copied, even if earlier
            // folds shifted it. Leave cold sites on the original ABI.
            let target = wp - op.IR_W + 1
            let id = cleanup_label(ir[target], ir[p + 1], uses, code)
            if id >= 0 { ir[target] = id; continue }
            ir[p] = op.F_ADD_I_R
        }
        if f == op.F_MOV_D_R && ir[p + 6] == op.R_RAX && ir[p + 7] == 64 {
            let off = frame_offset(ir, p + 1)
            if off && off == slot { continue }
            slot = off
        } else if f == op.F_MOV_R_D && ir[p + 1] == op.R_RAX && ir[p + 2] == 64 {
            slot = frame_offset(ir, p + 3)
        } else if slot {
            if f == op.F_PUSH_M && frame_offset(ir, p + 1) == slot {
                ir[p] = op.F_PUSH_R
                ir[p + 1] = op.R_RAX
                ir[p + 2] = 64
                for i in 3..op.IR_W { ir[p + i] = 0 }
            } else if !(f == op.F_PUSH_I || f == op.F_PUSH_R || f == op.F_PUSH_M
                || f == op.F_CMP_R_R || f == op.F_CMP_I_R || f == op.F_CMP_I_D || f == op.F_CMP_M_R
                || f == op.F_TEST_R_R || (f >= op.F_JE_L && f <= op.F_JNS_L) || (f >= op.F_JAE_L && f <= op.F_JNP_L)
                || ((f == op.F_MOV_D_R || f == op.F_MOV_0_R || f == op.F_LEA_P_R)
                && (ir[p + 6] == op.R_RCX || ir[p + 6] == op.R_RDX))) { slot = 0 }
        }
        if p != wp { for i in 0..op.IR_W { ir[wp + i] = ir[p + i] } }
        wp += op.IR_W
    }
    while len(ir) > wp { ir.remove(len(ir) - 1) }
}

// Replacements occupy the earlier instruction, so the next iteration
// computes the inputs of the replacement, not the discarded pair. Mark
// deleted forms -1 and compact once in the forward pass.
def backward(ir: [long], debug: bool, cached: long, second: long) -> void {
    let targets: { long => long } = {}
    let live = ALL
    let at = len(ir)
    while at > 0 {
        at -= op.IR_W
        // Packed std retains line markers even when the assembler will
        // ignore them. Don't let those split size-mode argument sequences.
        if !debug && ir[at] == op.IR_LOC { ir[at] = HIDDEN_LOC; continue }
        if ir[at] == -1 { continue }
        let f = ir[at]
        if f == op.F_ADD_I_R && mark_cleanup(ir, at, live) { continue }
        if f == op.F_ADD_R_R || f == op.F_OR_R_R || f == op.F_AND_R_R || f == op.F_IMUL_R_R || f == op.F_XOR_R_R {
            commute(ir, at, live)
        } else if at >= 2 * op.IR_W && ir[at - op.IR_W] == op.F_CMP_R_R && reversed(f) >= 0 {
            let edges = live | (targets[ir[at + 1]] ?? ALL)
            if !(edges & FLAGS) { compare_order(ir, at, edges) }
        }
        if at >= op.IR_W && fold(ir, at - op.IR_W, at, live) {
            ir[at] = -1
            continue
        }
        if cached { cache_use(ir, at, live, cached, frame.CACHE) }
        if second { cache_use(ir, at, live, second, op.R_R14) }
        live = before(ir, at, live, targets)
    }
}

def compact(ir: [long], debug: bool, uses: { long => long }, code: [long], cached: long = 0, second: long = 0) -> void {
    region { backward(ir, debug, cached, second) }
    fallthrough(ir, uses, code)
}

// The outliner needs rax to move a memory argument into a reserved
// stack slot. Clear candidate entries where that would change a live
// value. Check the final body, including calls introduced by shrink.
def guard_pushes(ir: [long], info: [long]) -> void {
    let targets: { long => long } = {}
    let live = ALL
    let at = len(ir)
    while at > 0 {
        at -= op.IR_W
        if ir[at] == op.F_PUSH_M && live & bit(op.R_RAX) { info[at / op.IR_W] = 0 }
        live = before(ir, at, live, targets)
    }
}

// Use the cached pointer as a field address without moving or removing
// the field access itself. Reject a second use, e.g. mov %rax,8(%rax),
// including an index, implicit read or read-modify-write operand.
def redirect_base(ir: [long], at: long, r: long, reg: long) -> bool {
    if ir[at] >= op.IR_LABEL { return false }
    let form = op.ir_form(ir[at])
    for i in 0..len(form.kinds) {
        let p = at + form.offsets[i]
        if (form.kinds[i] == op.O_MEM || form.kinds[i] == op.O_MEM0) && ir[p] == r {
            ir[p] = reg
            if !op.ir_reads_reg(ir, at, r) { return true }
            ir[p] = r
        }
    }
    false
}

def cache_use(ir: [long], at: long, live: long, off: long, reg: long) -> void {
    let prev = at - op.IR_W
    if prev >= 0 && ir[prev] == op.F_MOV_D_R && ir[prev + 7] == 64 && frame_offset(ir, prev + 1) == off {
        let r = ir[prev + 6]
        if bit(r) && (!(live & bit(r)) || op.ir_writes_reg_full(ir, at, r)) && redirect_base(ir, at, r, reg) {
            ir[prev] = -1
        }
    }
    if (ir[at] != op.F_PUSH_M && ir[at] != op.F_MOV_D_R) || frame_offset(ir, at + 1) != off { return }
    if ir[at] == op.F_PUSH_M {
        ir[at] = op.F_PUSH_R
        for i in 3..op.IR_W { ir[at + i] = 0 }
    } else if ir[at + 7] == 64 {
        ir[at] = op.F_MOV_R_R
        ir[at + 3] = ir[at + 6]
        ir[at + 4] = 64
        for i in 5..op.IR_W { ir[at + i] = 0 }
    } else { return }
    ir[at + 1] = reg
    ir[at + 2] = 64
}

export { compact, guard_pushes };
