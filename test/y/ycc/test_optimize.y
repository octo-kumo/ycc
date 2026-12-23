import wintgt from "../../../src/y/target.y";
import tags from "../../../src/y/tags.y";
import wiretest from "../../../src/y/native.y";
import optpass from "../../../src/y/optimize.y";
import wir from "../../../src/y/ir.y";

def require(ok: bool, what: str) -> void {
    if (!ok) { println("optimization: " + what); exit(1); };
};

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
foreach (mode in ["size", "speed"]) {
    require(optpass.optimize(move + ret, mode) == ret, "remove 64-bit self move");
    require(optpass.optimize(move32 + ret, mode) == move32 + ret, "32-bit move zero-extends");
    require(optpass.optimize(jump + loc + label + ret, mode) == loc + label + ret, "fallthrough across locations");
    require(optpass.optimize(jump + imm + label + ret, mode) == label + ret, "dead code then fallthrough");
    require(optpass.optimize(ret + imm + raw + ret, mode) == ret + raw + ret, "raw text is a barrier");
    let original = zero + loc + cmp + ret;
    let z = optpass.optimize(original, mode);
    require(original == zero + loc + cmp + ret, "optimization preserves the unit body");
    require(z[0] == wir.F_XOR_R_R && z[2] == 32 && z[4] == 32, "shared zero idiom");
    require(z[8:] == loc + cmp + ret, "zero idiom retains locations");
    let flags = optpass.optimize(cmp + zero + jz + ret, mode);
    require(flags[8] != wir.F_XOR_R_R, "zero load preserves live flags");
    let barrier = optpass.optimize(zero + label + cmp + ret, mode);
    require(barrier[0] != wir.F_XOR_R_R, "label is a flag-liveness barrier");
};
require(optpass.optimize(imm + ret, "speed") == imm + ret, "speed retains register load");
let small = optpass.optimize(imm + ret, "size");
require(small[0] == wir.F_PUSH_I && small[1] == 42 && small[8] == wir.F_POP_R, "compact size load");
foreach (value in [-129, -128, 127, 128, -2147483648, 4294967295]) {
    let load = [wir.F_MOV_I_R, value, wir.R_R10, 64, 0, 0, 0, 0];
    let out = optpass.optimize(load + ret, "size");
    require((out[0] == wir.F_PUSH_I) == (value >= -128 && value <= 127), "signed immediate boundary");
};
let stack = [wir.F_MOV_I_R, 0, wir.R_RSP, 64, 0, 0, 0, 0];
require(optpass.optimize(stack + ret, "size") == stack + ret, "never push/pop into rsp");
let early = jump + [wir.IR_LABEL, 18, 0, 0, 0, 0, 0, 0] + imm + label + tail;
require(optpass.optimize(early, "size")[0] == wir.F_JMP_L, "size shares return");
require(optpass.optimize(early, "speed")[0:24] == tail, "speed duplicates return");
let aliased = early[0:len(early) - 24] + loc + [wir.IR_LABEL, 19, 0, 0, 0, 0, 0, 0] + tail;
require(optpass.optimize(aliased, "speed")[0:24] == tail, "return label aliases and locations");
let ret_args = [wir.F_RET_I, 24, 0, 0, 0, 0, 0, 0];
let args_tail = tail[0:16] + ret_args;
let args_early = early[0:len(early) - 8] + ret_args;
require(optpass.optimize(args_early, "speed")[0:24] == args_tail, "callee stack cleanup preserved");
let frame = [wir.F_PUSH_R, wir.R_RBP, 64, 0, 0, 0, 0, 0,
    wir.F_MOV_R_R, wir.R_RSP, 64, wir.R_RBP, 64, 0, 0, 0];
require(optpass.optimize(frame + loc + label + args_tail, "size") == loc + label + ret_args,
    "empty leaf keeps locations and argument cleanup");
require(optpass.optimize(frame + imm + tail, "size") == small, "constant leaf");
require(optpass.optimize(frame + raw + tail, "size") == frame + raw + tail, "opaque body keeps frame");
require(optpass.optimize(frame + tail, "speed") == frame + tail, "speed keeps frame");
let forward = [wir.F_MOV_R_R, wir.R_RAX, 64, wir.R_RCX, 64, 0, 0, 0];
let back = [wir.F_MOV_R_R, wir.R_RCX, 64, wir.R_RAX, 64, 0, 0, 0];
require(optpass.optimize(forward + loc + back + ret, "size") == forward + loc + ret, "redundant copy");
require(optpass.optimize(forward + label + back + ret, "size") == forward + label + back + ret,
    "a branch may enter before the second move");
let both = zero + loc + cmp + imm + loc + zero + cmp + ret;
let xor = [wir.F_XOR_R_R, wir.R_RAX, 32, wir.R_RAX, 32, 0, 0, 0];
require(optpass.optimize(both, "size") == xor + loc + cmp + small[:16] + loc + xor + cmp + ret,
    "retain in-place rewrites on both sides of an expansion");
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
        } else { require(false, "missing interpreter operation") }
        i += wir.IR_W
    }
    regs + flags + stack
}

let save = [wir.F_PUSH_R, wir.R_RAX, 64, 0, 0, 0, 0, 0];
let restore = [wir.F_POP_R, wir.R_RDX, 64, 0, 0, 0, 0, 0];
let mix = [wir.F_XOR_R_R, wir.R_RCX, 64, wir.R_RAX, 64, 0, 0, 0];
let other = [wir.F_MOV_I_R, 9, wir.R_RCX, 64, 0, 0, 0, 0];
let partial = [wir.F_MOV_I_R, 0, wir.R_RAX, 8, 0, 0, 0, 0];
let choices = [imm, zero, mix, other, partial, xor, cmp, move, save];
let seed = 42;
for mode in ["speed", "size"] {
    for next in [mix, other, partial, [wir.F_MOV_D_R, 0, -1, 1, 0, -1, 0, 64],
        [wir.F_LEA_D_R, 0, -1, 1, 8, -1, 0, 64], [wir.F_LEA_M_R, 1, 0, 1, 8, -1, 0, 64],
        [wir.F_CALL_L, 42, 0, 0, 0, 0, 0, 0], raw] {
        require(!wir.ir_kills_reg(next, 0, wir.R_RAX), "live accumulator");
        let result = optpass.optimize(imm + save + next + restore + ret, mode);
        require(result[0] == wir.F_MOV_I_R || (result[8] == wir.F_POP_R && result[9] == wir.R_RAX), "keep live load")
    }
    for kill in [xor, imm] {
        require(wir.ir_kills_reg(kill, 0, wir.R_RAX), "full overwrite");
        require(optpass.optimize(imm + save + kill + ret, mode)[0] == wir.F_PUSH_I, "fuse dead load")
    }
    for trial in 0..1000 {
        let body: [long] = [];
        for j in 0..(2 + trial % 3) {
            seed = (seed * 1103515245 + 12345) & 2147483647
            body += choices[seed % len(choices)]
        }
        require(simulate(body) == simulate(optpass.optimize(body, mode)), "random sequence " + trial as str)
    }
}
for target in ["x86-64", "aarch64", "wasm"] {
    for mode in ["speed", "size"] {
        let policy = optpass.policy_for(target, mode);
        let compact = optpass.optimize_with(imm + ret, policy);
        require((compact[0] == wir.F_PUSH_I) == (target == "x86-64" && mode == "size"), "target compact immediate");
        let load = optpass.optimize_with(zero + cmp, policy);
        require((load[0] == wir.F_XOR_R_R) == (target == "x86-64"), "target zero");
        require(optpass.optimize_with(xor + jz + ret, policy) == xor + jz + ret, "live XOR flags")
    }
}
println("optimizations: OK");
