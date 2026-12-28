// Load an ELF64 boot module. Use the same checked, packed header and
// program table as execve; callers historically use zero for load failure.
import kernel;

const STACK_BYTES = 65536;

def elf_ok(phys: long, size: long) -> bool {
    kernel.image_header(phys, size) is Ok<*kernel.ElfHeader>
};

def elf_map(phys: long, size: long) -> long {
    try kernel.image_map(kernel.vm_current(), phys, size) catch _ => 0
};

// The program's initial stack spans 64 KiB. On execve the top page
// is already mapped, so only the fifteen pages below it are needed.
def elf_stack_pages(base: long, limit: long, args: [str], env: [str]) -> long {
    let dir = kernel.vm_current();
    let va = base;
    while va < limit {
        let page = kernel.page_alloc();
        if page == 0 { return 0 }
        if !kernel.vm_map(dir, va, page, kernel.PTE_U | kernel.PTE_W) { kernel.page_free(page); return 0 }
        va += 4096;
    }
    kernel.exec_stack(base, STACK_BYTES, args, env)
};

def elf_restack(args: [str], env: [str]) -> long {
    elf_stack_pages(kernel.EXEC_STACK + 4096 - STACK_BYTES, kernel.EXEC_STACK, args, env)
};

def elf_setup_stack(args: [str]) -> long {
    elf_stack_pages(kernel.EXEC_STACK, kernel.EXEC_STACK + STACK_BYTES, args, [])
};

def elf_load(phys: long, size: long, args: [str]) -> long {
    let entry = elf_map(phys, size);
    if entry == 0 { return 0 }
    let sp = elf_setup_stack(args);
    if sp == 0 { return 0 }
    kernel.enter_user(entry, sp, 514);
    0
};
