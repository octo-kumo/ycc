import target from "../target.y"
import tags from "../tags.y"
import arch from "../arch_x64.y"
import asm from "../asm.y"
import ir from "../ir.y"
import frame from "../x64_frame.y"
import hard from "../harden.y"
import small from "../x64_size.y"

def load(off: long) -> [long] { [ir.F_MOV_D_R, ir.R_RBP, -1, 1, off, -1, ir.R_RAX, 64] }
def addr(off: long) -> [long] { [ir.F_LEA_D_R, ir.R_RBP, -1, 1, off, -1, ir.R_RDI, 64] }

def all_words(count: long) -> [long] {
    let words: [long] = []
    for i in 1..count + 1 { words += load(-8 * i) }
    words
}

test hotter_word {
    let init = [ir.F_MOV_I_D, 0, ir.R_RBP, -1, 1, -136, -1, 0]
    let store = [ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RBP, -1, 1, -136, -1]
    let inc = [ir.F_INC_D, ir.R_RBP, -1, 1, -136, -1, 0, 0]
    let loc = [ir.IR_LOC, 1, 12, 0, 0, 0, 0, 0]
    let untouched = loc + load(16) + addr(4294967312) + [ir.F_MOV_P_R, -1, -1, 1, -136, 1, ir.R_RAX, 64]
    let body = all_words(17) + init + store + inc + untouched
    frame.pack_slots(body, 17, [])
    let hot = body[16 * ir.IR_W + 4]
    assert hot >= -128 && hot < 0
    assert body[17 * ir.IR_W + 5] == hot && body[18 * ir.IR_W + 6] == hot && body[19 * ir.IR_W + 4] == hot
    assert body[20 * ir.IR_W:] == untouched
    let seen: [long] = []
    for i in 0..17 {
        let off = body[i * ir.IR_W + 4]
        assert off >= -136 && off < 0 && off % 8 == 0 && !(off in seen)
        seen += off
    }
    assert -128 in seen
}

test overlapping_reservations {
    // Different blocks reuse words 1..8 and 5..11. Both groups have
    // direct accesses as well as addresses used by runtime helpers.
    let body = all_words(19) + addr(-64) + addr(-88) + addr(-64)
    for i in 12..20 { body += load(-8 * i) + load(-8 * i) }
    frame.pack_slots(body, 19, [-64, 8, -88, 7, -64, 8])
    assert body[18 * ir.IR_W + 4] >= -128
    let first = body[4]
    assert first < -8
    for i in 0..11 { assert body[i * ir.IR_W + 4] == first - i * 8 }
    assert body[19 * ir.IR_W:22 * ir.IR_W] == addr(first - 56) + addr(first - 80) + addr(first - 56)
}

test hot_reservation {
    let body = all_words(20) + addr(-160)
    for _ in 0..4 { body += [ir.F_PUSH_M, ir.R_RBP, -1, 1, -152, -1, 0, 0] }
    frame.pack_slots(body, 20, [-160, 4])
    let base = body[20 * ir.IR_W + 4]
    assert base >= -128
    for i in 0..4 { assert body[(19 - i) * ir.IR_W + 4] == base + 8 * i }
    assert body[21 * ir.IR_W + 4] == base + 8
}

test keep_cheaper_split {
    // A large reservation can already have its most-referenced words
    // inside disp8. Moving the trailing singleton forward would cost more.
    let original = all_words(18) + addr(-136) + load(-128) + load(-128) + load(-144)
    let body = original[:]
    frame.pack_slots(body, 18, [-136, 17])
    assert body == original
}

test frame_barriers {
    let hot = all_words(17) + load(-136) + load(-136)
    for barrier in [addr(-8), load(-3), load(-144), [ir.IR_TEXT, 0, 0, 0, 0, 0, 0, 0],
        [ir.F_LEAVE, 0, 0, 0, 0, 0, 0, 0],
        [ir.F_MOV_M_R, ir.R_RBP, ir.R_RCX, 8, -24, -1, ir.R_RAX, 64],
        [ir.F_MOV_R_R, ir.R_RBP, 64, ir.R_RCX, 64, 0, 0, 0]] {
        let body = hot + barrier
        frame.pack_slots(body, 17, [])
        assert body == hot + barrier
    }
    for spans in [[-8, 2], [-16, 1], [-8, 1, -8, 1]] {
        let body = hot + addr(-8)
        frame.pack_slots(body, 17, spans)
        assert body == hot + addr(-8)
    }
    let tied = all_words(17)
    frame.pack_slots(tied, 17, [])
    assert tied == all_words(17)
}

let label = [ir.IR_LABEL, 7, 0, 0, 0, 0, 0, 0]
let enter = [ir.F_PUSH_R, ir.R_RBP, 64, 0, 0, 0, 0, 0,
    ir.F_MOV_R_R, ir.R_RSP, 64, ir.R_RBP, 64, 0, 0, 0]
let leave = [ir.F_LEAVE, 0, 0, 0, 0, 0, 0, 0]
let tail = [ir.F_MOV_R_R, ir.R_RBP, 64, ir.R_RSP, 64, 0, 0, 0,
    ir.F_POP_R, ir.R_RBP, 64, 0, 0, 0, 0, 0,
    ir.F_RET_I, 16, 0, 0, 0, 0, 0, 0]
let arg = [ir.F_PUSH_M, ir.R_RBP, -1, 1, 24, -1, 0, 0]
let hot = arg + arg + arg + arg

test cache_argument {
    let loc = [ir.IR_LOC, 7, 4, 0, 0, 0, 0, 0]
    let save = [ir.F_PUSH_R, frame.CACHE, 64, 0, 0, 0, 0, 0]
    let restore = [ir.F_POP_R, frame.CACHE, 64, 0, 0, 0, 0, 0]
    let init = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, 32, -1, frame.CACHE, 64]
    let alloc = [ir.F_SUB_I_R, 16, ir.R_RSP, 64, 0, 0, 0, 0]
    // Incoming arguments and hidden pointers move, but locals don't.
    let words = load(16) + load(-8) + load(32) + load(112)
    let code = label + loc + enter + alloc + hot + words + tail
    small.shrink(code, small.new_pool(false))
    let prefix = label + save + enter + alloc + init + save + save + save + save
    assert code == prefix + load(24) + load(-8) + load(40) + load(120) + leave + restore + tail[16:]
    let debug = label + enter + hot + tail
    small.shrink(debug, small.new_pool(true))
    assert debug == label + enter + hot + leave + tail[16:]
    let previous = hard.mask
    hard.select(hard.CANARY)
    let protected = label + enter + hot + tail
    small.shrink(protected, small.new_pool(false))
    hard.select(previous)
    assert protected == label + enter + hot + tail
}

test two_arguments {
    let use = [ir.F_MOV_D_R, ir.R_RAX, -1, 1, 8, -1, ir.R_RAX, 64]
    let first = load(16) + use
    let second = load(24) + use
    let body: [long] = []
    for _ in 0..5 { body = body + first + second }
    let code = label + enter + body + load(32) + tail
    small.shrink(code, small.new_pool(false))
    let init = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, 32, -1, frame.CACHE, 64,
        ir.F_MOV_D_R, ir.R_RBP, -1, 1, 40, -1, ir.R_R14, 64]
    assert code[40:56] == init
    assert code[56:72] == [ir.F_MOV_D_R, frame.CACHE, -1, 1, 8, -1, ir.R_RAX, 64,
        ir.F_MOV_D_R, ir.R_R14, -1, 1, 8, -1, ir.R_RAX, 64]
    assert code[len(code) - 40:] == load(48) + leave + [
        ir.F_POP_R, ir.R_R14, 64, 0, 0, 0, 0, 0,
        ir.F_POP_R, frame.CACHE, 64, 0, 0, 0, 0, 0] + tail[16:]
    // Do not widen the hidden word for a second cache.
    assert !frame.cache_plan(label + enter + body + load(112) + tail).aux
}

test cache_barriers {
    let head = label + enter
    let store = [ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RBP, -1, 1, 24, -1]
    let inc = [ir.F_INC_D, ir.R_RBP, -1, 1, 24, -1, 0, 0]
    let indexed = [ir.F_MOV_M_R, ir.R_RBP, ir.R_RCX, 8, 24, -1, ir.R_RAX, 64]
    let conflict = [ir.F_MOV_R_R, ir.R_RAX, 64, frame.CACHE, 64, 0, 0, 0]
    let base = [ir.F_MOV_D_R, frame.CACHE, -1, 1, 16, -1, ir.R_RAX, 64]
    let raw = [ir.IR_TEXT, 1, 0, 0, 0, 0, 0, 0]
    for barrier in [store, inc, addr(24), indexed, conflict, base, raw, leave, tail[:16], tail[16:],
        load(-1), load(8), load(17), load(120), [ir.F_JMP_IND, ir.R_RAX, 64, 0, 0, 0, 0, 0]] {
        let code = head + hot + barrier + tail
        assert frame.cache_plan(code).slot == 0
        assert code == head + hot + barrier + tail
    }
    // No profit on a tie. Don't cache a hidden word or a malformed frame.
    assert frame.cache_plan(head + arg + arg + arg + tail).slot == 0
    let hidden = tail[:]
    hidden[17] = 8
    assert frame.cache_plan(head + hot + hidden).slot == 0
    assert frame.cache_plan(label + hot + tail).slot == 0
    assert frame.cache_plan(head + hot + tail[:16]).slot == 0
}

let reserve = [ir.F_SUB_I_R, 400, ir.R_RSP, 64, 0, 0, 0, 0]
let far = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, -136, -1, ir.R_RAX, 64,
    ir.F_LEA_D_R, ir.R_RBP, -1, 1, -384, -1, ir.R_RDI, 64,
    ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_RBP, -1, 1, -256, -1,
    ir.F_CMP_I_D, 0, ir.R_RBP, -1, 1, -248, -1, 0,
    ir.F_PUSH_M, ir.R_RBP, -1, 1, -160, -1, 0, 0,
    ir.F_INC_D, ir.R_RBP, -1, 1, -168, -1, 0, 0,
    ir.F_MOVSD_D_R, ir.R_RBP, -1, 1, -176, -1, ir.R_XMM0, 128,
    ir.F_MOVSD_R_D, ir.R_XMM0, 128, ir.R_RBP, -1, 1, -184, -1]
let short = [ir.F_MOV_D_R, ir.R_R14, -1, 1, 120, -1, ir.R_RAX, 64,
    ir.F_LEA_D_R, ir.R_R14, -1, 1, -128, -1, ir.R_RDI, 64,
    ir.F_MOV_R_D, ir.R_RAX, 64, ir.R_R14, -1, 1, 0, -1,
    ir.F_CMP_I_D, 0, ir.R_R14, -1, 1, 8, -1, 0,
    ir.F_PUSH_M, ir.R_R14, -1, 1, 96, -1, 0, 0,
    ir.F_INC_D, ir.R_R14, -1, 1, 88, -1, 0, 0,
    ir.F_MOVSD_D_R, ir.R_R14, -1, 1, 80, -1, ir.R_XMM0, 128,
    ir.F_MOVSD_R_D, ir.R_XMM0, 128, ir.R_R14, -1, 1, 72, -1]

test frame_window {
    let head = label + enter + reserve
    let save = [ir.F_PUSH_R, ir.R_R14, 64, 0, 0, 0, 0, 0]
    let init = [ir.F_LEA_D_R, ir.R_RBP, -1, 1, -256, -1, ir.R_R14, 64]
    let restore = [ir.F_POP_R, ir.R_R14, 64, 0, 0, 0, 0, 0]
    let edges = load(-128) + load(-392)
    let original = head + far + edges + load(16) + tail
    let code = original[:]
    small.shrink(code, small.new_pool(false))
    assert code == label + save + enter + reserve + init + short + edges + load(24) + leave + restore + tail[16:]
    // Two saves shift both the argument cache's load and the hidden
    // pointer, without moving any local or changing the return immediate.
    let arg_save = [ir.F_PUSH_R, frame.CACHE, 64, 0, 0, 0, 0, 0]
    let arg_init = [ir.F_MOV_D_R, ir.R_RBP, -1, 1, 40, -1, frame.CACHE, 64]
    let arg_restore = [ir.F_POP_R, frame.CACHE, 64, 0, 0, 0, 0, 0]
    code = head + hot + far + load(32) + tail
    small.shrink(code, small.new_pool(false))
    assert code == label + arg_save + save + enter + reserve + arg_init + init
        + arg_save + arg_save + arg_save + arg_save + short + load(48) + leave + restore + arg_restore + tail[16:]
    code = original[:]
    small.shrink(code, small.new_pool(true))
    assert code == head + far + edges + load(16) + leave + tail[16:]
    let previous = hard.mask
    hard.select(hard.CANARY)
    small.shrink(original, small.new_pool(false))
    hard.select(previous)
    assert original == head + far + edges + load(16) + tail
}

test window_barriers {
    let head = label + enter + reserve
    let conflict = [ir.F_MOV_R_R, ir.R_R14, 64, ir.R_RAX, 64, 0, 0, 0]
    let base = [ir.F_MOV_D_R, ir.R_R14, -1, 1, -136, -1, ir.R_RAX, 64]
    let index = [ir.F_MOV_M_R, ir.R_RAX, ir.R_R14, 8, 0, -1, ir.R_RAX, 64]
    for barrier in [conflict, base, index, load(112), leave, tail[:16], [ir.IR_TEXT, 0, 0, 0, 0, 0, 0, 0]] {
        let code = head + far + load(16) + barrier + tail
        let original = code[:]
        assert !frame.cache_plan(code).aux && code == original
    }
    assert !frame.cache_plan(head + far[8:] + tail).aux
    assert !frame.cache_plan(label + enter + far + tail).aux
}
