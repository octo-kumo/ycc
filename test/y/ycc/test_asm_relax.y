import target from "../../../src/y/target.y"
import arch from "../../../src/y/arch_x64.y"
import asm from "../../../src/y/asm.y"
import elf from "../../../src/y/elf.y"

// Empty strings and colliding keys occupy distinct slots in the literal pool.
let table = asm.labmap_new(8)
asm.labmap_put(table, "", 1, 17)
asm.labmap_put(table, "h", 1, 23)
if asm.labmap_get(table, "").off != 17 || asm.labmap_get(table, "h").off != 23 { exit(1) }
if asm.labmap_put(table, "", 1, 99) || asm.labmap_get(table, "").off != 17 { exit(1) }

// The first displacement starts at +127. Growing the second jump moves
// near out of range. The backward jump must account for both changes.
if !target_is_aarch64() && !target_is_windows() {
    let text = ".text\n_start:\njmp near\njmp far\n.zero 125\nnear:\njmp _start\n.zero 128\nfar:\nret\n"
    for debug in [false, true] {
        let image = asm.asm_assemble([asm.part_text(text)], debug)
        if !image.ok { eprintln(image.error); exit(1) }
        let code = image.bytes[elf.elf_code_off(0):]
        let forward: [byte] = [233, 130, 0, 0, 0, 233, 2, 1, 0, 0]
        let backward: [byte] = [233, 116, 255, 255, 255]
        for i, b in forward { if code[i] != b { exit(1) } }
        for i, b in backward { if code[135 + i] != b { exit(1) } }
    }
}
