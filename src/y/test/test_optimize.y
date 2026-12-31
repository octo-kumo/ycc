import wintgt from "../target.y";
import tags from "../tags.y";
import arch from "../arch_x64.y";
import asm from "../asm.y";
import optpass from "../optimize.y";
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
let small = optpass.optimize(imm + ret, "size")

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
    assert small[0] == wir.F_PUSH_I
    assert small[1] == 42
    assert small[8] == wir.F_POP_R
    assert small[9] == wir.R_RAX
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
