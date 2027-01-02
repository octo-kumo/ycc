# Foreign calls and callbacks. A single mutator owns this image at a time.
# Never hold its gate across an external call (including dlopen/close, whose
# constructors/destructors can call back). Waiting for a C worker running a
# callback must work just like a synchronous callback on our own thread.
#
# Every outbound frame reserves 512 bytes. Park list node at rbp-512:
#   +0 next, +8 Y stack top, +16 argv, +24..55 heap-block suspension,
#   +56..103 a suspended region arena, +104 spare. The register bank just
# above the node and all Y arguments remain visible to a nested collection.
# Do not scan the live C stack below this boundary.
y_ffi_park:
    mov y_ffi_parked(%rip), %rax
    mov %rax, -512(%rbp)
    mov y_gc_stack_top(%rip), %rax
    mov %rax, -504(%rbp)
    mov %r15, -496(%rbp)
    lea -512(%rbp), %rax
    mov %rax, y_ffi_parked(%rip)
# Switch to the heap first. A region held across a native call belongs
# exclusively to the parked stack: another thread need not return in LIFO
# order. Leave only the empty chunk cache shared.
    lea -488(%rbp), %rdi
    call y_heapblk_enter
    mov y_region+8(%rip), %rax
    mov %rax, -456(%rbp)
    test %rax, %rax
    jz yff_unlock
    mov y_region+24(%rip), %rax
    mov %rax, -448(%rbp)
    mov y_region+32(%rip), %rax
    mov %rax, -440(%rbp)
    mov y_region+40(%rip), %rax
    mov %rax, -432(%rbp)
    mov y_region+64(%rip), %rax
    mov %rax, -424(%rbp)
    mov y_region+72(%rip), %rax
    mov %rax, -416(%rbp)
    xor %eax, %eax
    mov %rax, y_region+8(%rip)
    mov %rax, y_region+24(%rip)
    mov %rax, y_region+32(%rip)
    mov %rax, y_region+40(%rip)
    mov %rax, y_region+64(%rip)
yff_unlock:
    jmp y_ffi_release

y_ffi_resume:
    lea y_ffi_gate(%rip), %rdi
    call y_gc_lock
    lea y_ffi_parked(%rip), %rcx
    lea -512(%rbp), %rax
yff_find:
    mov (%rcx), %rdx
    cmp %rax, %rdx
    je yff_unlink
    mov %rdx, %rcx
    jmp yff_find
yff_unlink:
    mov (%rax), %rdx
    mov %rdx, (%rcx)
    mov -504(%rbp), %rax
    mov %rax, y_gc_stack_top(%rip)
    mov -496(%rbp), %r15
    mov -456(%rbp), %rax
    test %rax, %rax
    jz yff_resumed
# No live Y frame is using this arena; the last region may have retained
# its empty base chunk. Return it before restoring the suspended arena.
    mov y_region+24(%rip), %rdi
    test %rdi, %rdi
    jz yff_restore
    mov 8(%rdi), %rsi
    call y_gc_unmap
yff_restore:
    mov -456(%rbp), %rax
    mov %rax, y_region+8(%rip)
    mov -448(%rbp), %rax
    mov %rax, y_region+24(%rip)
    mov -440(%rbp), %rax
    mov %rax, y_region+32(%rip)
    mov -432(%rbp), %rax
    mov %rax, y_region+40(%rip)
    mov -424(%rbp), %rax
    mov %rax, y_region+64(%rip)
    mov -416(%rbp), %rax
    mov %rax, y_region+72(%rip)
    lea -488(%rbp), %rdi
    call y_heapblk_leave
yff_resumed:
    ret

# Called by the normal collector after scanning the current Y stack.
y_ffi_roots:
    push %rbx
    push %r12
    mov y_ffi_parked(%rip), %rbx
yff_roots_next:
    test %rbx, %rbx
    jz yff_roots_done
    mov %rbx, %rdi
    mov 8(%rbx), %rsi
    call y_gc_scan_words
    mov 56(%rbx), %rax
    test %rax, %rax
    jz yff_roots_step
    mov 64(%rbx), %r12
yff_roots_region:
    test %r12, %r12
    jz yff_roots_step
    lea 32(%r12), %rdi
    mov 16(%r12), %rsi
    call y_gc_scan_words
    mov (%r12), %r12
    jmp yff_roots_region
yff_roots_step:
    mov (%rbx), %rbx
    jmp yff_roots_next
yff_roots_done:
    pop %r12
    pop %rbx
    ret

# Linux x64 graphics compatibility. A dynamically loaded or linked image
# already has a loader and TLS. Return a nonzero context to ui/gpu instead
# of starting a second ld.so and installing its thread pointer.
y_ffi_lib_host:
    mov 16(%rsp), %rcx
    mov y_ffi_got_dlopen(%rip), %rax
    mov %rax, (%rcx)
    mov 8(%rsp), %rcx
    mov y_ffi_got_dlsym(%rip), %rax
    mov %rax, (%rcx)
    mov $1, %rax
    ret

# y_os_lib_call's integer argument block has 6..24 words. Snapshot it
# before parking: graphics code reentered by a driver can reuse the block.
# Keep that copy within the scanned part of the bridge frame.
y_ffi_lib_call:
    push %rbp
    mov %rsp, %rbp
    sub $512, %rsp
    and $-16, %rsp
    mov 24(%rbp), %rcx
    cmp $24, %rcx
    ja yff_lib_size
    cmp $6, %rcx
    jae yff_lib_args
    mov $6, %rcx
yff_lib_args:
    mov 32(%rbp), %rsi
    lea -192(%rbp), %rdi
yff_lib_copy:
    mov (%rsi), %rax
    mov %rax, (%rdi)
    add $8, %rsi
    add $8, %rdi
    dec %rcx
    jnz yff_lib_copy
    call y_ffi_park
    mov 24(%rbp), %rcx
    cmp $6, %rcx
    jbe yff_lib_regs
    test $1, %rcx
    jz yff_lib_stack
    sub $8, %rsp
yff_lib_stack:
    dec %rcx
    mov -192(%rbp,%rcx,8), %rax
    push %rax
    cmp $6, %rcx
    ja yff_lib_stack
yff_lib_regs:
    mov -192(%rbp), %rdi
    mov -184(%rbp), %rsi
    mov -176(%rbp), %rdx
    mov -168(%rbp), %rcx
    mov -160(%rbp), %r8
    mov -152(%rbp), %r9
# Match the standalone y_os_lib_call bridge for fixed (float, float) calls.
    movq %rdi, %xmm0
    movq %rsi, %xmm1
    mov 40(%rbp), %r11
    xor %eax, %eax
    call *%r11
    mov %rax, -240(%rbp)
    call y_ffi_resume
    mov -240(%rbp), %rax
    jmp yff_lib_out
yff_lib_size:
    mov $-22, %rax
yff_lib_out:
    mov %rbp, %rsp
    pop %rbp
    ret
