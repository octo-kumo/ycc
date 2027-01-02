import target from "../target.y"
import tags from "../tags.y"
import arch from "../arch_x64.y"
import asm from "../asm.y"
import hard from "../harden.y"
import ir from "../ir.y"
import lab from "../labels.y"
import small from "../x64_size.y"
import outline from "../x64_outline.y"

let framed = [ir.IR_LABEL, 7, 0, 0, 0, 0, 0, 0,
    ir.F_PUSH_R, ir.R_RBP, 64, 0, 0, 0, 0, 0,
    ir.F_MOV_R_R, ir.R_RSP, 64, ir.R_RBP, 64, 0, 0, 0]
let end = [ir.F_RET, 0, 0, 0, 0, 0, 0, 0]
let loc = [ir.IR_LOC, 1, 10, 0, 0, 0, 0, 0]

def call(id: long) -> [long] { [ir.F_CALL_L, id, 0, 0, 0, 0, 0, 0] }

def rewrite(pool: small.SizePool, body: [long]) -> [long] {
    let copy = framed + body + end
    outline.outline_body(copy, pool.code, pool.leaves)
    let stop = len(copy) - ir.IR_W
    assert copy[:len(framed)] == framed && copy[stop:] == end
    copy[len(framed):stop]
}

def frequent(pool: small.SizePool, body: [long]) -> [long] {
    for _ in 0..7 { rewrite(pool, body) }
    rewrite(pool, body)
}

def load(off: long) -> [long] { [ir.F_MOV_D_R, ir.R_RBP, -1, 1, off, -1, ir.R_RAX, 64] }

test overlapping_choices {
    let a = load(-160)
    let b = load(-168)
    let c = load(-176)
    let d = load(-184)
    // Skip the first available match if a longer one starts at b.
    let pool = small.new_pool()
    let first = frequent(pool, a + b)
    let later = frequent(pool, b + c + d)
    assert first[0] == ir.F_CALL_L && later[0] == ir.F_CALL_L
    assert rewrite(pool, a + b + c + d) == a + later

    // Conversely two disjoint pairs save more than the longer prefix.
    let other = small.new_pool()
    let triple = frequent(other, a + b + c)
    let left = frequent(other, a + b)
    let right = frequent(other, c + d)
    assert triple[0] == ir.F_CALL_L && left[0] == ir.F_CALL_L && right[0] == ir.F_CALL_L
    assert rewrite(other, a + b + c + d) == left + right
}

test local_pair {
    let seq = load(-192) + load(-200) + load(-208)
    let pool = small.new_pool()
    // Earlier streamed bodies can't be rewritten. Two occurrences in
    // the same body can both pay for an otherwise cold leaf.
    assert rewrite(pool, seq) == seq && rewrite(pool, seq) == seq
    assert !len(pool.code)
    let local = small.new_pool()
    let result = rewrite(local, seq + loc + seq)
    assert local.code[8:] == seq + end
    let use = call(local.code[1])
    assert result == use + loc + use
    assert rewrite(local, seq) == use
}

def seed(pool: small.SizePool, seq: [long]) -> void {
    let body = framed + seq + end
    outline.outline_body(body, pool.code, pool.leaves, true)
    assert body == framed + seq + end && !len(pool.code)
}

test forecast {
    let seq = load(-192) + load(-200) + load(-208)
    let once = small.new_pool()
    seed(once, seq)
    assert rewrite(once, seq) == seq && !len(once.code)
    let pair = small.new_pool()
    seed(pair, seq)
    seed(pair, seq)
    let first = rewrite(pair, seq)
    assert first == call(pair.code[1]) && pair.code[8:] == seq + end
    assert rewrite(pair, seq) == first
    // The count pass can predict a match that disappears during local
    // optimization. Never cross the surviving debug boundary to recover it.
    let split = load(-192) + loc + load(-200) + load(-208)
    assert rewrite(pair, split) == split
}

test forecast_order {
    // Packed and source builds may encounter the same labels in the
    // opposite interning order. Check the counter slots, not just hits.
    let a = small.new_pool()
    let b = small.new_pool()
    let prefix = load(-168) + load(-176)
    for _ in 0..3 {
        seed(a, call(17) + prefix + call(43))
        seed(b, call(43) + prefix + call(17))
    }
    assert len(a.leaves.seeds) && a.leaves.seeds == b.leaves.seeds
    let left = rewrite(a, prefix + call(43))
    let right = rewrite(b, prefix + call(17))
    assert left == call(a.code[1]) && right == left
    assert a.code[len(a.code) - 7] == 43 && b.code[len(b.code) - 7] == 17
}

test forecast_collision {
    let pool = small.new_pool()
    let seq = [ir.F_MOV_I_R, 4294967296, ir.R_RAX, 64, 0, 0, 0, 0] + load(-160)
    seed(pool, seq)
    seed(pool, seq)
    assert rewrite(pool, seq) == call(pool.code[1])
    // Same low 32 bits, hence identical key. Compare the full operands.
    let other = seq[:]
    other[1] += 4294967296
    assert rewrite(pool, other) == other && pool.code[8:] == seq + end
}

test last_argument {
    let pool = small.new_pool()
    let prior = call(lab.lbl_new("yfn_prior"))
    let peek = [ir.F_MOV_0_R, ir.R_RSP, -1, 1, -1, -1, ir.R_RCX, 64]
    let more = [ir.F_MOV_D_R, ir.R_RSP, -1, 1, 24, -1, ir.R_RDX, 64]
    let push = [ir.F_PUSH_R, ir.R_RDX, 64, 0, 0, 0, 0, 0]
    let target = lab.lbl_new("yfn_next")
    let args = peek + more + push + call(target)
    let result = frequent(pool, prior + args)
    assert result == prior + push + call(pool.code[1])
    // Frameless even on PE: read past the return address and the reserved
    // argument, overwrite just that argument, then jump, never call again.
    assert pool.code[8:] == [ir.F_MOV_D_R, ir.R_RSP, -1, 1, 16, -1, ir.R_RCX, 64,
        ir.F_MOV_D_R, ir.R_RSP, -1, 1, 40, -1, ir.R_RDX, 64,
        ir.F_MOV_R_D, ir.R_RDX, 64, ir.R_RSP, -1, 1, 8, -1,
        ir.F_JMP_L, target, 0, 0, 0, 0, 0, 0]
    assert rewrite(pool, prior + args) == result
    // A newly hoisted push must not become part of the PE prologue.
    // There may still be a profitable suffix starting after the peek.
    assert rewrite(pool, loc + args)[:len(loc) + len(peek)] == loc + peek
    let only = loc + more + push + call(target)
    assert frequent(pool, only) == only
    assert frequent(pool, loc + push + only) == loc + push + only
    let source = framed + prior + args + end
    let protected = source[:]
    let previous = hard.mask
    hard.select(hard.CET)
    small.shrink(protected, pool)
    hard.select(previous)
    assert protected == source
}

test register_argument {
    let pool = small.new_pool()
    let alloc = lab.lbl_new("y_alloc")
    let tick = lab.lbl_new("y_region_tick")
    let setup = [ir.F_PUSH_I, 48, 0, 0, 0, 0, 0, 0, ir.F_POP_R, ir.R_RDI, 64, 0, 0, 0, 0, 0]
    let address = [ir.F_LEA_D_R, ir.R_RBP, -1, 1, -168, -1, ir.R_RDI, 64]
    let a = frequent(pool, setup + call(alloc))
    assert a == call(pool.code[1])
    assert pool.code[8:] == [ir.F_MOV_I_R, 48, ir.R_RDI, 64, 0, 0, 0, 0,
        ir.F_JMP_L, alloc, 0, 0, 0, 0, 0, 0]
    let at = len(pool.code)
    let b = frequent(pool, address + call(tick))
    assert b == call(pool.code[at + 1])
    assert pool.code[at + 8:] == address + [ir.F_JMP_L, tick, 0, 0, 0, 0, 0, 0]
    let indirect = [ir.F_CALL_IND, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    for arg in [setup, address] {
        for suffix in [indirect, loc + call(alloc), end] {
            let body = load(-192) + arg + suffix
            assert frequent(pool, body) == body
        }
    }
    for i in [1, 2, 3, 5, 6, 7] {
        let bad = address + call(tick)
        bad[i] = i == 6 ? ir.R_RSI : bad[i] + 1
        assert frequent(pool, bad) == bad
    }
}

test mixed_arguments {
    let pool = small.new_pool()
    let prior = call(lab.lbl_new("yfn_setup"))
    let target = lab.lbl_new("yfn_mixed")
    let word = lab.lbl_new("y_size_word_test")
    let reserve = [ir.F_PUSH_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let args = load(-176) + [ir.F_PUSH_M, ir.R_RAX, -1, 1, 168, -1, 0, 0,
        ir.F_PUSH_I, -128, 0, 0, 0, 0, 0, 0,
        ir.F_MOV_0_R, ir.R_RSP, -1, 1, -1, -1, ir.R_RCX, 64,
        ir.F_PUSH_R, ir.R_RCX, 64, 0, 0, 0, 0, 0,
        ir.F_PUSH_M, -1, -1, 1, 0, word, 0, 0] + call(target)
    let result = frequent(pool, prior + args)
    assert result == prior + reserve + reserve + reserve + reserve + call(pool.code[1])
    // The peek reads the just-pushed integer, not the original top or
    // the helper's return address. All four words are live at the jump.
    assert pool.code[8:] == load(-176) + [
        ir.F_MOV_D_R, ir.R_RAX, -1, 1, 168, -1, ir.R_RAX, 64,
        ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RSP, -1, 1, 32, -1,
        ir.F_MOV_I_D, -128, ir.R_RSP, -1, 1, 24, -1, 0,
        ir.F_MOV_D_R, ir.R_RSP, -1, 1, 24, -1, ir.R_RCX, 64,
        ir.F_MOV_R_D, ir.R_RCX, 64, ir.R_RSP, -1, 1, 16, -1,
        ir.F_MOV_P_R, -1, -1, 1, 0, word, ir.R_RAX, 64,
        ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RSP, -1, 1, 8, -1,
        ir.F_JMP_L, target, 0, 0, 0, 0, 0, 0]
}

test peak_depth {
    let pool = small.new_pool()
    let prior = call(lab.lbl_new("yfn_setup"))
    let target = call(lab.lbl_new("yfn_use"))
    let save = [ir.F_PUSH_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let restore = [ir.F_POP_R, ir.R_RDX, 64, 0, 0, 0, 0, 0]
    let seq = load(-160) + save + load(-168) + save + restore + load(-176)
    let result = frequent(pool, prior + seq + target)
    // Two slots are necessary, but only one argument survives. RET 8
    // removes the spare word before the caller makes the original call.
    assert result == prior + save + save + call(pool.code[1]) + target
    assert pool.code[8:] == load(-160) + [
        ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RSP, -1, 1, 16, -1] + load(-168) + [
        ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RSP, -1, 1, 8, -1,
        ir.F_MOV_D_R, ir.R_RSP, -1, 1, 8, -1, ir.R_RDX, 64] + load(-176) + [
        ir.F_RET_I, 8, 0, 0, 0, 0, 0, 0]
}

test memory_argument_liveness {
    let pool = small.new_pool()
    let prior = call(lab.lbl_new("yfn_setup"))
    let memory = [ir.F_PUSH_M, ir.R_RBP, -1, 1, -152, -1, 0, 0]
    let other = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, -160, -1, ir.R_RCX, 64]
    let seq = prior + load(-168) + memory + other + loc
    let kill = [ir.F_POP_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let save = [ir.F_PUSH_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let result = frequent(pool, seq + kill)
    assert result == prior + save + call(pool.code[1]) + loc + kill
    // Reusing the exact same window is unsafe if the next instruction
    // reads rax, even via an address, an indirect call or a branch.
    let read = [ir.F_MOV_D_R, ir.R_RAX, -1, 1, 8, -1, ir.R_RAX, 64]
    let indirect = [ir.F_CALL_IND, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let edge = [ir.F_JZ_L, lab.lbl_new("yL_cold"), 0, 0, 0, 0, 0, 0]
    let partial = [ir.F_MOV_I_R, 1, ir.R_RAX, 8, 0, 0, 0, 0]
    for use in [read, save, partial + save, indirect, edge, call(lab.lbl_new("y_unknown"))] {
        assert rewrite(pool, seq + use + kill) == seq + use + kill
    }
}

test argument_barriers {
    let pool = small.new_pool()
    let prior = call(lab.lbl_new("yfn_setup"))
    let target = call(lab.lbl_new("yfn_last"))
    let push = [ir.F_PUSH_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let prefix = prior + load(-248)
    let indirect = [ir.F_CALL_IND, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let pop = [ir.F_POP_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    for suffix in [push + indirect, push + loc + target, pop + push + target, push + end] {
        assert frequent(pool, prefix + suffix) == prefix + suffix
    }
    for reg in [ir.R_RSP, ir.R_RBP, ir.R_RDI] {
        let bad = push[:]
        bad[1] = reg
        assert frequent(pool, prefix + bad + target) == prefix + bad + target
    }
    let narrow = push[:]
    narrow[2] = 32
    assert frequent(pool, prefix + narrow + target) == prefix + narrow + target
    let memory = [ir.F_PUSH_M, ir.R_RBP, -1, 1, -160, -1, 0, 0]
    for i in [1, 2, 3, 5] {
        let bad = memory[:]
        bad[i] = i == 3 ? 2 : ir.R_RSP
        assert frequent(pool, prefix + bad + target) == prefix + bad + target
    }
    assert !len(pool.code)
}
