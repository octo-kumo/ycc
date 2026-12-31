import target from "../target.y"
import arch from "../arch_x64.y"
import asm from "../asm.y"
import elf from "../elf.y"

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
