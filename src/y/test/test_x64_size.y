// Only a final -Osize link owns these sections; a cached body must never
// retain a reference to them or be mutated by their construction.
import target from "../target.y"
import tags from "../tags.y"
import arch from "../arch_x64.y"
import asm from "../asm.y"
import hard from "../harden.y"
import opt from "../optimize.y"
import ir from "../ir.y"
import lab from "../labels.y"
import small from "../x64_size.y"
import outline from "../x64_outline.y"

let end = [ir.F_RET, 0, 0, 0, 0, 0, 0, 0]
let loc = [ir.IR_LOC, 1, 12, 0, 0, 0, 0, 0]
let raw = [ir.IR_TEXT, 0, 0, 0, 0, 0, 0, 0]
let label = [ir.IR_LABEL, 7, 0, 0, 0, 0, 0, 0]
let save = [ir.F_PUSH_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
let kill = [ir.F_POP_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]

def copy_pair(off: long) -> [long] {
    [ir.F_MOV_D_R, ir.R_RAX, -1, 1, off, -1, ir.R_RCX, 64,
        ir.F_MOV_R_D, ir.R_RCX, 64, ir.R_RDX, -1, 1, off, -1]
}
let result = [ir.F_MOV_R_R, ir.R_RDX, 64, ir.R_RAX, 64, 0, 0, 0]

test shared_copy {
    let both = copy_pair(0) + copy_pair(8) + result
    let policy = opt.policy_for("x86-64", "size")
    assert opt.optimize_with(both, policy) == both
    let pool = small.new_pool()
    policy.pool = some(pool)
    let source = both + loc + both + end
    let code = opt.optimize_with(source, policy)
    assert source == both + loc + both + end
    assert code[0] == ir.F_CALL_L && code[1] == pool.code[1]
    assert code == code[:8] + loc + code[:8] + end
    assert pool.code[0] == ir.IR_LABEL && pool.code[8:] == both + end
    let streamed = opt.rewrite_body(source[:], policy, [], [])
    assert streamed == code && pool.code[8:] == both + end
    let longer = both[:32] + copy_pair(16) + result
    let other = opt.optimize_with(longer, policy)
    assert other[0] == ir.F_CALL_L && other[1] != code[1]
    assert pool.code[64:] == longer + end
}

test copy_barriers {
    let both = copy_pair(0) + copy_pair(8) + result
    let pool = small.new_pool()
    for barrier in [loc, raw, label, copy_pair(16)] {
        let code = copy_pair(0) + barrier + copy_pair(8) + result
        let src = code[:]
        small.shrink(code, pool)
        assert code == src
    }
    // Wrong scale, offsets, register widths, bases or result register.
    for pos in [1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15, 33, 34, 35, 36] {
        let code = both[:]
        code[pos] += 1
        let src = code[:]
        small.shrink(code, pool)
        assert code == src, pos as str
    }
    assert len(pool.code) == 0
    let previous = hard.mask
    hard.select(hard.CET)
    small.shrink(both[:], pool)
    hard.select(previous)
    assert pool.code[8] == ir.F_ENDBR64
}

test frame_teardown {
    let move = [ir.F_MOV_R_R, ir.R_RBP, 64, ir.R_RSP, 64, 0, 0, 0]
    let pop = [ir.F_POP_R, ir.R_RBP, 64, 0, 0, 0, 0, 0]
    let leave = [ir.F_LEAVE, 0, 0, 0, 0, 0, 0, 0]
    let pool = small.new_pool()
    for tail in [end, [ir.F_RET_I, 24, 0, 0, 0, 0, 0, 0], [ir.F_JMP_L, 7, 0, 0, 0, 0, 0, 0]] {
        let code = label + move + pop + tail
        small.shrink(code, pool)
        assert code == label + leave + tail
    }
    for barrier in [label, loc, raw] {
        let code = move + barrier + pop
        small.shrink(code, pool)
        assert code == move + barrier + pop
    }
    for i in [1, 2, 3, 4, 9, 10] {
        let code = move + pop
        code[i]++
        let original = code[:]
        small.shrink(code, pool)
        assert code == original
    }
    let previous = hard.mask
    hard.select(hard.CANARY)
    let code = move + pop + end
    small.shrink(code, pool)
    hard.select(previous)
    assert code == move + pop + end
}

test indexed_frame_arguments {
    let both = copy_pair(0) + copy_pair(8) + result
    let src = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, -1024, -1, ir.R_RAX, 64]
    let dst = [ir.F_LEA_D_R, ir.R_RBP, -1, 1, -2048, -1, ir.R_RDX, 64]
    let pool = small.new_pool()
    let policy = opt.policy_for("x86-64", "size")
    policy.pool = some(pool)
    let original = src + dst + both + end
    for _ in 0..5 {
        let code = opt.optimize_with(original, policy)
        assert code[:16] == src + dst && code[16] == ir.F_CALL_L
    }
    let code = opt.rewrite_body(original[:], policy, [], [])
    assert code[:16] == [ir.F_MOV_I_R, -128, ir.R_RCX, 8, 0, 0, 0, 0,
        ir.F_MOV_I_R, 0, ir.R_RDX, 8, 0, 0, 0, 0]
    assert code[16] == ir.F_CALL_L && code[24:] == end && code[17] != pool.code[1]
    assert pool.code[56:] == [ir.IR_LABEL, code[17], 0, 0, 0, 0, 0, 0,
        ir.F_MOVSBQ_R_R, ir.R_RCX, 8, ir.R_RCX, 64, 0, 0, 0,
        ir.F_MOV_M_R, ir.R_RBP, ir.R_RCX, 8, 0, -1, ir.R_RAX, 64,
        ir.F_MOVZBQ_R_R, ir.R_RDX, 8, ir.R_RDX, 64, 0, 0, 0,
        ir.F_LEA_M_R, ir.R_RBP, ir.R_RDX, 8, -2048, -1, ir.R_RDX, 64,
        ir.F_JMP_L, pool.code[1], 0, 0, 0, 0, 0, 0]
    let high = original[:]
    high[4] = 1016
    high[12] = -16
    let shifted = opt.optimize_with(high, policy)
    assert shifted[1] == 127 && shifted[9] == 254 && shifted[16:] == code[16:]
    assert original == src + dst + both + end
    for i in [9, 10, 11, 12, 13, 14, 15] {
        let wrong = original[:]
        wrong[i]++
        assert opt.optimize_with(wrong, policy)[:16] == wrong[:16]
    }
    // A different page needs a different reconstruction. Never fold a
    // source load across a branch target, or truncate an out-of-range one.
    let deep = dst[:]
    deep[4] = -2056
    for _ in 0..6 { code = opt.optimize_with(src + label + deep + both, policy) }
    assert code[:16] == src + label && code[17] == 255
    assert code[25] != shifted[17] && code[25] != pool.code[1]
    for offset in [-1032, 1024, 17] {
        let unscaled = src[:]
        unscaled[4] = offset
        assert opt.optimize_with(unscaled + deep + both, policy) == unscaled + code[16:]
    }
    let previous = hard.mask
    hard.select(hard.CANARY)
    let explicit = opt.optimize_with(original, policy)
    hard.select(previous)
    assert explicit[:16] == src + dst
}

test indexed_result_argument {
    let pool = small.new_pool()
    let addr = [ir.F_LEA_D_R, ir.R_RBP, -1, 1, -2040, -1, ir.R_RAX, 64]
    let src = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, 24, -1, ir.R_RAX, 64]
    let dst = [ir.F_LEA_D_R, ir.R_RBP, -1, 1, -2056, -1, ir.R_RDX, 64]
    let body = src + dst + copy_pair(0) + copy_pair(8) + result
    let code: [long] = []
    for _ in 0..6 {
        code = addr + save + body + end
        small.shrink(code, pool)
    }
    // The result may lie on a different page than the copy destination.
    let id = code[25]
    assert code == [ir.F_MOV_I_R, 3, ir.R_RCX, 8, 0, 0, 0, 0] + save + [
        ir.F_MOV_I_R, 255, ir.R_RDX, 8, 0, 0, 0, 0,
        ir.F_CALL_L, id, 0, 0, 0, 0, 0, 0] + end
    assert pool.code[57] == id && pool.code[88:] == [
        ir.F_LEA_M_R, ir.R_RBP, ir.R_RDX, 8, -4096, -1, ir.R_RDX, 64,
        ir.F_LEA_D_R, ir.R_RDX, -1, 1, 16, -1, ir.R_RCX, 64,
        ir.F_MOV_R_D, ir.R_RCX, 64, ir.R_RSP, -1, 1, 8, -1,
        ir.F_JMP_L, pool.code[1], 0, 0, 0, 0, 0, 0]
    for pos in [1, 2, 3, 4, 5, 6, 7, 9, 10] {
        let prefix = addr + save
        prefix[pos]++
        code = prefix + body + end
        small.shrink(code, pool)
        assert code[:16] == prefix, pos as str
    }
    for barrier in [loc, label, raw] {
        code = addr + save + barrier + body + end
        small.shrink(code, pool)
        assert code[:24] == addr + save + barrier
    }
}

def load(v: long) -> [long] { [ir.F_MOV_I_R, v, ir.R_RAX, 64, 0, 0, 0, 0] }

test pooled_words {
    let pool = small.new_pool()
    for value in [4294967295, -2147483648, 13] {
        for i in 0..4 { small.count_word(pool, load(value), 0) }
        assert !(value in pool.uses)
    }
    for value in [4294967296, -2147483649, -9223372036854775808] {
        let one = load(value)
        for i in 0..2 { small.count_word(pool, one, 0) }
        small.shrink(one, pool)
        assert one == load(value)
        small.count_word(pool, one, 0)
        let body = one + save + kill + end
        small.shrink(body, pool)
        assert body[0] == ir.F_PUSH_M && body[8:] == kill + end
        let move = [ir.F_MOVQ_R_R, ir.R_RAX, 64, ir.R_XMM1, 128, 0, 0, 0]
        let fp = one + move + kill + end
        small.shrink(fp, pool)
        assert fp[0] == ir.F_MOVSD_D_R && fp[5] == body[5] && fp[6] == ir.R_XMM1
        assert fp[8:] == kill + end
    }
    assert len(pool.text) == 3 && len(pool.data) == 48
    assert pool.text[2] == ".quad -9223372036854775808"
}

test word_liveness {
    let pool = small.new_pool()
    let one = load(4611686018427387904)
    for i in 0..3 { small.count_word(pool, one, 0) }
    let read = [ir.F_PUSH_M, ir.R_RAX, -1, 1, 8, -1, 0, 0]
    let partial = [ir.F_MOV_I_R, 1, ir.R_RAX, 8, 0, 0, 0, 0]
    let fp = [ir.F_ADDSD_D_R, ir.R_RAX, -1, 1, 8, -1, ir.R_XMM0, 128]
    for barrier in [read, fp, partial, raw, label, save, end] {
        let tail = save + barrier + kill
        let body = one + tail
        small.shrink(body, pool)
        assert body[0] == ir.F_MOV_P_R && body[8:] == tail
    }
}

test adjusted_tag {
    let pool = small.new_pool()
    let tag = lab.lbl_new("ytt_test")
    let address = [ir.F_LEA_P_R, -1, -1, 1, 0, tag, ir.R_RDX, 64]
    let plus = [ir.F_ADD_I_R, 8, ir.R_RDX, 64, 0, 0, 0, 0]
    let cmp = [ir.F_CMP_R_R, ir.R_RDX, 64, ir.R_RAX, 64, 0, 0, 0]
    let code = address + plus + loc + cmp
    small.shrink(code, pool)
    assert lab.lname(code[5]) == "ytt_test+8" && code[8:] == loc + cmp
    let carry = [ir.F_JB_L, tag, 0, 0, 0, 0, 0, 0]
    for barrier in [label, raw, carry, end] {
        let source = address + plus + barrier + cmp
        let copy = source[:]
        small.shrink(copy, pool)
        assert copy == source
    }
}

test frame_reload {
    let pool = small.new_pool()
    let base = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, -16, -1, ir.R_RAX, 64]
    let field = [ir.F_PUSH_M, ir.R_RAX, -1, 1, 8, -1, 0, 0]
    let code = base + field + loc + base + field + base
    small.shrink(code, pool)
    assert code == base + field + loc + field
    let fp = [ir.F_ADDSD_D_R, ir.R_RAX, -1, 1, 8, -1, ir.R_XMM0, 128]
    let add = base + fp + base + fp
    small.shrink(add, pool)
    assert add == base + fp + fp
    let store = [ir.F_MOV_R_D, ir.R_RCX, 64, ir.R_RBP, -1, 1, -16, -1]
    let stack = base[:]
    stack[1] = ir.R_RSP
    for barrier in [store, stack, label, raw, kill] {
        let source = base + field + barrier + base
        let copy = source[:]
        small.shrink(copy, pool)
        assert copy == source
    }
    let moved = stack + field + stack
    small.shrink(moved, pool)
    assert moved == stack + field + stack
}

def alloc(n: long) -> [long] {
    [ir.F_PUSH_I, n, 0, 0, 0, 0, 0, 0,
        ir.F_POP_R, ir.R_RDI, 64, 0, 0, 0, 0, 0,
        ir.F_CALL_L, lab.lbl_new("y_alloc"), 0, 0, 0, 0, 0, 0]
}

def staged_literals(n: long, unit: bool) -> [long] {
    let code: [long] = []
    for i in 0..n {
        let id = lab.lbl_new((unit ? "ytt_" : "ystr_") + i as str)
        ir.ir_push(code, ir.F_LEA_P_R, -1, -1, 1, 0, id, ir.R_RAX, 64)
        if unit { ir.ir_push(code, ir.F_ADD_I_R, 8, ir.R_RAX, 64, 0, 0, 0, 0) }
        code += save
    }
    code
}

test literal_tables {
    let policy = opt.policy_for("x86-64", "size")
    let pool = small.new_pool()
    policy.pool = some(pool)
    let setup = alloc(64)
    let original = staged_literals(8, true) + setup + end
    let code = opt.optimize_with(original, policy)
    assert original == staged_literals(8, true) + setup + end
    assert code[:16] == [ir.F_MOV_I_R, 8, ir.R_RAX, 64, 0, 0, 0, 0,
        ir.F_LEA_P_R, -1, -1, 1, 0, pool.data[1], ir.R_RCX, 64]
    assert code[16] == ir.IR_LABEL && code[24:] == [
        ir.F_MOVSLQ_M_R, ir.R_RCX, ir.R_RAX, 4, -4, -1, ir.R_RDX, 64,
        ir.F_ADD_R_R, ir.R_RCX, 64, ir.R_RDX, 64, 0, 0, 0,
        ir.F_PUSH_R, ir.R_RDX, 64, 0, 0, 0, 0, 0,
        ir.F_DEC_R, ir.R_RAX, 64, 0, 0, 0, 0, 0,
        ir.F_JNZ_L, code[17], 0, 0, 0, 0, 0, 0] + setup + end
    let streamed = opt.rewrite_body(original[:], policy, [], [])
    assert streamed[13] == code[13] && streamed[17] != code[17]
    assert len(pool.text) == 8 && len(pool.data) == 72
    for i in 0..8 { assert pool.text[i] == ".long ytt_" + (7 - i) as str + "+8-y_size_table_0" }
    let strings = staged_literals(20, false) + [
        ir.F_MOV_I_R, 160, ir.R_RDI, 64, 0, 0, 0, 0] + setup[16:] + end
    small.shrink(strings, pool)
    assert strings[1] == 20 && strings[13] != code[13]
    assert len(pool.text) == 28 && pool.text[8] == ".long ystr_19-y_size_table_8"
}

test literal_barriers {
    let pool = small.new_pool()
    let pushes = staged_literals(8, true)
    for barrier in [raw, label, loc, save, end] {
        small.shrink(pushes + barrier + alloc(64), pool)
        small.shrink(pushes[:96] + barrier + pushes[96:] + alloc(64), pool)
    }
    for i in [1, 2, 3, 4, 6, 7, 9, 10, 11, 17, 18] {
        let wrong = pushes + alloc(64)
        wrong[i]++
        small.shrink(wrong, pool)
    }
    let other = alloc(64)
    other[17] = lab.lbl_new("y_not_alloc")
    small.shrink(pushes + other, pool)
    small.shrink(staged_literals(7, false) + alloc(56), pool)
    let previous = hard.mask
    hard.select(hard.CET)
    small.shrink(pushes + alloc(64), pool)
    hard.select(previous)
    assert !len(pool.text)
}

def name_arms() -> [long] {
    let code: [long] = []
    for i in 0..6 {
        let miss = lab.lbl_new("yL_miss_" + i as str)
        let join = lab.lbl_new("yL_join_" + i as str)
        ir.ir_push(code, ir.F_LEA_P_R, -1, -1, 1, 0, lab.lbl_new("ytt_" + i as str), ir.R_RDX, 64)
        ir.ir_push(code, ir.F_ADD_I_R, 8, ir.R_RDX, 64, 0, 0, 0, 0)
        ir.ir_push(code, ir.F_CMP_M_R, ir.R_RBP, -1, 1, -160, -1, ir.R_RDX, 64)
        ir.ir_push(code, ir.F_JNE_L, miss, 0, 0, 0, 0, 0, 0)
        ir.ir_push(code, ir.F_LEA_P_R, -1, -1, 1, 0, lab.lbl_new("ystr_" + i as str), ir.R_RAX, 64)
        ir.ir_push(code, ir.F_JMP_L, join, 0, 0, 0, 0, 0, 0)
        ir.ir_push(code, ir.IR_LABEL, miss, 0, 0, 0, 0, 0, 0)
    }
    ir.ir_push(code, ir.F_LEA_P_R, -1, -1, 1, 0, lab.lbl_new("ystr_default"), ir.R_RAX, 64)
    for i in 0..6 { ir.ir_push(code, ir.IR_LABEL, lab.lbl_new("yL_join_" + (5 - i) as str), 0, 0, 0, 0, 0, 0) }
    code
}

test enum_name_table {
    let pool = small.new_pool()
    let flags = [ir.F_SETNE_R, ir.R_RAX, 8, 0, 0, 0, 0, 0]
    let source = name_arms() + flags + end
    let body = source[:]
    small.shrink(body, pool)
    assert len(pool.text) == 13 && pool.text[0] == ".long ystr_default-y_size_table_0"
    assert pool.text[1] == ".long ytt_5+8-y_size_table_0" && pool.text[12] == ".long ystr_0-y_size_table_0"
    assert body[0] == ir.F_MOV_I_R && body[1] == 6
    assert body[56:64] == [ir.F_MOVSLQ_M_R, ir.R_RCX, ir.R_RAX, 8, -4, -1, ir.R_RDX, 64]
    assert body[72] == ir.F_JE_L && body[73] == body[97]
    assert body[104:112] == [ir.F_MOVSLQ_M_R, ir.R_RCX, ir.R_RAX, 8, 0, -1, ir.R_RAX, 64]
    // Scratch restored, original comparison and all join labels retained.
    assert body[128:] == [ir.F_POP_R, ir.R_R8, 64, 0, 0, 0, 0, 0,
        ir.F_POP_R, ir.R_RCX, 64, 0, 0, 0, 0, 0] + source[16:24] + source[344:]
}

test enum_name_barriers {
    let pool = small.new_pool()
    let arms = name_arms()
    let extra = [ir.F_JMP_L, arms[25], 0, 0, 0, 0, 0, 0]
    let taken = [ir.F_LEA_P_R, -1, -1, 1, 0, lab.lbl_new("yL_miss_2+8"), ir.R_RAX, 64]
    for edge in [raw, extra, taken] { small.shrink(arms + edge, pool) }
    for barrier in [loc, label, raw] { small.shrink(arms[:56] + barrier + arms[56:], pool) }
    // Width, bias, slot, miss, result register, join and fallback.
    for i in [7, 9, 17, 18, 19, 20, 21, 22, 23, 25, 38, 41, 342] {
        let bad = arms[:]
        bad[i]++
        small.shrink(bad, pool)
    }
    assert !len(pool.text)
}

test constructor_stack {
    let pool = small.new_pool()
    let header = alloc(16) + save + alloc(32) + [
        ir.F_POP_R, ir.R_R11, 64, 0, 0, 0, 0, 0,
        ir.F_MOV_I_0, 2, ir.R_RAX, -1, 1, -1, -1, 0,
        ir.F_MOV_I_D, 2, ir.R_RAX, -1, 1, 8, -1, 0,
        ir.F_MOV_R_D, ir.R_R11, 64, ir.R_RAX, -1, 1, 16, -1]
    let pop = [ir.F_POP_R, ir.R_RDX, 64, 0, 0, 0, 0, 0]
    let first = [ir.F_MOV_R_M, ir.R_RDX, 64, ir.R_R11, -1, 1, 8, -1]
    let last = first[:]
    last[6] = 0
    let array = header + pop + first + pop + last
    let code = array + loc + array + array + end
    small.shrink(code, pool)
    let call = [ir.F_CALL_L, pool.code[1], 0, 0, 0, 0, 0, 0]
    assert code == array + loc + call + call + end
    let read = [ir.F_MOV_D_R, ir.R_RSP, -1, 1, 8, -1, ir.R_RDX, 64]
    let second = read[:]
    second[4] = 16
    assert pool.code[8:] == header + read + first + second + last + [ir.F_RET_I, 16, 0, 0, 0, 0, 0, 0]
    let box = alloc(8) + pop + [ir.F_MOV_R_D, ir.R_RDX, 64, ir.R_RAX, -1, 1, 0, -1]
    let boxes = box + box + end
    small.shrink(boxes, pool)
    assert boxes[:len(box)] == box && boxes[len(box)] == ir.F_CALL_L && boxes[len(box) + 1] != call[1]
    assert pool.code[len(pool.code) - 7] == 8
}

test descriptor_constructor {
    let pool = small.new_pool()
    let tag = lab.lbl_new("ytt_example")
    let assign = [ir.F_MOV_R_R, ir.R_RAX, 64, ir.R_RCX, 64, 0, 0, 0,
        ir.F_LEA_P_R, -1, -1, 1, 0, tag, ir.R_RAX, 64,
        ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RCX, -1, 1, 0, -1]
    let one = alloc(24) + save + assign
    let scratch = one[:]
    small.shrink(scratch, pool)
    assert scratch == one && !len(pool.code)
    scratch[1] = 72
    let code = one + end
    small.shrink(code, pool)
    assert pool.code[8:] == alloc(24) + assign + end
    assert code[0] == ir.F_CALL_L && code[1] == pool.code[1]
    assert code[8:] == [ir.F_PUSH_R, ir.R_RCX, 64, 0, 0, 0, 0, 0] + end
    for barrier in [label, loc, raw] {
        let broken = alloc(24) + save + barrier + assign
        let copy = broken + broken
        small.shrink(copy, pool)
        assert copy == broken + broken
    }
    for pos in [9, 10, 25, 26, 33, 34, 35, 36, 41, 42, 46, 47, 49, 50, 51, 52, 53, 54, 55] {
        let broken = one[:]
        broken[pos] += 1
        let copy = broken + broken
        small.shrink(copy, pool)
        assert copy == broken + broken, pos as str
    }
}

test frame_consumers {
    let pool = small.new_pool()
    let base = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, -16, -1, ir.R_RAX, 64]
    let store = [ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RBP, -1, 1, -16, -1]
    let push = [ir.F_PUSH_M, ir.R_RBP, -1, 1, -16, -1, 0, 0]
    let code = store + loc + push + base + end
    small.shrink(code, pool)
    assert code == store + loc + save + end
    let update = base + [ir.F_ADD_I_R, 1, ir.R_RAX, 64, 0, 0, 0, 0] + store
    let inc = update + kill
    small.shrink(inc, pool)
    assert inc == [ir.F_ADD_I_D, 1, ir.R_RBP, -1, 1, -16, -1, 0] + kill
    let move = [ir.F_MOVQ_R_R, ir.R_XMM1, 128, ir.R_RAX, 64, 0, 0, 0]
    let fp = move + store + kill
    small.shrink(fp, pool)
    assert fp == [ir.F_MOVSD_R_D, ir.R_XMM1, 128, ir.R_RBP, -1, 1, -16, -1] + kill
    for barrier in [save, raw, label, end] {
        for pair in [move + store, update] {
            let copy = pair + barrier + kill
            small.shrink(copy, pool)
            assert copy == pair + barrier + kill
        }
    }
    let zero = [ir.F_CMP_I_R, 0, ir.R_RCX, 64, 0, 0, 0, 0]
    small.shrink(zero, pool)
    assert zero == [ir.F_TEST_R_R, ir.R_RCX, 64, ir.R_RCX, 64, 0, 0, 0]
}

test argument_setup {
    let pool = small.new_pool()
    let base = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, 16, -1, ir.R_RAX, 64]
    let other = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, 24, -1, ir.R_RCX, 64]
    let push = [ir.F_PUSH_M, ir.R_RBP, -1, 1, 16, -1, 0, 0]
    let code = base + save + other + kill
    small.shrink(code, pool)
    assert code == push + other + kill
    let move = [ir.F_MOVQ_R_R, ir.R_RAX, 64, ir.R_XMM0, 128, 0, 0, 0]
    let fp = base + move + other + kill
    small.shrink(fp, pool)
    assert fp == [ir.F_MOVSD_D_R, ir.R_RBP, -1, 1, 16, -1, ir.R_XMM0, 128] + other + kill
    let zero = [ir.F_PUSH_I, 0, 0, 0, 0, 0, 0, 0]
    let arg = zero + kill + save + other + kill
    small.shrink(arg, pool)
    assert arg == zero + other + kill
    let cmp = [ir.F_CMP_R_R, ir.R_RAX, 64, ir.R_RCX, 64, 0, 0, 0]
    let clear = zero + kill + other + cmp
    small.shrink(clear, pool)
    assert clear == [ir.F_XOR_R_R, ir.R_RAX, 32, ir.R_RAX, 32, 0, 0, 0] + other + cmp
    let dependent = other[:]
    dependent[1] = ir.R_RAX
    for barrier in [dependent, save, raw, label, end] {
        let original = base + save + barrier + kill
        let copy = original[:]
        small.shrink(copy, pool)
        assert copy == original
    }
    let carry = [ir.F_JB_L, 1, 0, 0, 0, 0, 0, 0]
    let flags = zero + kill + other + carry + cmp
    small.shrink(flags, pool)
    assert flags == zero + kill + other + carry + cmp
}

// Reuse a streaming scratch body and corrupt it between visits. Helpers
// must own their instructions and preserve the untouched caller tail.
def repeated(pool: small.SizePool, pattern: [long]) -> [long] {
    let code: [long] = []
    for i in 0..6 {
        code = pattern + end
        small.shrink(code, pool)
        if i == 0 { assert code == pattern + end; code[0] = ir.IR_TEXT }
    }
    code
}

test checked_leaves {
    let cmp = [ir.F_CMP_M_R, ir.R_RAX, -1, 1, 0, -1, ir.R_RCX, 64]
    let trap = [ir.F_JAE_L, lab.lbl_new("y_oob"), 0, 0, 0, 0, 0, 0]
    let data = [ir.F_MOV_D_R, ir.R_RAX, -1, 1, 16, -1, ir.R_RAX, 64]
    let load = [ir.F_MOV_M_R, ir.R_RAX, ir.R_RCX, 8, 0, -1, ir.R_RAX, 64]
    let read = cmp + trap + data + load
    let write = [ir.F_CMP_I_R, 8, ir.R_RCX, 64, 0, 0, 0, 0] + trap + [
        ir.F_MOV_D_R, ir.R_RDX, -1, 1, 16, -1, ir.R_R11, 64,
        ir.F_MOV_R_M, ir.R_RAX, 64, ir.R_R11, ir.R_RCX, 8, 0, -1]
    let unwrap = [ir.F_TEST_R_R, ir.R_RAX, 64, ir.R_RAX, 64, 0, 0, 0,
        ir.F_JZ_L, lab.lbl_new("y_opt_unwrap"), 0, 0, 0, 0, 0, 0,
        ir.F_MOV_0_R, ir.R_RAX, -1, 1, -1, -1, ir.R_RAX, 64]
    for pattern in [read, write, unwrap] {
        let pool = small.new_pool()
        let code = repeated(pool, pattern)
        assert code == [ir.F_CALL_L, pool.code[1], 0, 0, 0, 0, 0, 0] + end
        assert pool.code[8:] == pattern + end
        let wrong = pattern[:]
        wrong[9] = lab.lbl_new("ordinary_branch")
        assert repeated(pool, wrong) == wrong + end
    }
    for pos in [1, 2, 6, 17, 18, 22, 25, 26, 30] {
        let broken = read[:]
        broken[pos] = ir.R_RSP
        assert repeated(small.new_pool(), broken) == broken + end
    }
    let previous = hard.mask
    hard.select(hard.CET)
    let protected = repeated(small.new_pool(), read)
    hard.select(previous)
    assert protected == read + end
}

test checked_assignment {
    let index = [ir.F_POP_R, ir.R_RCX, 64, 0, 0, 0, 0, 0]
    let array = [ir.F_POP_R, ir.R_RDX, 64, 0, 0, 0, 0, 0]
    let check = [ir.F_CMP_M_R, ir.R_RDX, -1, 1, 0, -1, ir.R_RCX, 64,
        ir.F_JAE_L, lab.lbl_new("y_oob"), 0, 0, 0, 0, 0, 0,
        ir.F_MOV_D_R, ir.R_RDX, -1, 1, 16, -1, ir.R_R11, 64,
        ir.F_MOV_R_M, ir.R_RAX, 64, ir.R_R11, ir.R_RCX, 8, 0, -1]
    let pool = small.new_pool()
    let code = repeated(pool, index + array + check)
    assert code == [ir.F_CALL_L, pool.code[1], 0, 0, 0, 0, 0, 0] + end
    assert pool.code[8:] == [ir.F_MOV_D_R, ir.R_RSP, -1, 1, 8, -1, ir.R_RCX, 64,
        ir.F_MOV_D_R, ir.R_RSP, -1, 1, 16, -1, ir.R_RDX, 64] + check + [ir.F_RET_I, 16, 0, 0, 0, 0, 0, 0]
    let direct = check + end
    small.shrink(direct, pool)
    assert direct[0] == ir.F_CALL_L && direct[1] != code[1]
    for prefix in [array + index, index + loc + array, index + array + label, index + raw + array] {
        let broken = prefix + check + end
        small.shrink(broken, pool)
        assert broken == prefix + direct
    }
    let wrong = index + array + check
    wrong[25] = lab.lbl_new("ordinary_branch")
    assert repeated(pool, wrong) == wrong + end
}

test frameless_groups {
    let pool = small.new_pool()
    let lhs = [ir.F_MOVQ_R_R, ir.R_RAX, 64, ir.R_XMM0, 128, 0, 0, 0]
    let add = [ir.F_ADDSD_R_R, ir.R_XMM1, 128, ir.R_XMM0, 128, 0, 0, 0]
    let first = repeated(pool, lhs + add + add)
    let second = repeated(pool, lhs + add + add + add)
    assert lab.lname(first[1]).starts_with("y_size_seq_")
    assert lab.lname(second[1]).starts_with("yL_size_seq_")
    let box = alloc(8) + [ir.F_POP_R, ir.R_RDX, 64, 0, 0, 0, 0, 0,
        ir.F_MOV_R_D, ir.R_RDX, 64, ir.R_RAX, -1, 1, 0, -1]
    let framed_call = repeated(pool, box)
    assert lab.lname(framed_call[1]).starts_with("y_size_new_")
    let third = repeated(pool, lhs + add + add + add + add)
    assert lab.lname(third[1]).starts_with("y_size_seq_")
}

test scalar_leaves {
    let rhs = [ir.F_MOVSD_R_R, ir.R_XMM0, 128, ir.R_XMM1, 128, 0, 0, 0]
    let lhs = [ir.F_MOVQ_R_R, ir.R_RAX, 64, ir.R_XMM0, 128, 0, 0, 0]
    let sub = [ir.F_SUBSD_R_R, ir.R_XMM1, 128, ir.R_XMM0, 128, 0, 0, 0]
    let expr = rhs + kill + lhs + sub
    let read = [ir.F_MOV_D_R, ir.R_RSP, -1, 1, 8, -1, ir.R_RAX, 64]
    let second = read[:]
    second[4] = 16
    let pool = small.new_pool()
    let code = repeated(pool, expr + expr)
    assert code == [ir.F_CALL_L, pool.code[1], 0, 0, 0, 0, 0, 0] + end
    assert pool.code[8:] == rhs + read + lhs + sub + rhs + second + lhs + sub + [ir.F_RET_I, 16, 0, 0, 0, 0, 0, 0]
    let stack = kill[:]
    stack[1] = ir.R_RSP
    let call = [ir.F_CALL_L, lab.lbl_new("yfn_test"), 0, 0, 0, 0, 0, 0]
    for barrier in [loc, label, raw, stack, call, save, read] {
        let broken = rhs + barrier + lhs + sub
        assert repeated(small.new_pool(), broken) == broken + end
    }
}

// Packed units may retain a location between the entry label and frame.
let framed = label + loc + [ir.F_PUSH_R, ir.R_RBP, 64, 0, 0, 0, 0, 0,
    ir.F_MOV_R_R, ir.R_RSP, 64, ir.R_RBP, 64, 0, 0, 0]

def frequent(pool: small.SizePool, body: [long]) -> [long] {
    let policy = opt.policy_for("x86-64", "size")
    policy.pool = some(pool)
    let source = framed + body + end
    let code: [long] = []
    for i in 0..10 {
        code = opt.rewrite_body(source[:], policy, [], [])
        assert code[:len(framed)] == framed
        if !i { code[len(framed)] = ir.IR_TEXT }
    }
    assert opt.optimize_with(source, policy) == code && source == framed + body + end
    code[len(framed):]
}

test link_order {
    // Packed and source compilations can intern the same referenced
    // labels in different orders. Both direct and memory forms must
    // receive the same frequency-table keys; literals are not labels.
    let a = outline.new_table()
    let b = outline.new_table()
    let call = [ir.F_CALL_L, 41, 0, 0, 0, 0, 0, 0]
    let other = call[:]
    other[1] = 99
    let first = outline.hash_instruction(a, call, 0, 0)
    assert first == outline.hash_instruction(b, other, 0, 0)
    let addr = [ir.F_LEA_P_R, -1, -1, 1, 8, 41, ir.R_RAX, 64]
    let relabel = addr[:]
    relabel[5] = 99
    assert outline.hash_instruction(a, addr, 0, first) == outline.hash_instruction(b, relabel, 0, first)
    assert outline.hash_instruction(b, addr, 0, first) != outline.hash_instruction(b, relabel, 0, first)
    assert outline.hash_instruction(a, load(41), 0, first) != outline.hash_instruction(b, load(99), 0, first)
}

test shared_call_tails {
    let branch = lab.lbl_new("yL_tail_else")
    let done = lab.lbl_new("yL_tail_done")
    let first = framed + [ir.F_JZ_L, branch, 0, 0, 0, 0, 0, 0]
    let other = [ir.IR_LABEL, branch, 0, 0, 0, 0, 0, 0]
    let last = [ir.IR_LABEL, done, 0, 0, 0, 0, 0, 0] + end
    let jump = [ir.F_JMP_L, done, 0, 0, 0, 0, 0, 0]
    let args = save + [ir.F_PUSH_I, 12, 0, 0, 0, 0, 0, 0,
        ir.F_CALL_L, lab.lbl_new("yfn_tail_sink"), 0, 0, 0, 0, 0, 0]
    let policy = opt.policy_for("x86-64", "size")
    policy.pool = some(small.new_pool())
    let source = first + args + jump + other + args + last
    let code = opt.optimize_with(source, policy)
    let join = code[len(first) + 1]
    assert join != done && join != branch
    assert code == first + [ir.F_JMP_L, join, 0, 0, 0, 0, 0, 0] + other
        + [ir.IR_LABEL, join, 0, 0, 0, 0, 0, 0] + args + last
    assert opt.rewrite_body(source[:], policy, [], []) == code
    assert source == first + args + jump + other + args + last
    let marked = first + args + loc + jump + other + args + last
    assert opt.optimize_with(marked, policy) == marked
    let plain = opt.policy_for("x86-64", "size")
    plain.pool = some(small.new_pool(false))
    let merged = opt.rewrite_body(marked[:], plain, [], [])
    assert merged == opt.optimize_with(source, plain)
    assert len(merged) == len(code) - ir.IR_W
    let previous = hard.mask
    hard.select(hard.CET)
    let protected = opt.optimize_with(source, policy)
    hard.select(previous)
    assert protected == source
    // Only exact suffixes, including their outgoing edges. Equal low
    // 32 bits on a movabs collide in the hash, but must not compare equal.
    let wrong = jump[:]
    wrong[1] = branch
    for suffix in [args + loc, args + label, args + raw, args + [ir.F_JNE_L, branch, 0, 0, 0, 0, 0, 0]] {
        let body = first + suffix + jump + other + suffix + last
        let copy = body[:]
        small.shrink(copy, small.new_pool())
        assert copy == body
    }
    for body in [first + args + wrong + other + args + last,
        first + load(4294967296) + jump + other + load(8589934592) + last] {
        let copy = body[:]
        small.shrink(copy, small.new_pool())
        assert copy == body
    }
}

test outlined_relocations {
    let pool = small.new_pool()
    let tag = [ir.F_LEA_P_R, -1, -1, 1, 0, lab.lbl_new("ytt_case_a"), ir.R_RDX, 64]
    let read = [ir.F_MOV_D_R, ir.R_RAX, -1, 1, -8, -1, ir.R_RCX, 64]
    let cmp = [ir.F_CMP_R_R, ir.R_RDX, 64, ir.R_RCX, 64, 0, 0, 0]
    let jump = [ir.F_JNE_L, lab.lbl_new("other_case"), 0, 0, 0, 0, 0, 0]
    let tail = jump + end
    let code = frequent(pool, read + tag + cmp + jump)
    assert code == [ir.F_CALL_L, pool.code[1], 0, 0, 0, 0, 0, 0] + tail
    assert pool.code[8:] == read + tag + cmp + end
    tag[5] = lab.lbl_new("ytt_case_b")
    let second = frequent(pool, read + tag + cmp + jump)
    assert second[0] == ir.F_CALL_L && second[1] != code[1] && second[8:] == tail
    assert pool.code[48:] == read + tag + cmp + end
    // Same low 32 bits in every word: a hit in the frequency table is
    // not proof of identity. Never substitute the other immediate.
    let first = load(4294967296) + tag
    let other = load(8589934592) + tag
    let shared = frequent(pool, first)
    assert shared[0] == ir.F_CALL_L
    assert frequent(pool, other) == other + end
}

test outlined_stack {
    let pool = small.new_pool()
    let peek = [ir.F_MOV_0_R, ir.R_RSP, -1, 1, -1, -1, ir.R_RCX, 64]
    let store = [ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RCX, -1, 1, 8, -1]
    let more = [ir.F_MOV_D_R, ir.R_RSP, -1, 1, 16, -1, ir.R_RDX, 64]
    let add = [ir.F_ADD_I_R, 8, ir.R_RAX, 64, 0, 0, 0, 0]
    let call = [ir.F_CALL_L, lab.lbl_new("yfn_consume"), 0, 0, 0, 0, 0, 0]
    let code = frequent(pool, peek + store + kill + more + add + call)
    assert code == [ir.F_CALL_L, pool.code[1], 0, 0, 0, 0, 0, 0] + call + end
    let top = [ir.F_MOV_D_R, ir.R_RSP, -1, 1, 8, -1, ir.R_RCX, 64]
    let pop = top[:]
    pop[6] = ir.R_RAX
    more[4] = 32
    assert pool.code[8:] == top + store + pop + more + add + [ir.F_RET_I, 8, 0, 0, 0, 0, 0, 0]
}

test outlined_tail {
    let pool = small.new_pool()
    let arg = [ir.F_PUSH_I, -7, 0, 0, 0, 0, 0, 0] + kill
    let left = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, 16, -1, ir.R_RCX, 64]
    let call = [ir.F_CALL_L, lab.lbl_new("yfn_last"), 0, 0, 0, 0, 0, 0]
    let code = frequent(pool, arg + left + call + save)
    assert code == [ir.F_CALL_L, pool.code[1], 0, 0, 0, 0, 0, 0] + save + end
    let jump = call[:]
    jump[0] = ir.F_JMP_L
    assert pool.code[8:] == load(-7) + left + jump
    // Evict the frequency counter. Reusing the existing leaf only
    // costs a call; it should not need a fresh run of matching sites.
    pool.leaves.seen = [0]
    let again = framed + arg + left + call + save + end
    small.shrink(again, pool)
    assert again == framed + code
}

test periodic_windows {
    let pool = small.new_pool()
    let pair = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, -136, -1, ir.R_RCX, 64,
        ir.F_MOV_R_D, ir.R_RCX, 64, ir.R_RAX, -1, 1, 8, -1]
    let code = framed[:]
    for _ in 0..6 { code += pair }
    code += end
    small.shrink(code, pool)
    // Longer overlapping windows aren't independently replaceable.
    assert pool.code[8:] == pair + end
    let expected = framed[:]
    for _ in 0..6 { expected += [ir.F_CALL_L, pool.code[1], 0, 0, 0, 0, 0, 0] }
    assert code == expected + end
}

test outline_barriers {
    let pool = small.new_pool()
    let left = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, -136, -1, ir.R_RCX, 64]
    let right = [ir.F_MOV_R_D, ir.R_RCX, 64, ir.R_RAX, -1, 1, 8, -1]
    let pop = [ir.F_POP_R, ir.R_RSP, 64, 0, 0, 0, 0, 0]
    let stack = [ir.F_MOV_D_R, ir.R_RSP, -1, 1, -8, -1, ir.R_RAX, 64]
    let addr = [ir.F_LEA_D_R, ir.R_RSP, -1, 1, 0, -1, ir.R_RAX, 64]
    let write = [ir.F_MOV_R_D, ir.R_RCX, 64, ir.R_RSP, -1, 1, 8, -1]
    let indirect = [ir.F_CALL_IND, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let branch = [ir.F_JNZ_L, label[1], 0, 0, 0, 0, 0, 0]
    for barrier in [loc, label, raw, save, pop, stack, addr, write, indirect, branch] {
        let body = left + barrier + right
        assert frequent(pool, body) == body + end
    }
    let previous = hard.mask
    hard.select(hard.CET)
    let protected = frequent(pool, left + right)
    hard.select(previous)
    assert protected == left + right + end && !len(pool.code)
}

test branch_fallthrough {
    let pool = small.new_pool(false)
    let miss = [ir.F_JMP_L, 9, 0, 0, 0, 0, 0, 0]
    for pair in [[ir.F_JE_L, ir.F_JNE_L], [ir.F_JG_L, ir.F_JLE_L], [ir.F_JL_L, ir.F_JGE_L],
        [ir.F_JA_L, ir.F_JBE_L], [ir.F_JB_L, ir.F_JAE_L], [ir.F_JP_L, ir.F_JNP_L], [ir.F_JS_L, ir.F_JNS_L]] {
        for j in 0..2 {
            let test_edge = [pair[j], label[1], 0, 0, 0, 0, 0, 0]
            let code = test_edge + miss + label + end
            small.shrink(code, pool)
            assert code == [pair[1 - j], miss[1], 0, 0, 0, 0, 0, 0] + label + end
        }
    }
    let zero = [ir.F_JZ_L, label[1], 0, 0, 0, 0, 0, 0]
    let code = zero + miss + label + end
    small.shrink(code, small.new_pool(true))
    assert code == zero + miss + label + end
    for barrier in [raw, label, save] {
        code = zero + barrier + miss + label + end
        small.shrink(code, pool)
        assert code == zero + barrier + miss + label + end
    }
    let other = [ir.IR_LABEL, 11, 0, 0, 0, 0, 0, 0]
    code = zero + miss + other + save + label + end
    small.shrink(code, pool)
    assert code == zero + miss + other + save + label + end
}

test branch_liveness {
    let pool = small.new_pool()
    let read = [ir.F_MOV_0_R, ir.R_RAX, -1, 1, -1, -1, ir.R_RAX, 64]
    let check = [ir.F_TEST_R_R, ir.R_RAX, 64, ir.R_RAX, 64, 0, 0, 0]
    let cmp = [ir.F_CMP_I_D, 0, ir.R_RAX, -1, 1, 0, -1, 0]
    let jump = [ir.F_JZ_L, label[1], 0, 0, 0, 0, 0, 0]
    let call = [ir.F_CALL_L, lab.lbl_new("yfn_dead"), 0, 0, 0, 0, 0, 0]
    let tail = jump + kill + label + call
    let source = read + check + tail
    let policy = opt.policy_for("x86-64", "size")
    policy.pool = some(pool)
    assert opt.optimize_with(source, policy) == cmp + tail
    assert opt.rewrite_body(source[:], policy, [], []) == cmp + tail
    assert source == read + check + tail
    let partial = [ir.F_MOV_I_R, 1, ir.R_RAX, 8, 0, 0, 0, 0]
    let implicit = [ir.F_CQO, 0, 0, 0, 0, 0, 0, 0]
    let index = [ir.F_MOV_M_R, ir.R_RDX, ir.R_RAX, 8, 0, -1, ir.R_RAX, 64]
    let runtime = [ir.F_CALL_L, lab.lbl_new("y_runtime"), 0, 0, 0, 0, 0, 0]
    // Either successor can keep the original load live. Back edges and
    // unknown destinations have no liveness summary and are barriers.
    for barrier in [save, raw, end, partial + save, implicit, index, runtime] {
        for edges in [jump + kill + label + barrier, jump + barrier + label + kill] {
            let code = read + check + edges + call
            small.shrink(code, pool)
            assert code == read + check + edges + call
        }
    }
    for prefix in [label, label[:0]] {
        let code = prefix + read + check + jump + call
        small.shrink(code, pool)
        assert code == prefix + read + check + jump + call
    }
}

test branch_direction {
    let pool = small.new_pool()
    let read = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, -136, -1, ir.R_RAX, 64]
    let compare = [ir.F_CMP_R_R, ir.R_RCX, 64, ir.R_RAX, 64, 0, 0, 0]
    let direct = [ir.F_CMP_M_R, ir.R_RBP, -1, 1, -136, -1, ir.R_RCX, 64]
    let move = [ir.F_MOV_R_R, ir.R_RAX, 64, ir.R_RCX, 64, 0, 0, 0]
    let pop = [ir.F_POP_R, ir.R_RCX, 64, 0, 0, 0, 0, 0]
    let jump = [ir.F_JLE_L, label[1], 0, 0, 0, 0, 0, 0]
    let swapped = [ir.F_JGE_L, label[1], 0, 0, 0, 0, 0, 0]
    let call = [ir.F_CALL_L, lab.lbl_new("yfn_dead"), 0, 0, 0, 0, 0, 0]
    let tail = call + label + call
    let code = read + compare + jump + tail
    small.shrink(code, pool)
    assert code == direct + swapped + tail
    code = move + kill + compare + jump + tail
    small.shrink(code, pool)
    assert code == pop + compare + swapped + tail
    let predicate = [ir.F_SETNE_R, ir.R_RDX, 8, 0, 0, 0, 0, 0]
    for prefix in [read, move + kill] {
        for edges in [predicate + tail, call + label + predicate + call, save + tail] {
            code = prefix + compare + jump + edges
            small.shrink(code, pool)
            assert code == prefix + compare + jump + edges
        }
    }
}

test compare_copy {
    let pool = small.new_pool()
    let move = [ir.F_MOV_R_R, ir.R_RAX, 64, ir.R_RCX, 64, 0, 0, 0]
    let compare = [ir.F_CMP_M_R, ir.R_RDX, -1, 1, 8, -1, ir.R_RCX, 64]
    let ret = [ir.F_RET_I, 8, 0, 0, 0, 0, 0, 0]
    let code = move + compare + ret
    small.shrink(code, pool)
    let direct = compare[:]
    direct[6] = ir.R_RAX
    assert code == direct + ret
    for off in [1, 2] {
        let aliased = compare[:]
        aliased[off] = ir.R_RCX
        code = move + aliased + ret
        small.shrink(code, pool)
        assert code == move + aliased + ret
    }
    let previous = hard.mask
    hard.select(hard.CANARY)
    code = move + compare + ret
    small.shrink(code, pool)
    hard.select(previous)
    assert code == move + compare + ret
}

test argument_cleanup {
    let pool = small.new_pool()
    let call = [ir.F_CALL_L, lab.lbl_new("y_runtime"), 0, 0, 0, 0, 0, 0]
    let thunk = [ir.F_CALL_L, lab.lbl_new("y_size_pop_y_str_cat"), 0, 0, 0, 0, 0, 0]
    assert small.dead_rax(thunk, 0)
    assert !small.dead_rax(save + thunk, 0) && !small.dead_rax(call, 0)
    let add = [ir.F_ADD_I_R, 8, ir.R_RSP, 64, 0, 0, 0, 0]
    let pop = [ir.F_POP_R, ir.R_RCX, 64, 0, 0, 0, 0, 0]
    let ret = [ir.F_RET_I, 8, 0, 0, 0, 0, 0, 0]
    let code = call + add + ret
    small.shrink(code, pool)
    assert code == call + pop + ret
    for barrier in [call, raw, [ir.F_JB_L, label[1], 0, 0, 0, 0, 0, 0]] {
        code = call + add + barrier + label + ret
        small.shrink(code, pool)
        assert code == call + add + barrier + label + ret
    }
}

test flag_consumer {
    let pool = small.new_pool()
    let compare = [ir.F_TEST_R_R, ir.R_RAX, 64, ir.R_RAX, 64, 0, 0, 0,
        ir.F_SETNE_R, ir.R_RAX, 8, 0, 0, 0, 0, 0,
        ir.F_MOVZBQ_R_R, ir.R_RAX, 8, ir.R_RAX, 64, 0, 0, 0,
        ir.F_TEST_R_R, ir.R_RAX, 64, ir.R_RAX, 64, 0, 0, 0]
    let branch = [ir.F_JZ_L, lab.lbl_new("done"), 0, 0, 0, 0, 0, 0]
    let code = repeated(pool, compare + branch)
    assert code == [ir.F_CALL_L, pool.code[1], 0, 0, 0, 0, 0, 0] + branch + end
    assert pool.code[8:] == compare + end
    for pos in [1, 3, 9, 17, 19] {
        let broken = compare[:]
        broken[pos] = ir.R_RSP
        assert repeated(small.new_pool(), broken) == broken + end
    }
}
