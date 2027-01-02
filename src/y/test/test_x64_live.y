import target from "../target.y"
import tags from "../tags.y"
import arch from "../arch_x64.y"
import asm from "../asm.y"
import ir from "../ir.y"
import lab from "../labels.y"
import live from "../x64_live.y"
import frame from "../x64_frame.y"
import hard from "../harden.y"
import small from "../x64_size.y"

def rewritten(src: [long]) -> [long] {
    let code = src[:]
    live.compact(code, true, {}, [])
    code
}

def call(name: str) -> [long] { [ir.F_CALL_L, lab.lbl_new(name), 0, 0, 0, 0, 0, 0] }
let read = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, -136, -1, ir.R_RAX, 64]
let save = [ir.F_PUSH_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
let restore = [ir.F_POP_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
let push = [ir.F_PUSH_M, ir.R_RBP, -1, 1, -136, -1, 0, 0]
let check = [ir.F_TEST_R_R, ir.R_RAX, 64, ir.R_RAX, 64, 0, 0, 0]
let ret = [ir.F_RET_I, 8, 0, 0, 0, 0, 0, 0]
let label = [ir.IR_LABEL, 7, 0, 0, 0, 0, 0, 0]
let loc = [ir.IR_LOC, 1, 7, 0, 0, 0, 0, 0]
let raw = [ir.IR_TEXT, 0, 0, 0, 0, 0, 0, 0]
let jump = [ir.F_JNE_L, label[1], 0, 0, 0, 0, 0, 0]
let partial = [ir.F_MOV_I_R, 0, ir.R_RAX, 8, 0, 0, 0, 0]

test argument_registers {
    let setup = [ir.F_PUSH_I, 16, 0, 0, 0, 0, 0, 0, ir.F_POP_R, ir.R_RDI, 64, 0, 0, 0, 0, 0]
    for tail in [setup + call("y_alloc"), call("y_alloc_pf"), call("y_num_min"), call("y_map_find_long"),
        call("y_str_cat"), call("y_arr_push"), call("y_region_leave")] {
        assert rewritten(read + save + tail) == push + tail
    }
    let indirect = [ir.F_CALL_IND, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let implicit = [ir.F_CQO, 0, 0, 0, 0, 0, 0, 0]
    let index = [ir.F_MOV_M_R, ir.R_RDX, ir.R_RAX, 8, 0, -1, ir.R_RAX, 64]
    for barrier in [call("y_unknown"), call("y_num_unknown"), indirect, partial + save, implicit, index, raw] {
        let code = read + save + barrier + call("y_alloc")
        assert rewritten(code) == code
    }
    let stack = read[:]
    stack[1] = ir.R_RSP
    let code = stack + save + call("y_alloc")
    assert rewritten(code) == code
    // Not all exit paths of the region helpers overwrite rcx.
    let other = read[:]
    other[6] = ir.R_RCX
    let park = save[:]
    park[1] = ir.R_RCX
    code = other + park + call("y_region_tick") + park + ret
    assert rewritten(code) == code
}

test cached_base {
    let arg = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, 24, -1, ir.R_RAX, 64]
    let copy = [ir.F_MOV_R_R, frame.CACHE, 64, ir.R_RAX, 64, 0, 0, 0]
    let field = [ir.F_MOV_D_R, ir.R_RAX, -1, 1, 8, -1, ir.R_RAX, 64]
    let code = arg + field + ret
    live.compact(code, false, {}, [], 24)
    field[1] = frame.CACHE
    assert code == field + ret
    // A live base or a second read of it still needs an explicit copy.
    let push_field = [ir.F_PUSH_M, ir.R_RAX, -1, 1, 8, -1, 0, 0]
    let indexed = [ir.F_MOV_M_R, ir.R_RAX, ir.R_RAX, 8, 8, -1, ir.R_RAX, 64]
    let store = [ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RAX, -1, 1, 8, -1]
    let implicit = [ir.F_LOCK_CMPXCHG_R_0, ir.R_RCX, 64, ir.R_RAX, -1, 1, 0, -1]
    for use in [push_field, indexed, store + read, implicit + read, push_field + jump + label] {
        code = arg + use + ret
        live.compact(code, false, {}, [], 24)
        assert code == copy + use + ret
    }
}

def drop(bytes: long) -> [long] { [ir.F_ADD_I_R, bytes, ir.R_RSP, 64, 0, 0, 0, 0] }

test indirect_cleanup {
    let indirect = [ir.F_CALL_IND, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let pop = [ir.F_POP_R, ir.R_RCX, 64, 0, 0, 0, 0, 0]
    let keep = [ir.F_PUSH_R, ir.R_RCX, 64, 0, 0, 0, 0, 0]
    let other = [ir.F_POP_R, ir.R_RDX, 64, 0, 0, 0, 0, 0]
    assert rewritten(indirect + drop(8) + ret) == indirect + pop + ret
    assert rewritten(indirect + drop(8) + keep + ret) == indirect + other + keep + ret
    for tail in [jump + label + ret, raw, keep + [ir.F_PUSH_R, ir.R_RDX, 64, 0, 0, 0, 0, 0] + ret] {
        let original = indirect + drop(8) + tail
        assert rewritten(original) == original
    }
}

test numeric_cleanup {
    let dest = call("y_num_min")
    let pop = [ir.F_POP_R, ir.R_RCX, 64, 0, 0, 0, 0, 0]
    let pair = dest + drop(16)
    // Folding a repeated load frees just one instruction, so only
    // the first pair can be shortened. It must not overrun the next call.
    assert rewritten(read + read + pair + pair + ret) == read + dest + pop + pop + pair + ret
    assert rewritten(read + read + pair + jump + label + ret) == read + pair + jump + label + ret
    let keep = [ir.F_PUSH_R, ir.R_RCX, 64, 0, 0, 0, 0, 0]
    let other = [ir.F_POP_R, ir.R_RDX, 64, 0, 0, 0, 0, 0]
    assert rewritten(read + read + pair + keep + ret) == read + dest + other + other + keep + ret
    let all = keep + [ir.F_PUSH_R, ir.R_RDX, 64, 0, 0, 0, 0, 0] + ret
    assert rewritten(read + read + pair + all) == read + pair + all
    let packed = loc + pair + ret
    live.compact(packed, false, {}, [])
    assert packed == pair + ret
    let compact = loc + read + read + pair + ret
    live.compact(compact, false, {}, [])
    assert compact == read + dest + pop + pop + ret
}

test cleanup_thunks {
    let pool = small.new_pool()
    let frame = [ir.F_PUSH_R, ir.R_RBP, 64, 0, 0, 0, 0, 0,
        ir.F_MOV_R_R, ir.R_RSP, 64, ir.R_RBP, 64, 0, 0, 0]
    let leave = [ir.F_LEAVE, 0, 0, 0, 0, 0, 0, 0]
    let names = ["y_str_cat", "y_map_find_long", "y_arr_slice"]
    for i in 0..len(names) {
        let bytes = 16 + 8 * i
        let dest = call(names[i])
        let original = dest + drop(bytes) + ret
        let start = len(pool.code)
        for _ in 0..7 {
            let cold = original[:]
            small.shrink(cold, pool)
            assert cold == original && len(pool.code) == start
        }
        let hot = read + read + original
        small.shrink(hot, pool)
        let id = pool.code[start + 1]
        let use = [ir.F_CALL_L, id, 0, 0, 0, 0, 0, 0]
        assert id != dest[1] && hot == read + use + ret
        let args: [long] = []
        for j in 0..bytes / 8 {
            args += [ir.F_PUSH_M, ir.R_RBP, -1, 1, bytes + 8 - j * 8, -1, 0, 0]
        }
        let finish = [ir.F_RET_I, bytes, 0, 0, 0, 0, 0, 0]
        let thunk = [ir.IR_LABEL, id, 0, 0, 0, 0, 0, 0] + frame + args + dest + leave + finish
        assert pool.code[start:] == thunk
        let again = original[:]
        small.shrink(again, pool)
        assert again == use + ret && pool.code[start:] == thunk
        for barrier in [dest + drop(bytes + 8), dest + drop(bytes) + jump + label,
                        dest + loc + drop(bytes), dest + label + drop(bytes)] {
            let unchanged = barrier + ret
            small.shrink(unchanged, pool)
            assert unchanged == barrier + ret
        }
        let protected = original[:]
        let previous = hard.mask
        hard.select(hard.CET)
        small.shrink(protected, pool)
        hard.select(previous)
        assert protected == original
    }
}

test cleanup_abi_barriers {
    let indirect = [ir.F_CALL_IND, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let wrong = drop(16)
    wrong[2] = ir.R_RDX
    let narrow = drop(16)
    narrow[3] = 32
    let pool = small.new_pool()
    for pair in [call("y_str_join") + drop(48), call("y_arr_extend") + drop(48), call("y_str_cat") + wrong,
                 call("y_str_cat") + narrow, call("y_unknown") + drop(16), call("yfn_user") + drop(24),
                 indirect + drop(24)] {
        for _ in 0..10 {
            let body = pair + ret
            small.shrink(body, pool)
            assert body == pair + ret
        }
    }
    assert !len(pool.code)
}

test flags {
    let zero = [ir.F_PUSH_I, 0, 0, 0, 0, 0, 0, 0] + restore
    let clear = [ir.F_XOR_R_R, ir.R_RAX, 32, ir.R_RAX, 32, 0, 0, 0]
    let carry = [ir.F_JB_L, label[1], 0, 0, 0, 0, 0, 0]
    let inc = [ir.F_INC_R, ir.R_RDX, 64, 0, 0, 0, 0, 0]
    assert rewritten(zero + label + ret) == clear + label + ret
    for barrier in [carry, inc + carry, call("y_unknown"), raw] {
        let code = zero + barrier + label + ret
        assert rewritten(code) == code
    }
    let branch = check + jump + label + ret
    for f in [ir.F_AND_R_R, ir.F_OR_R_R, ir.F_XOR_R_R] {
        let op = [f, ir.R_RCX, 64, ir.R_RAX, 64, 0, 0, 0]
        assert rewritten(op + branch) == op + jump + label + ret
        op[3] = ir.R_RDX
        assert rewritten(op + branch) == op + branch
    }
    for f in [ir.F_AND_I_R, ir.F_OR_I_R, ir.F_XOR_I_R] {
        let op = [f, -3, ir.R_RAX, 64, 0, 0, 0, 0]
        assert rewritten(op + branch) == op + jump + label + ret
        op[3] = 32
        assert rewritten(op + branch) == op + branch
    }
    for f in [ir.F_ADD_R_R, ir.F_SUB_R_R, ir.F_IMUL_R_R] {
        let code = [f, ir.R_RCX, 64, ir.R_RAX, 64, 0, 0, 0] + branch
        assert rewritten(code) == code
    }
}

test commute_operands {
    let copy = [ir.F_MOV_R_R, ir.R_RAX, 64, ir.R_RCX, 64, 0, 0, 0]
    let pop = [ir.F_POP_R, ir.R_RCX, 64, 0, 0, 0, 0, 0]
    let second = read[:]
    second[6] = ir.R_RCX
    let keep = [ir.F_PUSH_R, ir.R_RCX, 64, 0, 0, 0, 0, 0]
    for f in [ir.F_AND_R_R, ir.F_OR_R_R, ir.F_XOR_R_R, ir.F_ADD_R_R, ir.F_IMUL_R_R] {
        let op = [f, ir.R_RCX, 64, ir.R_RAX, 64, 0, 0, 0]
        assert rewritten(copy + restore + op + ret) == pop + op + ret
        assert rewritten(copy + read + op + ret) == second + op + ret
        let code = copy + restore + op + keep + ret
        assert rewritten(code) == code
        for i in [1, 2] {
            let dependent = read[:]
            dependent[i] = ir.R_RCX
            code = copy + dependent + op + ret
            assert rewritten(code) == code
        }
        op[4] = 32
        code = copy + restore + op + ret
        assert rewritten(code) == code
    }
    let sub = [ir.F_SUB_R_R, ir.R_RCX, 64, ir.R_RAX, 64, 0, 0, 0]
    let code = copy + restore + sub + ret
    assert rewritten(code) == code
}

test tag_comparison {
    let address = [ir.F_LEA_P_R, -1, -1, 1, 0, lab.lbl_new("ytt_case"), ir.R_RDX, 64]
    let adjust = [ir.F_ADD_I_R, 8, ir.R_RDX, 64, 0, 0, 0, 0]
    let cmp = [ir.F_CMP_R_R, ir.R_RDX, 64, ir.R_RAX, 64, 0, 0, 0]
    let direct = [ir.F_CMP_M_R, ir.R_RBP, -1, 1, -136, -1, ir.R_RDX, 64]
    let tail = call("yfn_a") + label + call("yfn_b")
    let lt = [ir.F_JL_L, label[1], 0, 0, 0, 0, 0, 0]
    let gt = [ir.F_JG_L, label[1], 0, 0, 0, 0, 0, 0]
    for rhs in [address, address + adjust] {
        assert rewritten(read + rhs + cmp + lt + tail) == rhs + direct + gt + tail
        for i in [1, 2] {
            let aliased = read[:]
            aliased[i] = ir.R_RDX
            let code = aliased + rhs + cmp + jump + tail
            assert rewritten(code) == code
        }
        let flags = [ir.F_SETNE_R, ir.R_RDX, 8, 0, 0, 0, 0, 0]
        for suffix in [save + tail, flags + tail, label + save + ret, label + flags + ret] {
            let code = read + rhs + cmp + jump + suffix
            assert rewritten(code) == code
        }
    }
}

test guard_fallthrough {
    let store = [ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RBP, -1, 1, -136, -1]
    let guard = [ir.F_CMP_I_D, 0, ir.R_RAX, -1, 1, 8, -1, 0] + jump
    let alias = [ir.F_MOV_R_D, ir.R_RCX, 64, ir.R_RDX, -1, 1, 0, -1]
    for head in [read, store] {
        let first = head + guard
        assert rewritten(first + read + label + ret) == first + label + ret
        assert rewritten(first + push + label + ret) == first + save + label + ret
        for barrier in [alias, raw, call("y_unknown"), label, loc, partial, restore] {
            let code = first + barrier + read + ret
            assert rewritten(code) == code
        }
    }
    let code = read + guard + read + label + ret
    let original = code[:]
    let previous = hard.mask
    hard.select(hard.CET)
    small.shrink(code, small.new_pool())
    hard.select(previous)
    assert code == original
}
