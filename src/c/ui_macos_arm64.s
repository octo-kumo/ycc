// Shared IR syscall -> Darwin C ABI. The Y stack lives in x28, never sp.
// x16,x17 are lowering temporaries, x18 is reserved by the operating system.
// Preserve the IR registers and condition codes across calls into AppKit.
.text
.p2align 2
.globl y_a64_syscall
y_a64_syscall:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #384
    mrs x16, nzcv
    stp x1, x2, [sp, #0]
    stp x3, x4, [sp, #16]
    stp x5, x6, [sp, #32]
    stp x7, x8, [sp, #48]
    stp x9, x10, [sp, #64]
    stp x11, x12, [sp, #80]
    stp x13, x14, [sp, #96]
    stp x15, x16, [sp, #112]
    stp q0, q1, [sp, #128]
    stp q2, q3, [sp, #160]
    stp q4, q5, [sp, #192]
    stp q6, q7, [sp, #224]
    stp q8, q9, [sp, #256]
    stp q10, q11, [sp, #288]
    stp q12, q13, [sp, #320]
    stp q14, q15, [sp, #352]
    mov x1, x7
    mov x3, x2
    mov x2, x6
    mov x4, x10
    mov x5, x8
    mov x6, x9
    bl _ui_host_syscall
    ldp q14, q15, [sp, #352]
    ldp q12, q13, [sp, #320]
    ldp q10, q11, [sp, #288]
    ldp q8, q9, [sp, #256]
    ldp q6, q7, [sp, #224]
    ldp q4, q5, [sp, #192]
    ldp q2, q3, [sp, #160]
    ldp q0, q1, [sp, #128]
    ldp x15, x16, [sp, #112]
    ldp x13, x14, [sp, #96]
    ldp x11, x12, [sp, #80]
    ldp x9, x10, [sp, #64]
    ldp x7, x8, [sp, #48]
    ldp x5, x6, [sp, #32]
    ldp x3, x4, [sp, #16]
    ldp x1, x2, [sp, #0]
    msr nzcv, x16
    add sp, sp, #384
    ldp x29, x30, [sp], #16
    ret
