import target from "../target.y"
import arch from "../arch_x64.y"
import asm from "../asm.y"
import elf from "../elf.y"
import enc from "../enc64.y"
import hard from "../harden.y"
import ir from "../ir.y"
import lab from "../labels.y"
import opt from "../optimize.y"

test small_addresses {
    import std.test;
    if target_arch() != "x64" || target_os() != "linux" { test.skip("x86-64 ELF only") }
    let saved = opt.goal()
    let mask = hard.mask
    defer opt.set_goal(saved)
    defer hard.select(mask)
    let start = asm.part_text(".text\n_start:\n")
    let data = asm.part_text(".section .rodata\nname:\n.zero 9\n")
    let push = [ir.F_PUSH_R, ir.R_RAX, 64, 0, 0, 0, 0, 0]
    let addr = [ir.F_LEA_P_R, -1, -1, 1, 0, lab.lbl_new("name+8"), ir.R_RAX, 64]
    let ret = [ir.F_RET, 0, 0, 0, 0, 0, 0, 0]
    // The first LEA can fold into its push. The second supplies two pushes.
    let body = asm.part_ir(addr + push + addr + push + push + ret, [], 0, false)
    let parts = [start, body, data]
    opt.set_goal("size")
    hard.select(0)
    for debug in [false, true] {
        let image = asm.asm_assemble(parts, debug)
        assert image.ok, image.error
        let off = elf.elf_code_off(0)
        let pointer = enc.le32(elf.elf_base() + off + 13 + 8)
        let first: [byte] = [0x68]
        let last: [byte] = [0x50, 0x50, 0xc3]
        assert image.bytes[off:off + 13] == first + pointer + (0xb8 as byte) + pointer + last
    }
    // A large BSS needs no large fixture. The widened forms set RAX and
    // push it separately, and the final target includes their full length.
    let bss = asm.part_text(".section .bss\n.zero 2147483648\nname:\n.zero 9\n")
    let huge = asm.asm_assemble([start, body, bss], false)
    assert huge.ok, huge.error
    let off = elf.elf_code_off(2147483648 + 9)
    let base = elf.elf_base() + off + 24 + elf.elf_bss_from_ro(24, 0)
    let wide: [byte] = [0x48, 0xb8]
    assert huge.bytes[off:off + 10] == wide + enc.le64(base + 2147483648 + 8)
    assert huge.bytes[off + 10] == 0x50
    for mode in ["speed", "size"] {
        opt.set_goal(mode)
        hard.select(mode == "size" ? hard.PIE : 0)
        let image = asm.asm_assemble(parts, false)
        assert image.ok, image.error
        let lea: [byte] = [0x48, 0x8d, 0x05]
        let at = elf.elf_code_off(0)
        assert image.bytes[at:at + 3] == lea
    }
    // A PE image has a high preferred base. IR must retain the same
    // RIP-relative loads and separate pushes as the text assembler.
    let saved_target = res_target
    defer { res_target = saved_target }
    res_target = "win"
    hard.select(0)
    let text = "lea name+8(%rip), %rax\npush %rax\n"
    let plain = asm.asm_assemble([start, asm.part_text(text + text + "push %rax\nret\n"), data], false)
    let pe = asm.asm_assemble(parts, false)
    assert plain.ok && pe.ok, plain.error + pe.error
    assert pe.bytes == plain.bytes
}

test literal_pool_collisions {
    let table = asm.labmap_new(8)
    assert asm.labmap_put(table, "", 1, 17)
    assert asm.labmap_put(table, "h", 1, 23)
    assert asm.labmap_get(table, "").off == 17
    assert asm.labmap_get(table, "h").off == 23
    assert !asm.labmap_put(table, "", 1, 99)
    assert asm.labmap_get(table, "").off == 17
}

test cascading_jumps {
    import std.test;
    if target_is_aarch64() || target_is_windows() { test.skip("x86-64 ELF only") }
    // Growing the second jump moves the first past +127. The backward
    // jump must account for both changes.
    let text = ".text\n_start:\njmp near\njmp far\n.zero 125\nnear:\njmp _start\n.zero 128\nfar:\nret\n"
    for debug in [false, true] {
        let image = asm.asm_assemble([asm.part_text(text)], debug)
        assert image.ok, image.error
        let code = image.bytes[elf.elf_code_off(0):]
        let forward: [byte] = [233, 130, 0, 0, 0, 233, 2, 1, 0, 0]
        let backward: [byte] = [233, 116, 255, 255, 255]
        assert code[:10] == forward
        assert code[135:140] == backward
    }
}
