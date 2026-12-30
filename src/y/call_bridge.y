// Fixed-signature C <-> Y veneers. Only the edges touch native registers;
// the shared middle operates on Y words and a bank of native argument /
// result registers in the frame. No executable heap, interpreter or libffi.
import abi from "./call_layout.y";
import foreign from "./foreign.y";
import protect from "./harden_ir.y";
import hard from "./harden.y";

// Frame layout (also used by AArch64's three C boundary instructions):
//  -224..-1 saved x64 nonvolatiles, -400..-257 lanes 0..17 (17 = target
//  or callback slot), -512..-401 park record. Native stack args and
//  indirect temporaries live below that, aligned at the outgoing SP.
def c_mem(offset: long, reg: str = "%rbp") -> str {
    (offset == 0 ? "" : offset as str) + "(" + reg + ")"
}

def c_bank(lane: long, offset: long = 0) -> str { c_mem(-400 + 8 * lane + offset) }

def c_location(slot: CSlot, inbound: bool, offset: long = 0) -> str {
    if slot.stack >= 0 {
        let pos = slot.stack + offset;
        if inbound { return c_mem((target_is_aarch64() ? 160 : 16) + pos) }
        return c_mem(pos, "%rsp")
    }
    if abi.c_hfa(slot.typ) {
        return c_bank(slot.lanes[offset / slot.typ.fields[0].width])
    }
    c_bank(slot.lanes[offset / 8], offset % 8)
}

def c_read(kind: str, addr: str) -> str {
    let op = match kind {
        "b" => "movzbq", "C" => "movzbq", "c" => "movsbq",
        "S" => "movzwq", "s" => "movswq", "i" => "movslq",
        "I" => "movl", "f" => "movl", _ => "mov"
    };
    "    " + op + " " + addr + (op == "movl" ? ", %eax\n" : ", %rax\n")
}

def c_write(width: long, addr: str) -> str {
    let op = match width { 1 => "movb %al", 2 => "movw %ax", 4 => "movl %eax", _ => "mov %rax" };
    "    " + op + ", " + addr + "\n"
}

// %r10 points at the Y object; %r11, when needed, at an indirect C
// aggregate. Do not memcpy: Y uses packed offsets even for nested records.
def c_copy_record(slot: CSlot, inbound: bool, to_y: bool) -> str {
    let lines: [str] = [];
    if slot.indirect {
        if inbound {
            lines += "    mov " + c_location(slot, true) + ", %r11\n"
        } else {
            lines += "    lea " + c_mem(slot.temp, "%rsp") + ", %r11\n";
            if !to_y { lines += "    mov %r11, " + c_location(slot, false) + "\n" }
        }
    }
    if !to_y {
        // Zero padding, never writing beyond the C caller's result buffer.
        lines += "    xor %eax, %eax\n";
        if slot.indirect {
            let at = 0;
            for width in [8, 4, 2, 1] {
                while at + width <= slot.typ.size {
                    lines += c_write(width, c_mem(at, "%r11"));
                    at += width
                }
            }
        } else if slot.stack < 0 {
            for lane in slot.lanes { lines += c_write(8, c_bank(lane)) }
        } else {
            for i in 0.. ((slot.typ.size + 7) / 8) { lines += c_write(8, c_location(slot, inbound, i * 8)) }
        }
    }
    for field in slot.typ.fields {
        let y = c_mem(field.packed_off, "%r10");
        let c = slot.indirect ? c_mem(field.native_off, "%r11") : c_location(slot, inbound, field.native_off);
        lines += c_read(field.kind, to_y ? c : y);
        lines += c_write(field.width, to_y ? y : c)
    }
    join(lines, "")
}

// Native argument (inbound) or result (outbound) -> Y value in rax.
def c_to_y(slot: CSlot, inbound: bool) -> str {
    let t = slot.typ;
    if t.kind == "v" { return "    xor %eax, %eax\n" }
    if t.kind != "R" { return c_read(t.kind, c_location(slot, inbound)) }
    "    mov $" + (t.width < 8 ? 8 : t.width) as str + ", %rdi\n    call y_alloc\n    mov %rax, %r10\n" +
    c_copy_record(slot, inbound, true) + "    mov %r10, %rax\n"
}

// Y value in rax -> native result (inbound) or argument (outbound).
def c_from_y(slot: CSlot, inbound: bool) -> str {
    if slot.typ.kind == "v" { return "" }
    if slot.typ.kind != "R" { return c_write(8, c_location(slot, inbound)) }
    "    mov %rax, %r10\n" + c_copy_record(slot, inbound, false)
}

def c_reg_move(reg: str, addr: str, save: bool) -> str {
    let op = reg.starts_with("%xmm") ? "movsd" : "mov";
    "    " + op + " " + (save ? reg + ", " + addr : addr + ", " + reg) + "\n"
}

def c_args_x64(save: bool) -> str {
    let gp = target_is_windows() ? ["%rcx", "%rdx", "%r8", "%r9"] : ["%rdi", "%rsi", "%rdx", "%rcx", "%r8", "%r9"];
    let out = "";
    for i, reg in gp { out += c_reg_move(reg, c_bank(i), save) }
    for i in 0.. (target_is_windows() ? 4 : 8) { out += c_reg_move("%xmm" + i as str, c_bank(i + 8), save) }
    out
}

def c_result_x64(save: bool) -> str {
    c_reg_move("%rax", c_bank(0), save) + c_reg_move("%rdx", c_bank(1), save) +
    c_reg_move("%xmm0", c_bank(8), save) + c_reg_move("%xmm1", c_bank(9), save)
}

def c_enter_frame(enter: bool) -> str {
    if target_is_aarch64() { return enter ? "    a64_c_enter\n" : "    a64_c_leave\n" }
    let gp = ["%rbx", "%r12", "%r13", "%r14", "%r15"];
    if target_is_windows() { gp += ["%rsi", "%rdi"] }
    let out = "";
    if enter {
        out += "    push %rbp\n    mov %rsp, %rbp\n";
        for reg in gp { out += "    push " + reg + "\n" }
        out += "    sub $" + (512 - 8 * len(gp)) as str + ", %rsp\n"
    } else { out += c_result_x64(false) }
    if target_is_windows() {
        for i in 6..16 {
            let reg = "%xmm" + i as str;
            let addr = c_mem(-64 - (i - 5) * 16);
            out += "    movdqu " + (enter ? reg + ", " + addr : addr + ", " + reg) + "\n"
        }
    }
    if enter {
        out += c_args_x64(true) + "    mov %r11, " + c_bank(17) + "\n"
    } else {
        out += "    lea " + c_mem(-8 * len(gp)) + ", %rsp\n";
        for i in 0..len(gp) { out += "    pop " + gp[len(gp) - i - 1] + "\n" }
        out += "    pop %rbp\n    ret\n"
    }
    out
}

// Loader calls follow exactly the same park and native calling convention
// as user bindings. Sample the OS error immediately, on this thread, before
// re-entering Y. Status is either a Win32 code or -dlerror() on Linux.
def c_import(name: str, args: [str]) -> str {
    let lines: [str] = [];
    for i, arg in args {
        let dst = target_is_windows() && i >= 4 ? c_mem(8 * i, "%rsp") : c_bank(i);
        lines += "    mov " + arg + ", %rax\n    mov %rax, " + dst + "\n"
    }
    let cell = (target_is_windows() ? "y_iat_" : "y_ffi_got_") + name;
    lines += "    mov " + cell + "(%rip), %rax\n    mov %rax, " + c_bank(17) + "\n" + c_invoke();
    join(lines, "")
}

def c_loader() -> str {
    let lines: [str] = [];
    for op in ["open", "symbol", "close"] {
        let label = "yff_" + op;
        lines += "y_os_ffi_" + op + ":\n" + c_out_frame(48);
        if target_is_windows() && op == "open" {
            // UTF-8 byte length (including NUL) bounds the number of
            // UTF-16 code units. Keep the allocation on the scanned stack.
            lines += "    mov 24(%rbp), %rdi\n    shl $1, %rdi\n    call y_alloc\n    mov %rax, -248(%rbp)\n"
        }
        lines += "    call y_ffi_park\n";
        if target_is_windows() {
            if op == "open" {
                lines += c_import("MultiByteToWideChar", ["$65001", "$8", "32(%rbp)", "$-1", "-248(%rbp)", "24(%rbp)"]);
                lines += "    test %eax, %eax\n    jz " + label + "_error\n";
                lines += c_import("LoadLibraryExW", ["-248(%rbp)", "$0", "$0"])
            } else if op == "symbol" {
                lines += c_import("GetProcAddress", ["32(%rbp)", "24(%rbp)"])
            } else {
                lines += c_import("FreeLibrary", ["24(%rbp)"])
            }
            lines += "    test %rax, %rax\n    jnz " + label + "_ok\n" + label + "_error:\n";
            lines += c_import("GetLastError", []);
            lines += c_read("I", c_bank(0))
        } else {
            if op == "symbol" { lines += c_import("dlerror", []) }
            if op == "open" { lines += c_import("dlopen", ["32(%rbp)", "$2"]) } // RTLD_NOW | RTLD_LOCAL
            else if op == "symbol" { lines += c_import("dlsym", ["32(%rbp)", "24(%rbp)"]) }
            else { lines += c_import("dlclose", ["24(%rbp)"]) }
            if op == "close" {
                lines += "    test %eax, %eax\n    mov $1, %rax\n    jz " + label + "_ok\n"
            } else {
                lines += "    test %rax, %rax\n    jnz " + label + "_ok\n"
            }
            lines += c_import("dlerror", []);
            lines += "    neg %rax\n"
        }
        lines += "    mov 16(%rbp), %rcx\n    mov %rax, (%rcx)\n    xor %eax, %eax\n" + label + "_ok:\n" +
        "    mov %rax, -240(%rbp)\n    call y_ffi_resume\n    mov -240(%rbp), %rax\n" + c_return(0)
    }
    join(lines, "")
}

// Let glibc set up TLS, constructor and exit handling for executables
// using the native loader. Save the original argc/argv/envp layout for
// y_argv_init. DSOs have no process entry and do not run this code.
def c_startup() -> str {
    let gate = "    mov $1, %rax\n    mov %rax, y_ffi_gate(%rip)\n    jmp _start\n";
    if target_is_windows() {
        return "y_ffi_start:\n" + c_landing() + gate +
        "y_ffi_exit:\n    call y_ffi_release\n    mov %rdx, %rcx\n    and $-16, %rsp\n    sub $32, %rsp\n" +
        "    mov y_iat_ExitProcess(%rip), %rax\n    call *%rax\n    ud2\n"
    }
    if target_is_aarch64() {
        return "y_ffi_start:\n" + c_landing() + "    a64_c_start\n" +
        "y_ffi_main:\n" + c_landing() + gate +
        "y_ffi_exit:\n    call y_ffi_release\n    a64_c_exit\n"
    }
    "y_ffi_start:\n" + c_landing() + "    mov %rsp, y_ffi_initial(%rip)\n    mov %rdx, %r9\n" +
    "    xor %ebp, %ebp\n    mov (%rsp), %rsi\n    lea 8(%rsp), %rdx\n" +
    "    and $-16, %rsp\n    push $0\n    mov %rsp, %rax\n    push %rax\n" +
    "    xor %ecx, %ecx\n    xor %r8d, %r8d\n    lea y_ffi_main(%rip), %rdi\n" +
    "    mov y_ffi_got___libc_start_main(%rip), %rax\n    call *%rax\n    ud2\n" +
    "y_ffi_main:\n" + c_landing() + gate +
    "y_ffi_exit:\n    call y_ffi_release\n    and $-16, %rsp\n    mov y_ffi_got_exit(%rip), %rax\n    call *%rax\n    ud2\n"
}

def c_landing() -> str { hard.enabled(hard.CET) ? "    endbr64\n" : "" }

def c_entry(label: str, signature: str, body: str) -> str {
    let plan = abi.c_plan(signature);
    let acquire = body == "" ? "y_ffi_reenter" : "y_ffi_acquire";
    let lines = [label + ":\n", c_landing(), c_enter_frame(true), "    call " + acquire + "\n"];
    if body == "" {
        // The thunk put the address of its slot in r11. Keep the Y
        // closure below its arguments, exactly as a Y indirect call does.
        lines += "    mov " + c_bank(17) + ", %r11\n    mov (%r11), %rax\n" +
        "    test %rax, %rax\n    jz y_ffi_invalid\n    push %rax\n" +
        "    mov 8(%r11), %rax\n    inc %rax\n    mov %rax, 8(%r11)\n"
    }
    for arg in plan.args { lines += c_to_y(arg, true) + "    push %rax\n" }
    if body == "" {
        lines += "    mov " + c_mem(8 * len(plan.args), "%rsp") + ", %rax\n    mov (%rax), %rax\n";
        if hard.enabled(hard.CFI) {
            lines += "    mov $" + (8 * len(plan.args)) as str + ", %r10\n    call y_cfi_check\n"
        }
        lines += "    call *%rax\n    add $8, %rsp\n" +
        "    mov " + c_bank(17) + ", %r11\n    mov 8(%r11), %rcx\n    dec %rcx\n    mov %rcx, 8(%r11)\n"
    } else {
        lines += "    call " + body + "\n"
    }
    lines += c_from_y(plan.result, true);
    lines += "    call y_ffi_release\n";
    lines += c_enter_frame(false);
    join(lines, "")
}

// Y stack alignment is only eight. Probe the outgoing area even when
// --harden=clash is off (Windows stack growth relies on guard pages).
def c_out_frame(space: long) -> str {
    let need = 512 + space;
    let out = "    push %rbp\n    mov %rsp, %rbp\n    and $-16, %rsp\n";
    while need >= 4096 {
        out += "    sub $4096, %rsp\n    mov %rax, (%rsp)\n";
        need -= 4096
    }
    out + "    sub $" + need as str + ", %rsp\n"
}

def c_return(n: long) -> str {
    "    mov %rbp, %rsp\n    pop %rbp\n    ret" + (n == 0 ? "" : " $" + (8 * n) as str) + "\n"
}

// Do not leave a pointer into the live C frame in the park list. The
// bank contains stable native inputs and is reused for the result.
def c_invoke() -> str {
    if target_is_aarch64() { return "    a64_c_invoke\n" }
    c_args_x64(false) + "    mov " + c_bank(17) + ", %r11\n    call *%r11\n" + c_result_x64(true)
}

def c_binding(signature: str) -> str {
    let plan = abi.c_plan(signature);
    let n = len(plan.args);
    let env = c_mem(16 + 8 * n);
    let label = "y_ffi_call_" + signature;
    let lines = ["y_ffi_bind_" + signature + ":\n",
        "    mov $24, %rdi\n    call y_alloc\n    lea " + label + "(%rip), %rcx\n    mov %rcx, (%rax)\n" +
        "    mov 16(%rsp), %rcx\n    mov %rcx, 8(%rax)\n    mov 8(%rsp), %rcx\n    mov %rcx, 16(%rax)\n    ret\n",
        label + ":\n", c_landing(), c_out_frame(plan.space)];
    // Take a lease before publishing the parked stack or handing control
    // to C. A callback can attempt to close this very library.
    lines += "    mov " + env + ", %rcx\n    mov 8(%rcx), %rax\n    test %rax, %rax\n    jz y_ffi_invalid\n" +
    "    mov %rax, " + c_bank(17) + "\n    mov 16(%rcx), %rcx\n    mov (%rcx), %rax\n" +
    "    test %rax, %rax\n    jz y_ffi_invalid\n    mov 8(%rcx), %rax\n    test %rax, %rax\n" +
    "    js y_ffi_invalid\n    inc %rax\n    mov %rax, 8(%rcx)\n";
    if plan.result.indirect {
        lines += "    lea " + c_mem(plan.result.temp, "%rsp") + ", %rax\n    mov %rax, " + c_location(plan.result, false) + "\n"
    }
    for i, arg in plan.args {
        lines += "    mov " + c_mem(16 + 8 * (n - i - 1)) + ", %rax\n" + c_from_y(arg, false)
    }
    lines += "    call y_ffi_park\n" + c_invoke() + "    call y_ffi_resume\n";
    lines += "    mov " + env + ", %rcx\n    mov 16(%rcx), %rcx\n    mov 8(%rcx), %rax\n    dec %rax\n    mov %rax, 8(%rcx)\n";
    lines += c_to_y(plan.result, false);
    lines += c_return(n);
    join(lines, "")
}

const CALLBACK_SLOTS = 32;

// One shared body plus a small, immutable code stub for each possible
// live ticket. A free slot contains no GC root. The token also protects
// against a stale *copy* of a Callback trying to release a recycled slot.
def c_callback(signature: str) -> str {
    let table = "y_ffi_slots_" + signature;
    let target = "y_ffi_callback_" + signature;
    let lines = ["y_ffi_register_" + signature + ":\n    lea " + table + "(%rip), %rax\n"];
    let stubs: [str] = [];
    let found = "yff_reg_" + signature;
    for i in 0..CALLBACK_SLOTS {
        let stub = "y_ffi_stub_" + signature + "_" + i as str;
        lines += "    lea " + stub + "(%rip), %rdx\n    mov (%rax), %rcx\n    test %rcx, %rcx\n    jz " + found + "\n    add $32, %rax\n";
        stubs += stub + ":\n" + c_landing() + "    lea " + table + "+" + (32 * i) as str + "(%rip), %r11\n    jmp " + target + "\n"
    }
    lines += "    xor %eax, %eax\n    ret\n" + found + ":\n    mov 8(%rsp), %rcx\n    mov %rcx, (%rax)\n" +
    "    mov %rdx, 16(%rax)\n    mov 24(%rax), %rcx\n    inc %rcx\n    mov %rcx, 24(%rax)\n    ret\n";
    lines += stubs;
    lines += c_entry(target, signature, "");
    join(lines, "")
}

const FFI_INVALID = "ffi: closed library or callback";

// A DSO has no process exit to reclaim the allocator, collector metadata,
// and region mappings. Prepend a private page to each map, preserving
// page alignment and the existing caller's size and clobber contract.
def c_maps() -> str {
    let page = hard.page() as str;
    "y_alloc_map:\n" +
    "    push %rsi\n    add $" + page + ", %rsi\n    call y_alloc_map_raw\n    pop %rsi\n" +
    "    mov %rsi, 16(%rax)\n    mov y_ffi_maps(%rip), %rcx\n    mov %rcx, (%rax)\n" +
    "    test %rcx, %rcx\n    jz yff_first\n    mov %rax, 8(%rcx)\n" +
    "yff_first:\n    mov %rax, y_ffi_maps(%rip)\n    add $" + page + ", %rax\n    ret\n" +
    "y_gc_unmap:\n" +
    "    push %rdi\n    push %rsi\n    sub $" + page + ", %rdi\n    add $" + page + ", %rsi\n" +
    "    mov 8(%rdi), %rcx\n    mov (%rdi), %r11\n    test %r11, %r11\n    jz yff_last\n" +
    "    mov %rcx, 8(%r11)\nyff_last:\n    test %rcx, %rcx\n    jz yff_head\n" +
    "    mov %r11, (%rcx)\n    jmp yff_free\nyff_head:\n    mov %r11, y_ffi_maps(%rip)\n" +
    "yff_free:\n    call y_gc_unmap_raw\n    pop %rsi\n    pop %rdi\n    ret\n"
}

// DT_FINI or DllMain. No allocation, loader calls, waiting, or user code
// under the loader lock. The host must quiesce users before unloading.
def c_finalizer(track: bool) -> str {
    let code = "y_ffi_fini:\n" + c_landing();
    if target_is_windows() {
        code += "    test %edx, %edx\n    jne yff_attached\n    test %r8, %r8\n    jne yff_attached\n"
    }
    code += c_enter_frame(true);
    if track {
        code += "    mov $1, %rax\n    xchg %rax, y_ffi_gate(%rip)\n    test %rax, %rax\n    jnz yff_finished\n" +
        "    mov y_ffi_parked(%rip), %rax\n    test %rax, %rax\n    jnz yff_finished\n" +
        "yff_detach:\n    mov y_ffi_maps(%rip), %rdi\n    test %rdi, %rdi\n    jz yff_finished\n" +
        "    mov (%rdi), %rax\n    mov %rax, y_ffi_maps(%rip)\n    mov 16(%rdi), %rsi\n" +
        "    add $" + hard.page() as str + ", %rsi\n    call y_gc_unmap_raw\n    jmp yff_detach\nyff_finished:\n"
    }
    code += "    mov $1, %rax\n    mov %rax, " + c_bank(0) + "\n" + c_enter_frame(false);
    if target_is_windows() { code += "yff_attached:\n    mov $1, %rax\n    ret\n" }
    code
}

def bridge_code(track: bool) -> str {
    let code: [str] = [];
    for entry in foreign.entries { code += c_entry(entry.entry, entry.signature, entry.body) }
    for signature in foreign.bindings { code += c_binding(signature) }
    for signature in foreign.callbacks { code += c_callback(signature) }
    let lock = "    lea y_ffi_gate(%rip), %rdi\n    call y_gc_lock\n    mov %rbp, y_gc_stack_top(%rip)\n";
    if foreign.shared {
        // Initialization may itself open a library or call out and thus
        // drop the gate. Other exports must not see partial globals.
        // Already registered callbacks can still run on behalf of init.
        code += "yff_wait_init:\n    call y_ffi_release\ny_ffi_acquire:\n" + lock +
        "    lea y_ffi_argv(%rip), %r15\n    mov y_ffi_ready(%rip), %rax\n    test %rax, %rax\n" +
        "    js yff_wait_init\n    jnz yff_acquired\n    mov $-1, %rax\n    mov %rax, y_ffi_ready(%rip)\n";
        if protect.needs_init() { code += "    call y_harden_init\n" }
        code += "    call y_ffi_init\n    mov $1, %rax\n    mov %rax, y_ffi_ready(%rip)\nyff_acquired:\n    ret\n"
    }
    if len(foreign.callbacks) > 0 {
        code += "y_ffi_reenter:\n" + lock;
        code += foreign.shared ? "    lea y_ffi_argv(%rip), %r15\n" : "    mov y_ffi_argv(%rip), %r15\n";
        code += "    ret\n"
    }
    code += "y_ffi_release:\n    xor %eax, %eax\n    xchg %rax, y_ffi_gate(%rip)\n    ret\n";
    if foreign.shared {
        if track { code += c_maps() }
        code += c_finalizer(track)
    }
    if len(foreign.bindings) || len(foreign.callbacks) {
        code += "y_ffi_invalid:\n    push $2\n    lea y_ffi_error(%rip), %rax\n    push %rax\n" +
        "    push $" + (len(FFI_INVALID) + 1) as str + "\n    call y_os_write\n    push $1\n    call y_os_exit\n    ud2\n"
    }
    if foreign.loader { code += c_loader() }
    if !foreign.shared { code += c_startup() }
    join(code, "")
}

def bridge_rodata() -> str { "y_ffi_error:\n.ascii \"" + FFI_INVALID + "\"\n.byte 10\n" }

def bridge_data() -> str {
    let out = "y_ffi_gate:\n.zero 8\ny_ffi_ready:\n.zero 8\ny_ffi_argv:\n.zero 32\ny_ffi_initial:\n.zero 8\ny_ffi_parked:\n.zero 8\ny_ffi_maps:\n.zero 8\n";
    for signature in foreign.callbacks {
        out += "y_ffi_slots_" + signature + ":\n.zero " + (32 * CALLBACK_SLOTS) as str + "\n"
    }
    out
}

export { bridge_code, bridge_data, bridge_rodata };
