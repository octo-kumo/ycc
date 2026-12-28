// The driver every `u*` case shares: the module qemu was handed with -initrd
// is a ycc-compiled Linux program, and this kernel loads it and leaves for
// ring 3.  The program is whatever the case's `.user.y` compiled to.
import kernel;
import elf from "../../os/kernel/elfload.y";

// An empty default must not cause the optimizer to drop a replacement.
def y_os_task_forked(parent: long, child: long) -> void { println("fork: ", parent, " -> ", child) }

kernel.init();
let n = kernel.mb_mod_count();
if (n == 0) { print("no initrd\n"); kernel.kexit(3); };
let phys = kernel.mb_mod_start(0);
let size = kernel.mb_mod_end(0) - phys;
println("module bytes: " + (size > 0) as str);
println("it is an elf: " + elf.elf_ok(phys, size) as str);
print("entering ring 3\n");
elf.elf_load(phys, size, ["prog"]);
print("load failed\n");
kernel.kexit(5);
