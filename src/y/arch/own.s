# own.s -- strings with one owner, freed without a collector.
# Linked only into a program the ownership pass (src/y/own.y) rewrote (native.y
# uses_own). Target-independent: it maps and unmaps through the allocator.
#
# An owned string is always a block of the allocator, never a literal and never
# another value's string, so freeing it needs no test of where it came from.
# Two layouts reach y_own_free, told apart by the word before the length:
#   [header][len][bytes]        the header's low bits are 1 or 5
#   [header][cap|2][len][bytes] an append buffer (y_own_app); cap is a multiple
#                               of 8, so the low three bits are exactly 2
#
# y_own_free clears the block's allocated bit and counts its bytes. Nothing is
# reused then: the allocator's slow path sweeps once a quarter of the heap is
# dead (y_own_maybe), merging neighbours into runs on the collector's free
# lists. A freed block of an open region is only marked: the arena is not among
# the chunks the sweep walks, and the region's end clears it as before.
#
# With a collector linked y_own_free does nothing (linker.y); under
# --gc=poison it overwrites the string and never gives it back (y_own_poison).
# The count of dead bytes is y_gc_run, a collector cycle's flag: the two never
# run in one program, and a cell of its own would move every program's .bss.

# y_own_hold(s) -> a copy of s outside every open region, for a value that must
# outlive the region it was computed in.
y_own_hold:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    sub $32, %rsp
    mov 16(%rbp), %rbx
    lea -48(%rbp), %rdi
    call y_heapblk_enter
    mov %rbx, %rdi
    call y_own_copy
    mov %rax, %r12
    lea -48(%rbp), %rdi
    call y_heapblk_leave
    mov %r12, %rax
    add $32, %rsp
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_own_copy(%rdi = s) -> a new block with the same bytes, from wherever
# allocation goes now.
y_own_copy:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov (%rbx), %rdi
    add $16, %rdi
    call y_alloc_pf
    mov %rax, %r12
    mov (%rbx), %rcx
    mov %rcx, (%r12)
    lea 8(%rbx), %rsi
    lea 8(%r12), %rdi
    call ysc_copy
    mov (%r12), %rcx
    movb $0, 8(%r12,%rcx,1)
    mov %r12, %rax
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_own_dup(s) -> a new string equal to s (a literal stored where a free will
# follow).
y_own_dup:
    push %rbp
    mov %rsp, %rbp
    mov 16(%rbp), %rdi
    call y_own_copy
    pop %rbp
    ret

# y_own_keep(s) -> s, held outside the regions, as a value of the scope that is
# current now: s itself when no region is open, else a copy in that region.
y_own_keep:
    mov y_region+0(%rip), %rax
    test %rax, %rax
    jnz yown_keep_copy
    mov 8(%rsp), %rax
    ret
yown_keep_copy:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    sub $8, %rsp
    mov 16(%rbp), %rdi
    call y_own_copy
    mov %rax, %rbx
    mov 16(%rbp), %rax
    push %rax
    call y_own_free
    add $8, %rsp
    mov %rbx, %rax
    add $8, %rsp
    pop %rbx
    pop %rbp
    ret

# y_own_app(s, x, own) -> s ++ x, for `s += x` on an owned variable. `own` is
# what the variable must free, 0 for nothing. When it is s, and s is an append
# buffer with room, x goes in place; else a buffer twice the size takes both,
# outside every open region like all an owner holds, and `own` is freed, after x
# was read (x may be s).
y_own_app:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $48, %rsp
    mov 32(%rbp), %rbx
    mov 24(%rbp), %r13
    mov (%rbx), %r12
    mov (%r13), %rdx
    add %rdx, %r12
    mov 16(%rbp), %rax
    cmp %rbx, %rax
    jne yown_app_new
    mov -8(%rbx), %rdx
    mov %rdx, %rcx
    and $7, %rcx
    cmp $2, %rcx
    jne yown_app_new
    sub $2, %rdx
    lea 8(%r12), %rcx
    cmp %rdx, %rcx
    jg yown_app_new
    mov %rbx, %r14
    jmp yown_app_tail
yown_app_new:
    lea (%r12,%r12,1), %rdi
    add $23, %rdi
    and $-8, %rdi
    mov %rdi, -40(%rbp)
    lea -72(%rbp), %rdi
    call y_heapblk_enter
    mov -40(%rbp), %rdi
    add $16, %rdi
    call y_alloc_pf
    mov %rax, %r14
    lea -72(%rbp), %rdi
    call y_heapblk_leave
    mov -40(%rbp), %rdi
    add $2, %rdi
    mov %rdi, (%r14)
    add $8, %r14
    mov (%rbx), %rcx
    lea 8(%rbx), %rsi
    lea 8(%r14), %rdi
    call ysc_copy
yown_app_tail:
    mov (%rbx), %rdx
    lea 8(%r14), %rdi
    add %rdx, %rdi
    mov (%r13), %rcx
    lea 8(%r13), %rsi
    call ysc_copy
    cmp %rbx, %r14
    je yown_app_len
    mov %r12, (%r14)
    movb $0, 8(%r14,%r12,1)
    mov 16(%rbp), %rax
    push %rax
    call y_own_free
    add $8, %rsp
    jmp yown_app_out
yown_app_len:
    mov %r12, (%r14)
    movb $0, 8(%r14,%r12,1)
yown_app_out:
    mov %r14, %rax
    add $48, %rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_own_appb(s, b, own): the same for one byte, with its one-byte string in this
# frame, so a loop building a string a character at a time allocates only when
# the buffer grows.
y_own_appb:
    push %rbp
    mov %rsp, %rbp
    sub $16, %rsp
    mov 24(%rbp), %rax
    and $255, %rax
    mov %rax, -8(%rbp)
    mov $1, %eax
    mov %rax, -16(%rbp)
    mov 32(%rbp), %rax
    push %rax
    lea -16(%rbp), %rax
    push %rax
    mov 16(%rbp), %rax
    push %rax
    call y_own_app
    add $24, %rsp
    add $16, %rsp
    pop %rbp
    ret

# y_own_free(s): s is dead; nothing for 0. Leaves every register but %rax, %rcx
# and %rdi alone.
y_own_free:
    mov 8(%rsp), %rdi
    test %rdi, %rdi
    jz yown_free_out
    mov -8(%rdi), %rax
    mov %rax, %rcx
    and $7, %rcx
    cmp $2, %rcx
    jne yown_free_hdr
    sub $8, %rdi
    mov -8(%rdi), %rax
yown_free_hdr:
    and $-2, %rax
    mov %rax, -8(%rdi)
    and $-8, %rax
    mov y_gc_run(%rip), %rcx
    add %rax, %rcx
    mov %rcx, y_gc_run(%rip)
yown_free_out:
    ret

# y_own_poison: y_own_free under --gc=poison. A block that is not allocated (a
# second free, or an address no owner had) traps; the rest is overwritten with
# 0x5a, so a string read after its free has a length no memory can hold: a copy
# runs out of memory, a scan leaves the mapping, a comparison fails. The
# allocated bit stays off and nothing is reused, so every later use is seen.
y_own_poison:
    mov 8(%rsp), %rdi
    test %rdi, %rdi
    jz yown_poison_out
    mov -8(%rdi), %rax
    mov %rax, %rcx
    and $7, %rcx
    cmp $2, %rcx
    jne yown_poison_hdr
    sub $8, %rdi
    mov -8(%rdi), %rax
yown_poison_hdr:
    test $1, %rax
    jz y_own_bad
    and $-2, %rax
    mov %rax, -8(%rdi)
    and $-8, %rax
    sub $8, %rax
    lea (%rdi,%rax,1), %rcx
    mov $6510615555426900570, %rax
yown_poison_fill:
    cmp %rcx, %rdi
    jae yown_poison_out
    mov %rax, (%rdi)
    add $8, %rdi
    jmp yown_poison_fill
yown_poison_out:
    ret
y_own_bad:
    mov $1, %rax
    mov $2, %rdi
    lea ystr_own(%rip), %rsi
    mov $ystr_own_end-ystr_own, %rdx
    syscall
    mov $231, %rax
    mov $1, %rdi
    syscall
ystr_own: .ascii "ownership: freed a string that is not allocated\n"
ystr_own_end:

# y_own_maybe: y_gc_maybe without a collector, from the allocator's slow path
# outside every region. The heap is what the last sweep left plus what was
# handed out since; sweeping when a quarter of it is dead keeps the walk
# proportional to the bytes freed and the heap within 4/3 of what is live.
y_own_maybe:
    lea y_heap(%rip), %rax
    mov 16(%rax), %rdx
    mov y_gc_last(%rip), %rcx
    sub %rcx, %rdx
    mov y_gc_live(%rip), %rcx
    add %rcx, %rdx
    mov y_gc_run(%rip), %rcx
    shl $2, %rcx
    cmp %rdx, %rcx
    jb yown_maybe_out
    call y_own_sweep
yown_maybe_out:
    ret

# y_own_sweep: the collector's sweep with "allocated" for "marked". The bump
# block's tail is closed and becomes part of a run, the free lists are rebuilt
# from the walk (a run on a list may now be inside a larger one), and a
# dedicated mapping whose block is dead goes back to the system.
y_own_sweep:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8, %rsp
    lea y_heap(%rip), %rcx
    xor %esi, %esi
    mov %rsi, 32(%rcx)
    call y_gc_close
    mov 8(%rcx), %rsi
    mov %rsi, 0(%rcx)
    mov y_gc_free(%rip), %rcx
    test %rcx, %rcx
    jz yown_sweep_cleared
    mov y_gc_tabn(%rip), %rdx
    inc %rdx
    xor %eax, %eax
yown_sweep_clear:
    mov %rax, (%rcx)
    add $8, %rcx
    dec %rdx
    jnz yown_sweep_clear
    mov %rax, y_gc_tabn(%rip)
yown_sweep_cleared:
    xor %r12d, %r12d
    xor %r14d, %r14d
    xor %r15d, %r15d
    mov y_gc_all(%rip), %rbx
yown_sweep_chunk:
    test %rbx, %rbx
    jz yown_sweep_done
    mov 0(%rbx), %r13
    test %r13, %r13
    jz yown_sweep_next
yown_sweep_block:
    mov 8(%rbx), %r10
    cmp %r10, %r13
    jae yown_sweep_runend
    mov (%r13), %rax
    test %rax, %rax
    jz yown_sweep_runend
yown_sweep_size:
    mov %rax, %rsi
    and $-8, %rsi
    jz y_bad_trap
    lea (%r13,%rsi,1), %rcx
    cmp %r10, %rcx
    ja y_bad_trap
    test $1, %rax
    jz yown_sweep_dead
    test %r14, %r14
    jz yown_sweep_live
    push %rsi
    push %rsi
    call y_gc_flush_run
    pop %rsi
    pop %rsi
yown_sweep_live:
    add %rsi, %r12
    add %rsi, %r13
    jmp yown_sweep_block
yown_sweep_dead:
    cmp $0, 32(%rbx)
    jne yown_sweep_big
    test %r14, %r14
    jnz yown_sweep_more
    mov %r13, %r14
    xor %r15d, %r15d
yown_sweep_more:
    add %rsi, %r15
    add %rsi, %r13
    jmp yown_sweep_block
yown_sweep_big:
    mov 0(%rbx), %rdi
    mov 8(%rbx), %rsi
    sub %rdi, %rsi
    call y_gc_unmap
    xor %ecx, %ecx
    mov %rcx, 0(%rbx)
    jmp yown_sweep_next
yown_sweep_runend:
    call y_gc_flush_run
yown_sweep_next:
    mov 24(%rbx), %rbx
    jmp yown_sweep_chunk
yown_sweep_done:
    mov %r12, y_gc_live(%rip)
    lea y_heap(%rip), %rax
    mov 16(%rax), %rax
    mov %rax, y_gc_last(%rip)
    xor %eax, %eax
    mov %rax, y_gc_run(%rip)
    add $8, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_own_live() -> the blocks still allocated, after a sweep. For a test: a
# program whose state is bounded has as many after a million rounds as after ten
# (ytest fuzz --own).
y_own_live:
    push %rbx
    call y_own_sweep
    xor %eax, %eax
    mov y_gc_all(%rip), %rbx
yown_live_chunk:
    test %rbx, %rbx
    jz yown_live_done
    mov 0(%rbx), %rdx
    test %rdx, %rdx
    jz yown_live_next
yown_live_block:
    mov 8(%rbx), %rcx
    cmp %rcx, %rdx
    jae yown_live_next
    mov (%rdx), %rcx
yown_live_size:
    mov %rcx, %rsi
    and $-8, %rsi
    jz yown_live_next
    add %rsi, %rdx
    and $1, %rcx
    add %rcx, %rax
    jmp yown_live_block
yown_live_next:
    mov 24(%rbx), %rbx
    jmp yown_live_chunk
yown_live_done:
    pop %rbx
    ret
