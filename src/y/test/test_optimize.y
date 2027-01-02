import wintgt from "../target.y";
import tags from "../tags.y";
import arch from "../arch_x64.y";
import asm from "../asm.y";
import optpass from "../optimize.y";
import hard from "../harden.y";
import wir from "../ir.y";

let loc = [wir.IR_LOC, 1, 42, 0, 0, 0, 0, 0];
let label = [wir.IR_LABEL, 17, 0, 0, 0, 0, 0, 0];
let ret = [wir.F_RET, 0, 0, 0, 0, 0, 0, 0];
let move = [wir.F_MOV_R_R, wir.R_RAX, 64, wir.R_RAX, 64, 0, 0, 0];
let move32 = [wir.F_MOV_R_R, wir.R_RAX, 32, wir.R_RAX, 32, 0, 0, 0];
let jump = [wir.F_JMP_L, 17, 0, 0, 0, 0, 0, 0];
let imm = [wir.F_MOV_I_R, 42, wir.R_RAX, 64, 0, 0, 0, 0];
let zero = [wir.F_MOV_I_R, 0, wir.R_RAX, 64, 0, 0, 0, 0];
let cmp = [wir.F_CMP_I_R, 3, wir.R_RAX, 64, 0, 0, 0, 0];
let jz = [wir.F_JZ_L, 17, 0, 0, 0, 0, 0, 0];
let raw = [wir.IR_TEXT, 0, 0, 0, 0, 0, 0, 0];
let tail = [wir.F_MOV_R_R, wir.R_RBP, 64, wir.R_RSP, 64, 0, 0, 0,
    wir.F_POP_R, wir.R_RBP, 64, 0, 0, 0, 0, 0] + ret;
let xor = [wir.F_XOR_R_R, wir.R_RAX, 32, wir.R_RAX, 32, 0, 0, 0]
let small = [wir.F_PUSH_I, 42, 0, 0, 0, 0, 0, 0,
    wir.F_POP_R, wir.R_RAX, 64, 0, 0, 0, 0, 0] + ret

test local_rewrites {
    for mode in ["size", "speed"] {
        assert optpass.optimize(move + ret, mode) == ret
        assert optpass.optimize(move32 + ret, mode) == move32 + ret, "32-bit move zero-extends"
        assert optpass.optimize(jump + loc + label + ret, mode) == loc + label + ret
        assert optpass.optimize(jump + imm + label + ret, mode) == label + ret
        assert optpass.optimize(ret + imm + raw + ret, mode) == ret + raw + ret, "raw text is a barrier"
        let original = zero + loc + cmp + ret
        let z = optpass.optimize(original, mode)
        assert original == zero + loc + cmp + ret, "optimization preserves the unit body"
        assert z == xor + loc + cmp + ret
        let flags = optpass.optimize(cmp + zero + jz + ret, mode)
        assert flags[8] != wir.F_XOR_R_R, "zero load preserves live flags"
        let barrier = optpass.optimize(zero + label + cmp + ret, mode)
        assert barrier[0] != wir.F_XOR_R_R, "label is a flag-liveness barrier"
    }
}

test immediates {
    assert optpass.optimize(imm + ret, "speed") == imm + ret
    assert optpass.optimize(imm + ret, "size") == small
    for value in [-129, -128, 127, 128, -2147483648, 4294967295] {
        let load = [wir.F_MOV_I_R, value, wir.R_R10, 64, 0, 0, 0, 0]
        let out = optpass.optimize(load + ret, "size")
        assert (out[0] == wir.F_PUSH_I) == (value >= -128 && value <= 127), value as str
    }
    let stack = [wir.F_MOV_I_R, 0, wir.R_RSP, 64, 0, 0, 0, 0]
    assert optpass.optimize(stack + ret, "size") == stack + ret, "never push/pop into rsp"
}

test return_paths {
    let early = jump + [wir.IR_LABEL, 18, 0, 0, 0, 0, 0, 0] + imm + label + tail
    assert optpass.optimize(early, "size")[0] == wir.F_JMP_L
    assert optpass.optimize(early, "speed")[:24] == tail
    let aliased = early[:len(early) - 24] + loc + [wir.IR_LABEL, 19, 0, 0, 0, 0, 0, 0] + tail
    assert optpass.optimize(aliased, "speed")[:24] == tail
    let ret_args = [wir.F_RET_I, 24, 0, 0, 0, 0, 0, 0]
    let args_tail = tail[:16] + ret_args
    let args_early = early[:len(early) - 8] + ret_args
    assert optpass.optimize(args_early, "speed")[:24] == args_tail, "callee stack cleanup preserved"
    let frame = [wir.F_PUSH_R, wir.R_RBP, 64, 0, 0, 0, 0, 0,
        wir.F_MOV_R_R, wir.R_RSP, 64, wir.R_RBP, 64, 0, 0, 0]
    assert optpass.optimize(frame + loc + label + args_tail, "size") == loc + label + ret_args
    assert optpass.optimize(frame + imm + tail, "size") == small
    assert optpass.optimize(frame + raw + tail, "size") == frame + raw + tail
    assert optpass.optimize(frame + tail, "speed") == frame + tail
}

test adjacent_rewrites {
    let forward = [wir.F_MOV_R_R, wir.R_RAX, 64, wir.R_RCX, 64, 0, 0, 0]
    let back = [wir.F_MOV_R_R, wir.R_RCX, 64, wir.R_RAX, 64, 0, 0, 0]
    assert optpass.optimize(forward + loc + back + ret, "size") == forward + loc + ret
    assert optpass.optimize(forward + label + back + ret, "size") == forward + label + back + ret,
        "a branch may enter before the second move"
    let both = zero + loc + cmp + imm + loc + zero + cmp + ret
    assert optpass.optimize(both, "size") == xor + loc + cmp + small[:16] + loc + xor + cmp + ret,
        "retain in-place rewrites on both sides of an expansion"
}
// Interpret the straight-line subset used by the load and push rewrites.
// Track the last flag-producing operation and operands, including width.
def simulate(body: [long]) -> [long] {
    let regs = [4294967299, 123456789, 42];
    let stack: [long] = [];
    let flags = [-1, 0, 0];
    let i = 0;
    while i < len(body) {
        let f = body[i];
        let a = body[i + 1];
        let b = body[i + 2];
        let c = body[i + 3];
        if f == wir.F_MOV_I_R {
            if c == 8 { regs[b] = (regs[b] & -256) | (a & 255) }
            else if c == 32 { regs[b] = a & 4294967295 }
            else { regs[b] = a }
        } else if f == wir.F_MOV_R_R { regs[c] = regs[a] }
        else if f == wir.F_PUSH_I { stack += a }
        else if f == wir.F_PUSH_R { stack += regs[a] }
        else if f == wir.F_POP_R { regs[a] = stack.pop()! }
        else if f == wir.F_CMP_I_R { flags = [f, regs[b], a] }
        else if f == wir.F_XOR_R_R {
            regs[c] = regs[c] ^ regs[a]
            if b == 32 { regs[c] &= 4294967295 }
            flags = [f, regs[c], b]
        } else { assert false, "missing interpreter operation " + f as str }
        i += wir.IR_W
    }
    regs + flags + stack
}

let save = [wir.F_PUSH_R, wir.R_RAX, 64, 0, 0, 0, 0, 0];
let restore = [wir.F_POP_R, wir.R_RDX, 64, 0, 0, 0, 0, 0];
let mix = [wir.F_XOR_R_R, wir.R_RCX, 64, wir.R_RAX, 64, 0, 0, 0];
let other = [wir.F_MOV_I_R, 9, wir.R_RCX, 64, 0, 0, 0, 0];
let partial = [wir.F_MOV_I_R, 0, wir.R_RAX, 8, 0, 0, 0, 0];
test register_liveness {
    for mode in ["speed", "size"] {
        for next in [mix, other, partial, [wir.F_MOV_D_R, 0, -1, 1, 0, -1, 0, 64],
            [wir.F_LEA_D_R, 0, -1, 1, 8, -1, 0, 64], [wir.F_LEA_M_R, 1, 0, 1, 8, -1, 0, 64],
            [wir.F_CALL_L, 42, 0, 0, 0, 0, 0, 0], raw] {
            assert !wir.ir_kills_reg(next, 0, wir.R_RAX), next as str
            let result = optpass.optimize(imm + save + next + restore + ret, mode)
            assert result[0] == wir.F_MOV_I_R || (result[8] == wir.F_POP_R && result[9] == wir.R_RAX), "keep live load"
        }
        for kill in [xor, imm] {
            assert wir.ir_kills_reg(kill, 0, wir.R_RAX)
            assert optpass.optimize(imm + save + kill + ret, mode)[0] == wir.F_PUSH_I
        }
    }
}

test semantic_equivalence {
    let choices = [imm, zero, mix, other, partial, xor, cmp, move, save]
    let seed = 42
    for mode in ["speed", "size"] {
        for trial in 0..1000 {
            let body: [long] = []
            for j in 0..(2 + trial % 3) {
                seed = (seed * 1103515245 + 12345) & 2147483647
                body += choices[seed % len(choices)]
            }
            let expected = simulate(body)
            assert simulate(optpass.optimize(body, mode)) == expected,
                mode + " trial " + trial as str + ": " + body as str
        }
    }
}

let xin = [wir.F_MOVQ_R_R, wir.R_RAX, 64, wir.R_XMM0, 128, 0, 0, 0]
let yin = [wir.F_MOVQ_R_R, wir.R_RAX, 64, wir.R_XMM1, 128, 0, 0, 0]
let xout = [wir.F_MOVQ_R_R, wir.R_XMM0, 128, wir.R_RAX, 64, 0, 0, 0]
let extend = [wir.F_MOVL_R_R, wir.R_RAX, 32, wir.R_RAX, 32, 0, 0, 0]
let reload = [wir.F_POP_R, wir.R_RAX, 64, 0, 0, 0, 0, 0] + xin
let yret = [wir.F_RET_I, 32, 0, 0, 0, 0, 0, 0]

def scalar_frame(f: long, disp: long, x: long) -> [long] {
    [f, wir.R_RBP, -1, 1, disp, -1, x, 128]
}

def scalar_pair(f: long, src: long, dst: long) -> [long] {
    [f, src, 128, dst, 128, 0, 0, 0]
}

test argument_leaf_frame {
    let frame = [wir.F_PUSH_R, wir.R_RBP, 64, 0, 0, 0, 0, 0,
        wir.F_MOV_R_R, wir.R_RSP, 64, wir.R_RBP, 64, 0, 0, 0]
    let end = label + tail[:16] + yret
    let first = [wir.F_MOV_D_R, wir.R_RBP, -1, 1, 40, -1, wir.R_RAX, 64]
    let last = scalar_frame(wir.F_MULSD_D_R, 16, wir.R_XMM0)
    let code = loc + frame + first + xin + loc + last + xout + end
    let read = [wir.F_MOVSD_D_R, wir.R_RSP, -1, 1, 32, -1, wir.R_XMM0, 128]
    let mul = [wir.F_MULSD_D_R, wir.R_RSP, -1, 1, 8, -1, wir.R_XMM0, 128]
    let expected = loc + read + loc + mul + xout + label + yret
    assert optpass.optimize(code, "speed") == expected
    assert optpass.rewrite_body(code[:], optpass.policy_for("x86-64", "speed"), [], []) == expected
    assert code == loc + frame + first + xin + loc + last + xout + end
    let plain = frame + first + end
    for arch in ["aarch64", "wasm"] {
        assert optpass.optimize_with(plain, optpass.policy_for(arch, "speed")) == plain
    }
    assert optpass.optimize(plain, "size") == plain
    let previous = hard.mask
    hard.select(hard.ALL_FRAMES)
    let guarded = optpass.optimize(plain, "speed")
    hard.select(previous)
    assert guarded == plain
    for barrier in [raw, jz + imm, save + restore, [wir.F_CALL_L, 4, 0, 0, 0, 0, 0, 0],
        [wir.F_MOV_R_R, wir.R_RSP, 64, wir.R_RCX, 64, 0, 0, 0],
        [wir.F_MOV_I_R, 8, wir.R_RBP, 64, 0, 0, 0, 0],
        [wir.F_MOV_R_D, wir.R_RCX, 64, wir.R_RBP, -1, 1, 16, -1],
        [wir.F_LEA_D_R, wir.R_RBP, -1, 1, 16, -1, wir.R_RCX, 64],
        [wir.F_MOV_M_R, wir.R_RBP, wir.R_RAX, 8, 16, -1, wir.R_RAX, 64],
        [wir.F_MOV_D_R, wir.R_RSP, -1, 1, 16, -1, wir.R_RAX, 64]] {
        let source = frame + first + barrier + end
        assert optpass.optimize(source, "speed") == source, barrier as str
    }
    for off in [-8, 0, 8, 17, 48] {
        let source = frame + first + scalar_frame(wir.F_MOVSD_D_R, off, 0) + end
        assert optpass.optimize(source, "speed") == source, "not an incoming word"
    }
}

test scalar_loads {
    let slot = [wir.F_MOV_D_R, wir.R_RBP, -1, 1, -8, -1, wir.R_RAX, 64]
    let indexed = [wir.F_MOV_M_R, wir.R_RAX, wir.R_RCX, 8, 24, -1, wir.R_RAX, 64]
    let cast = scalar_pair(wir.F_CVTSD2SS_R_R, 0, 0)
    let tail = cast + xout + extend + jz + ret
    for mode in ["speed", "size"] {
        for load in [slot, indexed, [wir.F_MOV_P_R, -1, -1, 1, 0, 9, wir.R_RAX, 64],
            [wir.F_MOV_0_R, wir.R_RAX, -1, 1, 0, -1, wir.R_RAX, 64]] {
            let expected = load[:]
            expected[0] = load[0] == wir.F_MOV_0_R ? wir.F_MOVSD_0_R : wir.F_MOVSD_D_R
            expected[7] = 128
            let source = cmp + load + xin + loc + tail
            assert optpass.optimize(source, mode) == cmp + expected + loc + tail
            assert source == cmp + load + xin + loc + tail
            for arch in ["aarch64", "wasm"] {
                assert optpass.optimize_with(source, optpass.policy_for(arch, mode)) == source
            }
        }
        let packed = [wir.F_MOVL_M_R, wir.R_RAX, wir.R_RCX, 4, 0, -1, wir.R_RAX, 32]
        assert optpass.optimize(packed + xin + tail, mode) == packed + xin + tail
        for use in [raw, label, save, partial, indexed, [wir.F_CALL_L, 4, 0, 0, 0, 0, 0, 0],
            [wir.F_MULSD_D_R, wir.R_RBP, wir.R_RAX, 8, 0, -1, wir.R_XMM0, 128],
            [wir.F_CVTSI2SS_R_R, wir.R_RAX, 64, wir.R_XMM1, 128, 0, 0, 0]] {
            let body = slot + xin + cast + use + xout + ret
            assert optpass.optimize(body, mode) == body, "rax live or unknown"
        }
    }
}

test scalar_operands {
    let left = [wir.F_PUSH_M, wir.R_RBP, -1, 1, 24, -1, 0, 0]
    let right = [wir.F_MOV_D_R, wir.R_RBP, -1, 1, 16, -1, wir.R_RAX, 64]
    let pair = left + right + yin + reload
    let x = scalar_frame(wir.F_MOVSD_D_R, 24, 0)
    let y = scalar_frame(wir.F_MOVSD_D_R, 16, 1)
    let result = xout + extend + yret
    let compare = scalar_pair(wir.F_UCOMISS_R_R, 1, 0)
    let set = [wir.F_SETE_R, wir.R_RAX, 8, 0, 0, 0, 0, 0, wir.F_SETNP_R, wir.R_RCX, 8, 0, 0, 0, 0, 0]
    let widen = [wir.F_MOVZBQ_R_R, wir.R_RAX, 8, wir.R_RAX, 64, 0, 0, 0]
    for mode in ["speed", "size"] {
        let ordered = compare + set + widen + ret
        assert optpass.optimize(pair + ordered, mode) == x + y + ordered
        let live = left + y + reload + compare + set + ret
        assert optpass.optimize(live, mode) == live, "partial write of al leaves high bits live"
        for f in [wir.F_ADDSS_R_R, wir.F_SUBSS_R_R, wir.F_MULSS_R_R, wir.F_DIVSS_R_R] {
            let op = scalar_pair(f, 1, 0)
            let term = [wir.F_MOV_I_R, 1065353216, wir.R_RAX, 64, 0, 0, 0, 0] + yin
            let chain = pair + op + xout + extend + save + term + reload + op + result
            assert optpass.optimize(chain, mode) == x + y + op + term + op + result
            let full = xout + extend + xin + op + xout + yret
            assert optpass.optimize(full, mode) == full, "single arithmetic preserves the rest of xmm0"
            let stack = y[:]
            stack[1] = wir.R_RSP
            for rhs in [stack, y + raw, y + label, y + loc] {
                let source = left + rhs + reload + op + result
                assert optpass.optimize(source, mode) == source
            }
        }
    }
}

test scalar_subtrees {
    let x = scalar_frame(wir.F_MOVSD_D_R, 24, 0)
    let y = scalar_frame(wir.F_MOVSD_D_R, 16, 1)
    let copy = scalar_pair(wir.F_MOVSD_R_R, 0, 1)
    let combine = scalar_pair(wir.F_SUBSS_R_R, 1, 0)
    let term = xout + extend + save + x + y + scalar_pair(wir.F_DIVSS_R_R, 1, 0) + copy + reload
    let rhs = scalar_frame(wir.F_MOVSD_D_R, 24, 1) + scalar_frame(wir.F_MOVSD_D_R, 16, 2)
        + scalar_pair(wir.F_DIVSS_R_R, 2, 1)
    let suffix = combine + xout + extend + label + yret
    for mode in ["speed", "size"] {
        assert optpass.optimize(term + suffix, mode) == rhs + suffix
        for use in [raw, jz, [wir.F_CALL_L, 4, 0, 0, 0, 0, 0, 0], scalar_pair(wir.F_ADDSD_R_R, 2, 0)] {
            let code = term + combine + xout + extend + use + yret
            assert optpass.optimize(code, mode) == code
        }
        let wide = xout + save + x + scalar_pair(wir.F_CVTSS2SD_R_R, 0, 0)
            + scalar_frame(wir.F_MULSD_D_R, 16, 0) + copy + reload
        let product = scalar_frame(wir.F_MOVSD_D_R, 24, 1) + scalar_pair(wir.F_CVTSS2SD_R_R, 1, 1)
            + scalar_frame(wir.F_MULSD_D_R, 16, 1)
        let add = scalar_pair(wir.F_ADDSD_R_R, 1, 0) + xout + yret
        assert optpass.optimize(wide + add, mode) == product + add
    }
}

test scalar_leaf_calls {
    let ret16 = [wir.F_RET_I, 16, 0, 0, 0, 0, 0, 0]
    let call = [wir.F_CALL_L, 17, 0, 0, 0, 0, 0, 0]
    let x = [wir.F_MOVSD_D_R, wir.R_RSP, -1, 1, 16, -1, 0, 128]
    let y = [wir.F_MOVSD_D_R, wir.R_RSP, -1, 1, 8, -1, 1, 128]
    let twice = [wir.F_ADDSD_D_R, wir.R_RSP, -1, 1, 16, -1, 0, 128]
    let sub = scalar_pair(wir.F_SUBSD_R_R, 1, 0)
    let leaf = label + x + twice + loc + y + sub + xout + ret16
    let left = scalar_frame(wir.F_MOVSD_D_R, 24, 0)
    let addr = [wir.F_MOV_D_R, wir.R_RBP, -1, 1, 16, -1, wir.R_RAX, 64]
    let field = [wir.F_MOVSD_D_R, wir.R_RAX, -1, 1, 8, -1, 0, 128]
    let right = loc + addr + field + scalar_frame(wir.F_DIVSD_D_R, -8, 0)
    let push = xout + save
    let caller = move + left + push + right + push + call + ret
    let rhs = right[:]
    rhs[2 * wir.IR_W + 6] = 1
    rhs[3 * wir.IR_W + 6] = 1
    let expected = left + rhs + scalar_pair(wir.F_ADDSD_R_R, 0, 0) + sub + xout + ret
    let policy = optpass.policy_for("x86-64", "speed")
    optpass.record_leaf(leaf, policy)
    assert optpass.optimize_with(caller, policy) == expected
    assert optpass.rewrite_body(caller[:], policy, [], []) == expected
    assert caller == move + left + push + right + push + call + ret
    let full = optpass.policy_for("x86-64", "speed")
    let four = sub + sub + sub + sub
    optpass.record_leaf(label + x + y + four + xout + ret16, full)
    assert optpass.optimize_with(caller, full) == left + rhs + four + xout + ret

    // No extra entry, effect, live-in rax, partial definition or rsp operand.
    for bad in [label + left, raw + left, jz + left, call + left, field, partial + field, x,
        scalar_frame(wir.F_SUBSD_D_R, 24, 0), scalar_pair(wir.F_MOVSD_R_R, 0, 1) + left,
        [wir.F_MOV_R_D, wir.R_RCX, 64, wir.R_RBP, -1, 1, 16, -1] + left] {
        let code = left + push + bad + push + call + ret
        assert optpass.optimize_with(code, policy) == code, bad as str
    }
    // Reject re-reading a changed argument, an undefined register, a
    // different clobber set, non-double operations or an oversized expansion.
    for bad in [x + twice + twice + y + sub, x + sub + y, x + twice, x + y + raw + sub,
        x + y + scalar_pair(wir.F_SUBSS_R_R, 1, 0), x + y + sub + sub + sub + sub + sub] {
        let empty = optpass.policy_for("x86-64", "speed")
        optpass.record_leaf(label + bad + xout + ret16, empty)
        assert !len(empty.leaves), bad as str
    }
    for disabled in [optpass.policy_for("x86-64", "size"), optpass.policy_for("aarch64", "speed"),
        optpass.policy_for("wasm", "speed")] {
        optpass.record_leaf(leaf, disabled)
        assert !len(disabled.leaves)
    }
    let guarded = optpass.policy_for("x86-64", "speed")
    optpass.record_leaf(label + x + y + sub + xout + yret, guarded)
    assert !len(guarded.leaves), "wrong callee cleanup"
    let previous = hard.mask
    hard.select(hard.ALL_FRAMES)
    optpass.record_leaf(leaf, guarded)
    hard.select(previous)
    assert !len(guarded.leaves)
}

test target_policies {
    for target in ["x86-64", "aarch64", "wasm"] {
        for mode in ["speed", "size"] {
            let policy = optpass.policy_for(target, mode)
            let compact = optpass.optimize_with(imm + ret, policy)
            assert (compact[0] == wir.F_PUSH_I) == (target == "x86-64" && mode == "size"), target
            let load = optpass.optimize_with(zero + cmp, policy)
            assert (load[0] == wir.F_XOR_R_R) == (target == "x86-64"), target
            assert optpass.optimize_with(xor + jz + ret, policy) == xor + jz + ret, "live XOR flags"
        }
    }
}
