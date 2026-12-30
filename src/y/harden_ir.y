import hard from "./harden.y";
import ir from "./ir.y";
import lab from "./labels.y";

def branch(out: [long], form: long, name: str) -> [long] {
    ir.ir_push(out, form, lab.lbl_new(name), 0, 0, 0, 0, 0, 0)
};

// Reserve the top two words of the frame. Keep the saved frame chain,
// argument addresses and alignment unchanged, including in packed bodies.
def move_locals(body: [long], at: long) -> void {
    let p = at + 1;
    for k in ir.ir_form(body[at]).kinds {
        if (k == ir.O_MEM && body[p] == ir.R_RBP && body[p + 3] < 0) { body[p + 3] -= 16; }
        p += ir.ir_kind_words(k);
    }
};

def frame_setup(out: [long], size: long, guard: bool) -> [long] {
    if (guard) { size += 16; }
    if (enabled(CLASH) && size >= 4096) {
        out = ir.ir_push(out, ir.F_MOV_I_R, size, ir.R_R11, 64, 0, 0, 0, 0);
        out = branch(out, ir.F_CALL_L, "y_chkstk");
    }
    if (size > 0) { out = ir.ir_push(out, ir.F_SUB_I_R, size, ir.R_RSP, 64, 0, 0, 0, 0); }
    if (guard) {
        out = ir.ir_push(out, ir.F_MOV_P_R, -1, -1, 1, 0, lab.lbl_new("y_stack_canary"), ir.R_R11, 64);
        out = ir.ir_push(out, ir.F_MOV_R_D, ir.R_R11, 64, ir.R_RBP, -1, 1, -8, -1);
        out = ir.ir_push(out, ir.F_XOR_R_R, ir.R_R11, 32, ir.R_R11, 32, 0, 0, 0);
    }
    out
};

def frame_end(out: [long], guard: bool) -> [long] {
    if (guard) {
        out = ir.ir_push(out, ir.F_MOV_P_R, -1, -1, 1, 0, lab.lbl_new("y_stack_canary"), ir.R_R11, 64);
        out = ir.ir_push(out, ir.F_CMP_M_R, ir.R_RBP, -1, 1, -8, -1, ir.R_R11, 64);
        out = branch(out, ir.F_JNE_L, "y_stack_chk_fail");
        out = ir.ir_push(out, ir.F_XOR_R_R, ir.R_R11, 32, ir.R_R11, 32, 0, 0, 0);
    }
    if (enabled(ZERO)) { out = branch(out, ir.F_CALL_L, "y_scrub_frame"); }
    out
};

def needs_init() -> bool { enabled(RELRO | HEAP | CANARY | MDWE | NODUMP) };

// The optimizer may duplicate a return sequence. Check every teardown.
// Run before obfuscation so the frame and indirect calls are still explicit.
def instrument(body: [long], name: str, regions: bool) -> [long] {
    if (!enabled(CLASH | CANARY | ZERO | CET | CFI | RELRO | HEAP | MDWE | NODUMP)) { return body; }
    let w = ir.IR_W;
    let hook = "";
    let setup = -1;
    let guard = enabled(ALL_FRAMES);
    let at = 0;
    while (at < len(body)) {
        let f = body[at];
        if (f == ir.F_MOV_R_R && body[at + 1] == ir.R_RSP && body[at + 3] == ir.R_RBP) { setup = at; }
        if (f == ir.F_CALL_L || f == ir.F_CALL_IND || (f == ir.F_LEA_D_R && body[at + 1] == ir.R_RBP)) { guard = true; }
        at += w;
    }
    guard = guard && enabled(CANARY) && setup >= 0 && name != "_start";
    let out: [long] = [];
    at = 0;
    while (at < len(body)) {
        let f = body[at];
        // The old packed sequence tests the enter hook for null before
        // calling it. Keep that test, replacing the pointer with a boolean.
        if (enabled(RELRO | CFI) && f == ir.F_MOV_P_R) {
            let cell = lab.lname(body[at + 5]);
            if (cell == "y_rg_henter" || cell == "y_rg_hleave") {
                hook = cell == "y_rg_henter" ? "y_heapblk_enter" : "y_heapblk_leave";
                out = ir.ir_push(out, ir.F_MOV_I_R, regions ? 1 : 0, ir.R_RAX, 64, 0, 0, 0, 0);
                at += w;
                continue;
            }
        }
        if (f == ir.F_CALL_IND && len(hook) > 0) {
            if (regions) { out = branch(out, ir.F_CALL_L, hook); }
            hook = "";
            at += w;
            continue;
        }
        if (guard && f < ir.IR_LABEL) { move_locals(body, at); }
        if (f == ir.F_MOV_R_R && body[at + 1] == ir.R_RBP && body[at + 3] == ir.R_RSP) {
            out = frame_end(out, guard);
        }
        if (f == ir.F_CALL_IND && enabled(CFI)) {
            // gen_indirect reloads the closure below its arguments.
            // gen_call_top pushes a closure taking no arguments.
            let arity = 0;
            if (at >= 2 * w && body[at - 2 * w] == ir.F_MOV_D_R) { arity = body[at - 2 * w + 4]; }
            out = ir.ir_push(out, ir.F_MOV_I_R, arity, ir.R_R10, 64, 0, 0, 0, 0);
            out = branch(out, ir.F_CALL_L, "y_cfi_check");
        }
        for j in at..at+w { out += body[j]; }
        if (at == 0 && f == ir.IR_LABEL && enabled(CET) && !(target_is_aarch64() && name == "_start")) {
            out = ir.ir_push(out, ir.F_ENDBR64, 0, 0, 0, 0, 0, 0, 0);
        }
        if (name == "_start" && needs_init() &&
            ((!target_is_windows() && f == ir.F_MOV_R_P && lab.lname(body[at + 7]) == "y_gc_stack_top")
            || (target_is_windows() && f == ir.F_CALL_L && lab.lname(body[at + 1]) == "y_w_self_test"))) {
            out = branch(out, ir.F_CALL_L, "y_harden_init");
        }
        if (at == setup) {
            let size = 0;
            if (at+w < len(body) && body[at+w] == ir.F_SUB_I_R && body[at+w+2] == ir.R_RSP) {
                at += w;
                size = body[at+1];
            }
            out = frame_setup(out, size, guard);
        }
        at += w;
    }
    out
};

// Runtime snippets use the same Y stack convention on both architectures.
def win_protect() -> str {
    "y_win_protect:\n    push %rbp\n    mov %rsp, %rbp\n    and $-16, %rsp\n    sub $48, %rsp\n" +
    "    lea 32(%rsp), %r9\n    mov y_iat_VirtualProtect(%rip), %rax\n    call *%rax\n" +
    "    test %eax, %eax\n    jz y_harden_fail\n    mov %rbp, %rsp\n    pop %rbp\n    ret\n"
};

def prctl(option: long, arg: long) -> str {
    "    mov $157, %eax\n    mov $" + option as str + ", %edi\n    mov $" + arg as str + ", %esi\n" +
    "    xor %edx, %edx\n    xor %r10d, %r10d\n    xor %r8d, %r8d\n    syscall\n" +
    (option == 65 ? "    cmp $-22, %rax\n    je y_mdwe_done\n" : "") +
    "    test %rax, %rax\n    jne y_harden_fail\n" + (option == 65 ? "y_mdwe_done:\n" : "")
};

def startup(apis: str) -> str {
    let s = "y_harden_init:\n";
    if (enabled(CANARY | HEAP)) {
        s += "    lea y_stack_canary(%rip), %rax\n    push %rax\n    push $16\n    call y_os_random\n" +
            "    add $16, %rsp\n    cmp $16, %rax\n    jne y_harden_fail\n" +
            "    mov y_stack_canary(%rip), %rax\n    and $-256, %rax\n" +
            "    mov $1, %rcx\n    shl $63, %rcx\n    or %rcx, %rax\n    mov %rax, y_stack_canary(%rip)\n    xor %eax, %eax\n";
    }
    if (enabled(MDWE)) { s += prctl(65, 1); }
    if (enabled(NODUMP)) { s += prctl(4, 0); }
    if (enabled(RELRO | HEAP)) {
        if (target_is_windows()) {
            s += apis + "    lea y_roinit_lo(%rip), %rcx\n    mov $4096, %edx\n    mov $2, %r8d\n    call y_win_protect\n";
        } else {
            s += "    lea y_roinit_lo(%rip), %rdi\n    mov $" + page() as str + ", %rsi\n" +
                "    mov $1, %edx\n    mov $10, %eax\n    syscall\n    test %rax, %rax\n    jne y_harden_fail\n";
        }
    }
    s + "    ret\n"
};

def helpers(apis: str, maps: bool) -> str {
    let s = "";
    if (needs_init()) { s += startup(apis); }
    if (target_is_windows() && enabled(RELRO | HEAP)) { s += win_protect(); }
    if (enabled(CANARY)) {
        s += "y_stack_chk_fail:\n    push $2\n    lea y_stack_msg(%rip), %rax\n    push %rax\n" +
            "    mov $y_stack_msg_end-y_stack_msg, %rax\n    push %rax\n    call y_os_write\n    ud2\n" +
            ".section .rodata\ny_stack_msg:\n.ascii \"runtime error: stack smashing detected\\n\"\ny_stack_msg_end:\n.text\n";
    }
    if (enabled(CLASH)) {
        // Probe from the caller's pre-allocation SP without changing its frame.
        s += "y_chkstk:\n    lea 8(%rsp), %r10\nyprobe_loop:\n    sub $4096, %r10\n" +
            "    movb $0, (%r10)\n    sub $4096, %r11\n    cmp $4096, %r11\n    jae yprobe_loop\n" +
            "    sub %r11, %r10\n    movb $0, (%r10)\n    ret\n";
    }
    if (enabled(ZERO)) {
        s += "y_scrub_frame:\n    lea 8(%rsp), %r11\n    xor %ecx, %ecx\nyscrub_loop:\n" +
            "    cmp %rbp, %r11\n    jae yscrub_end\n    mov %rcx, (%r11)\n    add $8, %r11\n    jmp yscrub_loop\n" +
            "yscrub_end:\n    xor %edx, %edx\n    xor %esi, %esi\n    xor %edi, %edi\n    xor %r8d, %r8d\n" +
            "    xor %r9d, %r9d\n    xor %r10d, %r10d\n    xor %r11d, %r11d\n    ret\n";
    }
    if (enabled(CFI)) {
        // Binary search 16-byte entries. Preserve the callee in rax
        // and the expected argument byte count in r10 throughout.
        s += "y_cfi_check:\n    lea y_cfi_targets(%rip), %rcx\n    lea y_cfi_end(%rip), %rdx\n" +
            "    lea y_cfi_check(%rip), %r11\nycfi_loop:\n    cmp %rdx, %rcx\n    jae y_cfi_trap\n" +
            "    mov %rdx, %r9\n    sub %rcx, %r9\n    shr $1, %r9\n    and $-16, %r9\n    add %rcx, %r9\n" +
            "    movslq (%r9), %r8\n    add %r11, %r8\n    cmp %rax, %r8\n    je ycfi_args\n    jb ycfi_next\n" +
            "    mov %r9, %rdx\n    jmp ycfi_loop\nycfi_next:\n    lea 16(%r9), %rcx\n    jmp ycfi_loop\n" +
            "ycfi_args:\n    cmp 8(%r9), %r10\n    jne y_cfi_trap\n    ret\ny_cfi_trap:\n    ud2\n";
    }
    if (enabled(HEAP) && maps) { s += heap_helpers(); }
    if (enabled(OVERFLOW)) { s += "y_overflow_trap:\n    ud2\n"; }
    if (needs_init()) { s += "y_harden_fail:\n    ud2\n"; }
    s
};

def cfi_collect(body: [long], targets: {str => bool}) -> void {
    let at = 0;
    while (at < len(body)) {
        if (body[at] == ir.F_LEA_P_R && body[at+6] == ir.R_RCX) {
            targets[lab.lname(body[at+5])] = true;
        }
        at += ir.IR_W;
    }
};

def cfi_entry(name: str, body: [long]) -> str {
    let at = 0;
    let args = 0;
    while (at < len(body)) {
        if (body[at] == ir.F_RET_I) { args = body[at+1]; break; }
        at += ir.IR_W;
    }
    ".long " + name + "-y_cfi_check\n.zero 4\n.quad " + args as str + "\n"
};

// Expand runtime-only sequences after shaking. Packed and source runtime
// blocks both use the same eight-word IR and label identities here.
def append_lines(out: [long], txt: [str], lines: str) -> [long] {
    for line in lines.split("\n") {
        if (len(line) == 0) { continue; }
        if (line.ends_with(":")) { out = branch(out, ir.IR_LABEL, line[:len(line)-1]); }
        else {
            out = ir.ir_push(out, ir.IR_TEXT, len(txt), 0, 0, 0, 0, 0, 0);
            txt += "    " + line;
        }
    }
    out
};

// Replay the statically selected resolver calls before sealing the IAT
// and API cache. The NTDLL syscall lookup already runs in y_w_self_test.
def win_apis(body: [long], txt: [str]) -> str {
    let out = "";
    let at = 0;
    while (at < len(body)) {
        if (body[at] == ir.F_CALL_L && lab.lname(body[at+1]).starts_with("y_w_api")) {
            let start = at - ir.IR_W;
            while (start >= 0 && at-start <= 5 * ir.IR_W) {
                if (ir.ir_render(body, txt, start, 0) == "    lea yw_apis(%rip), %rcx") {
                    // CreateThread uses cache slot zero, loading the symbol
                    // name just before the cell instead of after its offset.
                    if (start + ir.IR_W == at) { start -= ir.IR_W; }
                    while (start <= at) {
                        out += ir.ir_render(body, txt, start, 0) + "\n";
                        start += ir.IR_W;
                    }
                    // Refuse an unresolved import before freezing the cache.
                    out += "    test %rax, %rax\n    jz y_harden_fail\n";
                    break;
                }
                start -= ir.IR_W;
            }
        }
        at += ir.IR_W;
    }
    out
};

def runtime(body: [long], txt: [str], names: [str], force_pie: bool) -> [long] {
    // DLLs and their clients cannot reserve the fixed virtual range used
    // for Y fork: other images in the process can already occupy it.
    let windows_pie = target_is_windows() && (force_pie || enabled(PIE));
    if (mask == 0 && !windows_pie) { return body; }
    let out: [long] = [];
    let at = 0;
    let block = "";
    let direct = enabled(RELRO | CFI);
    let threads = "y_gc_safepoint" in names;
    let regions = "y_region_more" in names;
    let safe = false;
    while (at < len(body)) {
        let pos = at;
        at += ir.IR_W;
        let f = body[pos];
        if (f == ir.IR_LABEL) {
            block = lab.lname(body[pos+1]);
            out = branch(out, f, block);
            if (enabled(CET) && block in ["y_thread_start", "y_join_code", "y_w_fork_child", "y_gc_safepoint",
                "y_gc_chunk_add_locked", "y_gc_alloc_free_locked", "y_region_roots", "y_region_more", "y_heapblk_enter",
                "y_heapblk_leave", "yw_gui_wndproc"]) {
                out = ir.ir_push(out, ir.F_ENDBR64, 0, 0, 0, 0, 0, 0, 0);
            }
            continue;
        }
        let line = ir.ir_render(body, txt, pos, 0).trim();
        // A collector waiting for this exiting thread also holds the
        // deregistration flag. Park on contention so both can progress.
        if (block == "yts_unlink_try" && line == "mov $1, %rax" && threads) {
            out = branch(out, ir.F_CALL_L, "y_gc_safepoint");
        }
        if (target_is_aarch64() && enabled(CLASH)) {
            if (block == "y_spawn_stack" && line == "mov $4096, %rsi") { body[pos+1] = 65536; }
            if (f == ir.F_MOV_I_R || f == ir.F_ADD_I_R) {
                if (body[pos+1] == 8392704 || body[pos+1] == 8392688) { body[pos+1] += 61440; }
            }
            if (block == "y_spawn_stack" && line == "mov 32(%r12), %rsi") {
                out = append_lines(out, txt, "test %rax, %rax\njs y_alloc_fail");
            }
        }
        if (target_is_windows() && block == "ywfc_zap" && line == "mov %rax, yw_wsa(%rip)" && needs_init()) {
            out = append_lines(out, txt, "call y_harden_init\nxor %eax, %eax");
        }
        if (windows_pie && block == "yam_locked") {
            if (line == "mov yw_hint(%rip), %rax") { out = append_lines(out, txt, "xor %eax, %eax"); }
            continue;
        }
        if (direct) {
            // The parent sets a fork marker in the child's copied BSS.
            // Its value must never determine the address of the branch.
            if (block == "y_wst_path_sep" && line == "jmp *%rax") {
                out = append_lines(out, txt, "y_w_fork_child" in names ? "jmp y_w_fork_child" : "ud2");
                continue;
            }
            if (block == "yre_mark" && line == "lea y_region_more(%rip), %rdx") {
                out = append_lines(out, txt, "mov $1, %rdx");
                continue;
            }
            if (block == "y_alloc_more" && line == "mov 32(%rax), %rax") { continue; }
            if (block == "yhe_link" && line == "lea y_region_roots(%rip), %rdx") {
                out = append_lines(out, txt, "mov $1, %rdx");
                continue;
            }
            if (line.starts_with("mov %rdx, y_gc_") && line.ends_with("_fn(%rip)")) { continue; }
            if (line.starts_with("mov %rdx, y_rg_h")) { continue; }
            if (line.starts_with("mov y_gc_safe_fn(")) { safe = true; }
            if (line.starts_with("mov y_gc_") && line.index_of("_fn(%rip)") >= 0) {
                let reg = line[line.index_of(", ") + 2:];
                out = append_lines(out, txt, threads ? "mov y_heap+24(%rip), " + reg : "mov $0, " + reg);
                continue;
            }
            if (safe && (line.starts_with("call *") || line.starts_with("jmp *"))) {
                safe = false;
                out = append_lines(out, txt, threads ? (line.starts_with("call") ? "call" : "jmp") + " y_gc_safepoint" : "ud2");
                continue;
            }
            if (line == "call *%rax" && block in ["yam_free_lk","yam_chunk1_lk","yam_chunk2_lk","ygr_bss"]) {
                let target = block == "yam_free_lk" ? "y_gc_alloc_free_locked" : "y_gc_chunk_add_locked";
                if (block == "ygr_bss") { target = "y_region_roots"; }
                out = append_lines(out, txt, target in names ? "call " + target : "ud2");
                continue;
            }
            if (line == "jmp *%rax" && block == "y_alloc_more") {
                out = append_lines(out, txt, regions ? "jmp y_region_more" : "ud2");
                continue;
            }
        }
        if (enabled(CFI) && line == "call *%rax" && block in ["y_thread_start", "y_fork_child_go", "ywfc_go"]) {
            out = append_lines(out, txt, "xor %r10d, %r10d\ncall y_cfi_check");
        }
        if (enabled(ZERO) && block == "ygfr_tab" && line == "mov %r15, (%r14)") {
            out = append_lines(out, txt, "mov %r15, %rcx\nxor %eax, %eax\nyzero_run:\nsub $8, %rcx\n" +
                "mov %rax, (%r14,%rcx,1)\ntest %rcx, %rcx\njnz yzero_run");
        }
        if (enabled(HEAP)) {
            let replacement = heap_op(block, line);
            if (len(replacement) > 0) { out = append_lines(out, txt, replacement); continue; }
        }
        for j in pos..at { out += body[j]; }
    }
    out
};

// Every mapping has a leading and trailing inaccessible page. Round again
// here because shared runtime code sizes allocations in 4 KiB units.
def heap_helpers() -> str {
    let p = page() as str;
    let round = "    add $" + (page()-1) as str + ", %rsi\n    and $-" + p + ", %rsi\n";
    let s = "y_guard_map:\n    push %rbx\n    push %rsi\n" + round +
        "    add $" + (page()*2) as str + ", %rsi\n    call y_alloc_map\n    mov %rax, %rbx\n" +
        "    call y_guard_page\n    mov (%rsp), %rsi\n" + round +
        "    add $" + p + ", %rbx\n    lea (%rbx,%rsi,1), %rax\n    call y_guard_page\n" +
        "    mov %rbx, %rax\n    pop %rsi\n    pop %rbx\n    ret\ny_guard_page:\n";
    if (target_is_windows()) {
        s += "    mov %rax, %rcx\n    mov $4096, %edx\n    mov $1, %r8d\n    jmp y_win_protect\n";
    } else {
        s += "    mov %rax, %rdi\n    mov $" + p + ", %rsi\n    xor %edx, %edx\n    mov $10, %eax\n" +
            "    syscall\n    test %rax, %rax\n    jne y_harden_fail\n    ret\n";
    }
    // A 48-bit length/flags field, with a keyed 16-bit check on size and
    // address. Mark and pointer-free bits change in place during collection.
    s + "y_heap_tag:\n    mov 8(%rsp), %rax\n    shl $16, %rax\n    shr $16, %rax\n" +
        "    mov %rax, %rcx\n    and $-8, %rax\n    mov 16(%rsp), %rdx\n    xor %rdx, %rax\n" +
        "    mov y_heap_secret(%rip), %rdx\n    or $1, %rdx\n    imul %rdx, %rax\n" +
        "    shr $48, %rax\n    shl $48, %rax\n    or %rcx, %rax\n    ret\n" +
        "y_heap_corrupt:\n    ud2\n"
};

def header_op(addr: str, value: str, store: bool, nullable: bool) -> str {
    let s = "push %rax\npush %rcx\npush %rdx\npush %" + addr + "\npush " + (store ? "%" + value : "(%" + addr + ")") +
        "\ncall y_heap_tag\n";
    if (store) { s += "mov 8(%rsp), %rdx\nmov %rax, (%rdx)\n"; }
    else {
        if (nullable) { s += "mov (%rsp), %rdx\ntest %rdx, %rdx\nje yhskip_" + addr + "\n"; }
        s += "cmp (%rsp), %rax\njne y_heap_corrupt\n";
        if (nullable) { s += "yhskip_" + addr + ":\n"; }
    }
    s + "add $16, %rsp\npop %rdx\npop %rcx\npop %rax"
};

def link_mask(addr: str) -> str {
    "push %rbx\nlea 8(%" + addr + "), %rbx\nshr $12, %rbx\nxor %rbx, %r8\n" +
    "mov y_heap_secret(%rip), %rbx\nxor %rbx, %r8\npop %rbx"
};

// The runtime labels identify the phases of the allocator. Empty means
// leave the instruction intact. Only header operations consume tag bits.
def heap_op(block: str, line: str) -> str {
    if (line == "call y_alloc_map") { return "call y_guard_map"; }
    if (line == "call y_gc_unmap") {
        return "sub $" + page() as str + ", %rdi\nadd $" + (page()*3-1) as str +
            ", %rsi\nand $-" + page() as str + ", %rsi\ncall y_gc_unmap";
    }
    if (block == "y_alloc" && line == "lea 15(%rdi), %rax") {
        return "mov %rdi, %rax\nshr $47, %rax\njnz y_heap_corrupt\n" + line;
    }
    if ((block == "y_alloc_go" || block == "y_gc_close") && line == "mov %r11, (%rdx)") { return header_op("rdx","r11",true,false); }
    if (block == "y_threads_on" && line == "mov %rsi, (%rdx)") { return header_op("rdx","rsi",true,false); }
    if (block == "y_alloc_out" && line == "mov %rdx, (%rax)") { return header_op("rax","rdx",true,false); }
    if (block == "ygfr_tab" && line == "mov %r15, (%r14)") { return header_op("r14","r15",true,false); }
    if (block == "ygaf_list" && line == "mov %r10, (%r11)") { return header_op("r11","r10",true,false); }
    if (block.starts_with("ygaf_") && line == "mov %r8, (%rax)") { return header_op("rax","r8",true,false); }
    if (block == "ygp1_block" && line == "mov (%r12), %r15") { return header_op("r12","",false,true) + "\n" + line; }
    if (block == "y_gc_mark" && line == "mov (%rdi), %rax") { return header_op("rdi","",false,false) + "\n" + line; }
    if (block == "ygc_sweep_block" && line == "test %rax, %rax") {
        // Pass 1 has already validated all headers. Recheck before following the size.
        return header_op("r13","",false,true) + "\n" + line;
    }
    if ((block == "ygaf_tab" || block == "ygaf_hi") && line == "mov 8(%rax), %r8") {
        let idx = block == "ygaf_tab" ? "%rcx" : "%r9";
        return header_op("rax","",false,false) + "\nmov (%rax), %r8\nshl $16, %r8\nshr $19, %r8\n" +
            "cmp " + idx + ", %r8\njne y_heap_corrupt\n" + line + "\n" + link_mask("rax");
    }
    if (block == "ygfr_tab" && line == "mov %r8, 8(%r14)") { return link_mask("r14") + "\n" + line; }
    if (block == "ygaf_list" && line == "mov %r8, 8(%r11)") { return link_mask("r11") + "\n" + line; }
    // The owned strings' sweep and free (arch/own.s) read headers too.
    if (block == "yown_sweep_size" && line == "mov %rax, %rsi") { return header_op("r13","",false,false) + "\n" + line; }
    if (line.starts_with("and $-8, ") && block in ["ygr_found","ygp1_block","ygd_loop","ygc_sweep_block","ygaf_hi","ygaf_whole",
        "yown_free_hdr","yown_poison_hdr","yown_sweep_size","yown_live_size"]) {
        let reg = line[9:];
        return "shl $16, " + reg + "\nshr $16, " + reg + "\n" + line;
    }
    ""
};
