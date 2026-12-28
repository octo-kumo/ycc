// A truncated or malformed image must not install even its first segment.
import kernel
import elf from "../../os/kernel/elfload.y"

kernel.init()
let img = kernel.pages_alloc(8192)
kernel.kzero_phys(img, 8192)
let base = kernel.DIRECT_BASE + img
let h: *kernel.ElfHeader = ptr_from(base)
let p: *kernel.ElfProgram = ptr_from(base + sizeof(kernel.ElfHeader))
let dir = kernel.vm_new_dir()

def rejected(bytes: long) -> bool {
    (kernel.image_map(dir, img, bytes) is Err<kernel.ImageError>) && kernel.vm_translate(dir, 0x400080) == 0
}
def require(ok: bool) -> void { if !ok { kernel.kexit(2) } }

require(rejected(0) && rejected(63) && rejected(512))
require(!elf.elf_ok(0x7fffffffffffffff, 64))
h.magic = 0x464c457f
h.width = 2
h.order = 1
h.ident_version = 1
h.kind = 2
h.machine = 62
h.version = 1
h.phoff = 64
h.ehsize = 64
h.phsize = 56
h.phnum = 1
h.shsize = 64
h.entry = 0x400080
p.kind = 1
p.flags = 5
p.offset = 128
p.vaddr = 0x400080
p.filesz = 4500
p.memsz = 8192
p.align = 4096
require(rejected(119) && rejected(4627))
h.phoff = 0x7fffffffffffffff
require(rejected(4628))
h.phoff = 64
h.phnum = 65535
require(rejected(4628))
h.phnum = 1
h.phsize = 55
require(rejected(4628))
h.phsize = 56
p.memsz = 4499
require(rejected(4628))
p.memsz = 8192
p.offset = -1
require(rejected(4628))
p.offset = 128
p.vaddr = 0x7fffffffffffffff
require(rejected(4628))
p.vaddr = 0x400080
p.align = 3
require(rejected(4628))
p.align = 4096
h.entry = 0x402000
require(rejected(4628))
h.entry = 0x400080
require(elf.elf_ok(img, 4628))
kernel.poke32(img + 4094, 0xabcdef01)
let entry = try kernel.image_map(dir, img, 4628) catch _ => 0
require(entry == 0x400080)
require(kernel.peek8(kernel.vm_translate(dir, 0x400ffe)) == 1)
require(kernel.peek8(kernel.vm_translate(dir, 0x401001)) == 0xab)
require(kernel.peek64(kernel.vm_translate(dir, 0x402000)) == 0)
kernel.vm_free_dir(dir)
println("ELF64: bounds, entry, page crossing and zero fill")
kernel.kexit(9)
