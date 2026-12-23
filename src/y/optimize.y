// Final-link optimizations; packed units and cached objects stay mode-neutral.
import insn from "./ir.y";
import hard from "./harden.y";

type OptPolicy = {
    goal: str, arch: str, compact_small_imm: bool, zero_via_xor: bool,
    omit_trivial_frame: bool, share_return_tail: bool
};

def policy_for(arch: str, mode: str) -> OptPolicy {
    let x64 = arch == "x86-64";
    { goal: mode, arch, compact_small_imm: x64 && mode == "size", zero_via_xor: x64,
        omit_trivial_frame: mode == "size", share_return_tail: mode == "size" }
}

def opt_arch() -> str {
    if target_is_web() { "wasm" } else if target_is_aarch64() { "aarch64" } else { "x86-64" }
}

let optimize_goal = "speed";

def set_goal(goal: str) -> void { optimize_goal = goal; };
def goal() -> str { optimize_goal };

def next_code(body: [long], at: long) -> long {
    while (at < len(body) && body[at] == insn.IR_LOC) { at += insn.IR_W; };
    at
};

def is_branch(f: long) -> bool {
    f == insn.F_JMP_L || (f >= insn.F_JE_L && f <= insn.F_JNS_L)
        || f == insn.F_JAE_L || f == insn.F_JP_L || f == insn.F_JBE_L
        || f == insn.F_JA_L || f == insn.F_JNP_L || f == insn.F_JO_L
};

def terminates(f: long) -> bool {
    f == insn.F_JMP_L || f == insn.F_JMP_IND || f == insn.F_RET || f == insn.F_RET_I
};

// Branches to the next label and instructions following an unconditional
// transfer do no work. Labels and raw assembly are conservative barriers.
def cleanup(body: [long]) -> [long] {
    let wp = 0;
    let dead = false;
    let at = 0;
    while (at < len(body)) {
        let f = body[at];
        if (f == insn.IR_LABEL || f == insn.IR_TEXT) { dead = false; };
        let drop = dead && f != insn.IR_LOC;
        if (f == insn.F_MOV_R_R && body[at + 2] == 64 && body[at + 4] == 64
            && body[at + 1] == body[at + 3]) { drop = true; };
        if (!drop && is_branch(f)) {
            let p = next_code(body, at + insn.IR_W);
            while (p < len(body) && body[p] == insn.IR_LABEL) {
                if (body[p + 1] == body[at + 1]) { drop = true; };
                p = next_code(body, p + insn.IR_W);
            };
        };
        if (!drop) {
            if (wp != at) { for i in 0..insn.IR_W { body[wp + i] = body[at + i]; }; };
            wp += insn.IR_W;
        };
        if (terminates(f)) { dead = true; };
        at += insn.IR_W;
    };
    while (len(body) > wp) { body.remove(len(body) - 1); };
    body
};

// A generated function's shared return sequence, if it has one. Copying
// this at early returns trades code bytes for one fewer taken branch.
def return_tail(body: [long]) -> long {
    let w = insn.IR_W;
    let at = len(body) - 3 * w;
    if (at >= w && body[at] == insn.F_MOV_R_R
        && body[at + 1] == insn.R_RBP && body[at + 2] == 64
        && body[at + 3] == insn.R_RSP && body[at + 4] == 64
        && body[at + w] == insn.F_POP_R
        && body[at + w + 1] == insn.R_RBP && body[at + w + 2] == 64
        && (body[at + 2 * w] == insn.F_RET || body[at + 2 * w] == insn.F_RET_I)) {
        at
    } else { -1 }
};

// Nested expressions can put several end labels at the same return address.
def returns_to(body: [long], tail: long, label: long) -> bool {
    let at = tail - insn.IR_W;
    while (at >= 0 && (body[at] == insn.IR_LABEL || body[at] == insn.IR_LOC)) {
        if (body[at] == insn.IR_LABEL && body[at + 1] == label) { return true; };
        at -= insn.IR_W;
    };
    false
};

// Whether the five-word memory operand at a and the one at b are the same.
def same_mem(body: [long], a: long, b: long) -> bool {
    let i = 0;
    while (i < 5) {
        if (body[a + i] != body[b + i]) { return false; };
        i = i + 1;
    };
    true
};

// The `.loc` items between two code items, moved down to wp (the compaction
// keeps them so a -g build still lines the fused instruction up).
def copy_locs(body: [long], from: long, to: long, wp: long) -> long {
    let w = insn.IR_W;
    let x = from;
    while (x < to) {
        if (body[x] == insn.IR_LOC) {
            for i in 0..w { body[wp + i] = body[x + i]; };
            wp += w;
        };
        x += w;
    };
    wp
};

// Adjacent pairs the emitter cannot see across: a value loaded into a
// register only to be pushed, a constant materialised only to be pushed, a
// binary operation's left operand saved through %rcx, and a store immediately
// reloaded. Each fusion removes one or two instructions from every program
// and from ycc itself, which ycc compiles. `.loc` items do not break a pair.
// Compaction is in place: the output is never longer than the input, and a
// second copy of a whole body would show up in the self-build's peak heap,
// which is already close to its cap.
def fuse(body: [long]) -> [long] {
    let w = insn.IR_W;
    let wp = 0;
    let at = 0;
    let n = len(body);
    while (at < n) {
        let f = body[at];
        let b2 = next_code(body, at + w);
        let b3 = next_code(body, b2 + w);
        let fused = 0;
        if (f == insn.F_MOV_D_R && b2 + w <= n
            && body[at + 7] == 64 && body[at + 6] == insn.R_RAX
            && body[at + 1] != insn.R_RSP && body[at + 2] != insn.R_RSP
            && body[b2] == insn.F_PUSH_R
            && body[b2 + 1] == body[at + 6] && body[b2 + 2] == 64
            && b3 < n && insn.ir_kills_reg(body, b3, insn.R_RAX)) {
            // mov slot, %rax; push %rax -> push slot
            let m0 = body[at + 1];
            let m1 = body[at + 2];
            let m2 = body[at + 3];
            let m3 = body[at + 4];
            let m4 = body[at + 5];
            wp = copy_locs(body, at + w, b2, wp);
            body[wp] = insn.F_PUSH_M;
            body[wp + 1] = m0;
            body[wp + 2] = m1;
            body[wp + 3] = m2;
            body[wp + 4] = m3;
            body[wp + 5] = m4;
            for i in 6..w { body[wp + i] = 0; };
            wp += w;
            fused = 2;
        } else if (f == insn.F_MOV_I_R && b2 + w <= n
            && body[at + 2] == insn.R_RAX && body[at + 3] == 64
            && body[b2] == insn.F_PUSH_R && body[b2 + 1] == insn.R_RAX && body[b2 + 2] == 64
            && body[at + 1] >= -2147483648 && body[at + 1] <= 2147483647
            && b3 < n && insn.ir_kills_reg(body, b3, insn.R_RAX)) {
            // mov $imm, %rax; push %rax -> push $imm
            let imm = body[at + 1];
            wp = copy_locs(body, at + w, b2, wp);
            body[wp] = insn.F_PUSH_I;
            body[wp + 1] = imm;
            for i in 2..w { body[wp + i] = 0; };
            wp += w;
            fused = 2;
        } else if (f == insn.F_MOV_D_R && b2 + w <= n
            && body[at + 7] == 64 && body[b2] == insn.F_MOV_R_D
            && body[b2 + 1] == body[at + 6] && body[b2 + 2] == 64
            && body[at + 1] != body[at + 6] && body[at + 2] != body[at + 6]
            && same_mem(body, at + 1, b2 + 3)) {
            // a load immediately written back to the same slot: the store
            // changes nothing, so it goes and the load (and %rax, which the
            // next instruction may read) stays.
            for i in 0..w { body[wp + i] = body[at + i]; };
            wp += w;
            wp = copy_locs(body, at + w, b2, wp);
            fused = 2;
        } else if (f == insn.F_MOV_R_R && b3 + w < n
            && insn.ir_kills_reg(body, b3 + w, insn.R_RCX)
            && body[at + 1] == insn.R_RAX && body[at + 2] == 64
            && body[at + 3] == insn.R_RCX && body[at + 4] == 64
            && body[b2] == insn.F_POP_R && body[b2 + 1] == insn.R_RAX && body[b2 + 2] == 64
            && body[b3 + 1] == insn.R_RCX && body[b3 + 2] == 64
            && body[b3 + 3] == insn.R_RAX && body[b3 + 4] == 64
            && (body[b3] == insn.F_ADD_R_R || body[b3] == insn.F_IMUL_R_R
                || body[b3] == insn.F_AND_R_R || body[b3] == insn.F_OR_R_R
                || body[b3] == insn.F_XOR_R_R)) {
            // mov %rax,%rcx; pop %rax; op %rcx,%rax -> pop %rcx; op
            // (commutative only: the operand order swaps, the result does not)
            wp = copy_locs(body, at + w, b2, wp);
            body[wp] = insn.F_POP_R;
            body[wp + 1] = insn.R_RCX;
            body[wp + 2] = 64;
            for i in 3..w { body[wp + i] = 0; };
            wp += w;
            wp = copy_locs(body, b2 + w, b3, wp);
            for i in 0..w { body[wp + i] = body[b3 + i]; };
            wp += w;
            fused = 3;
        };
        if (fused == 0) {
            if (wp != at) { for i in 0..w { body[wp + i] = body[at + i]; }; };
            wp += w;
            at += w;
        } else {
            at = (if (fused == 2) { b2 } else { b3 }) + w;
        };
    };
    while (len(body) > wp) { body.remove(len(body) - 1); };
    body
};

// A leaf returning a constant (or an empty unit initializer) needs
// neither the four-byte frame setup nor the four-byte teardown. Match
// only a straight-line body with no stack operands, calls or raw text.
def trivial_frame(body: [long], tail: long) -> long {
    let w = insn.IR_W;
    let start = 0;
    while (start < tail && (body[start] == insn.IR_LABEL || body[start] == insn.IR_LOC)) { start += w; };
    if (start + 2 * w > tail || body[start] != insn.F_PUSH_R
        || body[start + 1] != insn.R_RBP || body[start + 2] != 64
        || body[start + w] != insn.F_MOV_R_R || body[start + w + 1] != insn.R_RSP
        || body[start + w + 2] != 64 || body[start + w + 3] != insn.R_RBP
        || body[start + w + 4] != 64) { return -1; };
    let at = start + 2 * w;
    while (at < tail) {
        let f = body[at];
        if (f != insn.IR_LABEL && f != insn.IR_LOC
            && !(f == insn.F_MOV_I_R && body[at + 2] == insn.R_RAX)) { return -1; };
        at += w;
    };
    start
};

def optimize(body: [long], mode: str) -> [long] {
    optimize_with(body, policy_for("x86-64", mode))
}

def optimize_with(body: [long], policy: OptPolicy) -> [long] {
    // One private buffer for both compactions; units keep their original IR.
    let clean = cleanup(body[:]);
    if (len(clean) != len(body)) { clean = cleanup(clean); };
    clean = fuse(clean);
    let tail = return_tail(clean);
    let frame = if (policy.omit_trivial_frame && !hard.enabled(hard.ALL_FRAMES | hard.ZERO)) { trivial_frame(clean, tail) } else { -1 };
    let out: [long] = [];
    // Keep unchanged runs in clean until a rewrite changes the length.
    // Many functions need no second output buffer at all.
    let start = 0;
    let at = 0;
    while (at < len(clean)) {
        let f = clean[at];
        let p = next_code(clean, at + insn.IR_W);
        if (frame >= 0 && (at == frame || at == tail)) {
            for i in start..at { out += clean[i]; };
            at += 2 * insn.IR_W;
            start = at;
            continue;
        };
        if (policy.goal == "size" && f == insn.F_MOV_R_R && p < len(clean)
            && clean[p] == insn.F_MOV_R_R && clean[at + 2] == 64 && clean[at + 4] == 64
            && clean[p + 2] == 64 && clean[p + 4] == 64
            && clean[at + 1] == clean[p + 3] && clean[at + 3] == clean[p + 1]) {
            // mov a,b followed by mov b,a. Keep the first and any .loc.
            for i in start..p { out += clean[i]; };
            at = p + insn.IR_W;
            start = at;
            continue;
        };
        if (policy.zero_via_xor && f == insn.F_MOV_I_R && clean[at + 1] == 0 && clean[at + 3] == 64
            && p < len(clean) && insn.ir_kills_flags(clean[p])) {
            let r = clean[at + 2];
            clean[at] = insn.F_XOR_R_R;
            clean[at + 1] = r;
            clean[at + 2] = 32;
            clean[at + 3] = r;
            clean[at + 4] = 32;
            for i in 5..insn.IR_W { clean[at + i] = 0; };
        } else if !policy.zero_via_xor && f == insn.F_XOR_R_R && insn.ir_self_xor(clean, at, clean[at + 1])
            && p < len(clean) && insn.ir_kills_flags(clean[p]) {
            clean[at] = insn.F_MOV_I_R
            clean[at + 2] = clean[at + 1]
            clean[at + 1] = 0
            clean[at + 3] = 64
            clean[at + 4] = 0
        } else if (policy.compact_small_imm && f == insn.F_MOV_I_R && clean[at + 3] == 64
            && clean[at + 2] != insn.R_RSP && clean[at + 1] >= -128 && clean[at + 1] <= 127) {
            // Three/four bytes instead of five to seven; flags are preserved.
            // Generated Y code has no red zone: all live slots are above rsp.
            for i in start..at { out += clean[i]; };
            start = at + insn.IR_W;
            out = insn.ir_push(out, insn.F_PUSH_I, clean[at + 1], 0, 0, 0, 0, 0, 0);
            out = insn.ir_push(out, insn.F_POP_R, clean[at + 2], 64, 0, 0, 0, 0, 0);
        } else if (!policy.share_return_tail && tail >= 0 && f == insn.F_JMP_L
            && returns_to(clean, tail, clean[at + 1])) {
            for i in start..at { out += clean[i]; };
            start = at + insn.IR_W;
            for i in tail..len(clean) { out += clean[i]; };
        };
        at += insn.IR_W;
    };
    if (start == 0) { return clean; };
    for i in start..len(clean) { out += clean[i]; };
    out
};

export { set_goal, goal, optimize, optimize_with, policy_for, opt_arch, OptPolicy };
