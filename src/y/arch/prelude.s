# Frameless: the two arguments are read off the stack (%rsp still
# holds the return address, so arg1 is at 8(%rsp)) and only the
# caller-saved registers are touched. ycc compares two strings
# 71 million times compiling itself and each comparison is a
# handful of bytes, so the old push %rbp/%rbx/%r13 ... pop
# sequence -- ten instructions, a third of the call -- was pure
# overhead.
y_str_eq:
    mov 8(%rsp), %rax
    mov 16(%rsp), %rcx
    test %rax, %rax
    jz yse_bn
    test %rcx, %rcx
    jz yse_no
    mov (%rax), %r8
    mov (%rcx), %r9
    cmp %r9, %r8
    jnz yse_no
    add $8, %rax
    add $8, %rcx
    xor %r10d, %r10d
yse_loop:
    mov %r8, %rdx
    sub %r10, %rdx
    sub $8, %rdx
    jb yse_tail
    mov (%rax,%r10,1), %rdx
    mov (%rcx,%r10,1), %r11
    cmp %r11, %rdx
    jnz yse_no
    add $8, %r10
    jmp yse_loop
yse_tail:
    mov %r8, %r10
    sub $8, %r10
    mov (%rax,%r10,1), %rdx
    mov (%rcx,%r10,1), %r11
    cmp %r11, %rdx
    jnz yse_no
    mov $1, %rax
    ret
yse_no:
    xor %eax, %eax
    ret
# arg1 was none: equal only if arg2 is too
yse_bn:
    test %rcx, %rcx
    jz yse_yes
    xor %eax, %eax
    ret
yse_yes:
    mov $1, %rax
    ret
# y_str_cmp(a, b) -> -1 / 0 / 1, lexicographic unsigned-byte
# order. Only the SIGN is meaningful to callers (types.y
# typeof_cmp, native.y gen_str_cmp), and yv.c's ys_cmp agrees
# (memcmp on the common prefix, then length), so the three
# spellings of string order all rank identically.
y_str_cmp:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r13
    push %r14
    mov 24(%rbp), %rbx
    mov 16(%rbp), %r13
    mov (%rbx), %rcx
    mov (%r13), %rdx
    add $8, %rbx
    add $8, %r13
    xor %r8d, %r8d
ysc_loop:
    cmp %rcx, %r8
    jge ysc_aend
    cmp %rdx, %r8
    jge ysc_pos
    movzbq (%rbx,%r8,1), %rax
    movzbq (%r13,%r8,1), %r14
    cmp %r14, %rax
    jl ysc_neg
    jg ysc_pos
    inc %r8
    jmp ysc_loop
ysc_aend:
    cmp %rdx, %r8
    jge ysc_zero
ysc_neg:
    mov $-1, %rax
    jmp ysc_done
ysc_pos:
    mov $1, %rax
    jmp ysc_done
ysc_zero:
    xor %eax, %eax
ysc_done:
    pop %r14
    pop %r13
    pop %rbx
    pop %rbp
    ret
y_str_cat:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r13
    push %r14
    push %r12
    mov 24(%rbp), %rbx
    mov 16(%rbp), %r13
    mov (%rbx), %rcx
    mov (%r13), %rdx
    add %rdx, %rcx
    mov %rcx, %rdi
    add $16, %rdi
    mov %rcx, %r12
    call y_alloc_pf
    mov %rax, %r14
    mov %rbx, %rsi
    add $8, %rsi
    mov %r14, %rdi
    add $8, %rdi
    mov (%rbx), %rcx
    call ysc_copy
    mov %r13, %rsi
    add $8, %rsi
    mov (%rbx), %rdx
    mov %rdi, %rdi
    add %rdx, %rdi
    mov (%r13), %rcx
    test %rcx, %rcx
    jz ysc_skip2
    call ysc_copy
ysc_skip2:
    mov %r12, (%r14)
    mov %r12, %rbx
    movb $0, 8(%r14,%rbx,1)
    mov %r14, %rax
    pop %r12
    pop %r14
    pop %r13
    pop %rbx
    pop %rbp
    ret
# y_str_app(s, x, own) -> s ++ x for `s += x` statements (see
# gen_sappend in native.y). own == 1: s came from here and nobody
# else has seen it, so x goes into its spare room when it fits.
# Its buffers are [cap][len][bytes]: the value points at len, cap
# counts the bytes after it. Room runs out: a buffer twice the
# size; s not owned: an exact copy (+8 for the word copy loop).
y_str_app:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r13
    push %r14
    push %r12
    mov 32(%rbp), %rbx
    mov 24(%rbp), %r13
    mov (%rbx), %r12
    mov (%r13), %rdx
    add %rdx, %r12
    mov 16(%rbp), %rax
    cmp $1, %rax
    jne ysa_new
    mov %r12, %rcx
    add $8, %rcx
    mov -8(%rbx), %rdx
    cmp %rdx, %rcx
    jg ysa_grow
    mov %rbx, %r14
    jmp ysa_tail
ysa_grow:
    mov %r12, %rdi
    add %rdi, %rdi
    add $16, %rdi
    jmp ysa_alloc
ysa_new:
    mov %r12, %rdi
    add $8, %rdi
ysa_alloc:
    push %rdi
    add $16, %rdi
    call y_alloc_pf
    pop %rdi
    mov %rdi, (%rax)
    lea 8(%rax), %r14
    lea 8(%rbx), %rsi
    lea 8(%r14), %rdi
    mov (%rbx), %rcx
    call ysc_copy
ysa_tail:
    lea 8(%r13), %rsi
    mov (%rbx), %rdx
    lea 8(%r14), %rdi
    add %rdx, %rdi
    mov (%r13), %rcx
    test %rcx, %rcx
    jz ysa_skip
    call ysc_copy
ysa_skip:
    mov %r12, (%r14)
    mov %r12, %rbx
    movb $0, 8(%r14,%rbx,1)
    mov %r14, %rax
    pop %r12
    pop %r14
    pop %r13
    pop %rbx
    pop %rbp
    ret
ysc_copy:
    mov %rcx, %rax
    add $7, %rax
    shr $3, %rax
    xor %r8d, %r8d
yscc_loop:
    cmp %rax, %r8
    jge yscc_done
    mov (%rsi,%r8,8), %rdx
    mov %rdx, (%rdi,%r8,8)
    inc %r8
    jmp yscc_loop
yscc_done:
    ret
y_str_join:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov 24(%rbp), %rbx
    mov 16(%rbp), %r13
    mov (%rbx), %r12
    mov 16(%rbx), %rbx
    mov (%r13), %r15
    xor %ecx, %ecx
    xor %r8d, %r8d
ysj_sum:
    cmp %r12, %r8
    jge ysj_sumd
    mov (%rbx,%r8,8), %rax
    mov (%rax), %rax
    add %rax, %rcx
    add %r15, %rcx
    inc %r8
    jmp ysj_sum
ysj_sumd:
    test %r12, %r12
    jz ysj_alloc
    sub %r15, %rcx
ysj_alloc:
    push %rcx
    mov %rcx, %rdi
    add $16, %rdi
    call y_alloc_pf
    pop %rcx
    mov %rcx, (%rax)
    mov %rax, %r14
    lea 8(%rax), %rdi
    xor %r9d, %r9d
ysj_loop:
    cmp %r12, %r9
    jge ysj_done
    test %r9, %r9
    jz ysj_elem
    lea 8(%r13), %rsi
    mov %r15, %rcx
    call ysc_copy
    add %r15, %rdi
ysj_elem:
    mov (%rbx,%r9,8), %rsi
    mov (%rsi), %rcx
    add $8, %rsi
    call ysc_copy
    add %rcx, %rdi
    inc %r9
    jmp ysj_loop
ysj_done:
    mov (%r14), %rcx
    movb $0, 8(%r14,%rcx,1)
    mov %r14, %rax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
y_div_zero:
    mov $1, %rax
    mov $2, %rdi
    lea ystr_divzero(%rip), %rsi
    mov $ystr_divzero_end-ystr_divzero, %rdx
    syscall
    mov $231, %rax
    mov $1, %rdi
    syscall
y_oob:
    mov $1, %rax
    mov $2, %rdi
    lea ystr_oob(%rip), %rsi
    mov $ystr_oob_end-ystr_oob, %rdx
    syscall
    mov $231, %rax
    mov $1, %rdi
    syscall
y_cast_trap:
    mov $1, %rax
    mov $2, %rdi
    lea ystr_cast(%rip), %rsi
    mov $ystr_cast_end-ystr_cast, %rdx
    syscall
    mov $231, %rax
    mov $1, %rdi
    syscall
# y_alloc(n) -> a payload of at least n bytes. Each block carries an 8-byte
# header at its base -- the block size in the high bits and three flags in
# the low three (1 allocated, 2 marked, 4 pointer-free) -- and the payload
# is base+8. The header costs nothing: the old allocator handed out
# p = (n + 15) & -8 bytes, whose last 8 were spare room for the word-at-a-time
# copy loops, and the payload is now p - 8 >= n with the header in those 8
# bytes. A block's size is therefore exactly the p the old allocator bumped,
# so a chunk can be walked block by block and peak memory does not move.
# `used` still counts that p, never anything extra, so heap_used() is
# unchanged.
y_alloc:
    lea 15(%rdi), %rax
    and $-8, %rax
    lea y_heap(%rip), %rcx
y_alloc_go:
    mov (%rcx), %rdx
    mov %rdx, %rdi
    add %rax, %rdi
    mov 8(%rcx), %r11
    cmp %r11, %rdi
    jg y_alloc_slow
    mov %rdi, (%rcx)
    mov 16(%rcx), %rdi
    add %rax, %rdi
    mov %rdi, 16(%rcx)
    lea 1(%rax), %r11
    mov %r11, (%rdx)
    add $8, %rdx
    mov %rdx, %rax
    ret
# y_alloc_pf(n): the same, with the pointer-free flag set -- the payload can
# never hold a heap reference (string bytes, a [byte]/[long]/... array), so
# the collector skips it instead of scanning its words.
y_alloc_pf:
    push %rbp
    mov %rsp, %rbp
    call y_alloc
    or $4, -8(%rax)
    pop %rbp
    ret
# Once a thread was spawned (y_heap's flag) the global block is empty,
# so every thread's bump on it fails and lands here, then retries in
# the thread's own block (%fs:24 points to it; arch_prelude_threads).
y_alloc_slow:
    lea y_heap(%rip), %rdx
    cmp %rdx, %rcx
    jne y_alloc_more
    mov 24(%rdx), %rdx
    test %rdx, %rdx
    je y_alloc_more
    mov %fs:24, %rcx
    jmp y_alloc_go
# y_gc_close(%rcx = a bump block {cur, end}): a free header over its unused
# tail, so the heap walk steps over it. Clobbers rdx and r11 only.
y_gc_close:
    mov (%rcx), %rdx
    mov 8(%rcx), %r11
    cmp %r11, %rdx
    jae ygcl_out
    sub %rdx, %r11
    mov %r11, (%rdx)
ygcl_out:
    ret
# Every register that can hold a live value is pushed before the collector
# runs: the stack scan is the collector's root set, and a pointer in a
# callee-saved register (an asm helper holding a fresh block in %r14, say)
# is only a root once it is on the stack. Nine pushes leave %rsp 8 mod 16,
# so a padding word keeps the calls aligned -- padding with a real register
# would clobber it, and %rax is the one the slow path returns in.
y_alloc_more:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %rsi
    push %r8
    push %r9
    push %r10
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8, %rsp
    mov %rax, %rbx
    mov %rcx, %r12
# Inside a region (y_region_enter) every allocation is the region's: no
# collection, no free list, a chunk of the region's own (y_region_more).
# Through R's word 4, so a program with no region carries none of it.
    mov y_region+0(%rip), %rax
    test %rax, %rax
    jz yam_noreg
    mov 32(%rax), %rax
    jmp *%rax
yam_noreg:
# The allocator's slow path is the safepoint: it is the one place a thread can
# be stopped, because every register that can hold a live value is already
# pushed above %rsp. The parking code itself lives in the thread runtime
# (arch/threads.s, which installs y_gc_safe_fn when the first thread spawns),
# so a program that never spawns carries none of it.
    mov y_gc_safe_fn(%rip), %rax
    test %rax, %rax
    jz yam_nostw
    call *%rax
yam_nostw:
# The heap is full: collect when the bytes handed out since the last cycle
# reach the threshold, then take a recycled block if one fits before mapping.
    call y_gc_maybe
# The free lists and the chunk registry are shared, so the thread runtime
# installs locked variants of these two calls when the first thread spawns
# (y_threads_on). A program that never spawns calls the plain functions and
# carries no lock at all.
    mov %rbx, %rdi
    mov y_gc_free_fn(%rip), %rax
    test %rax, %rax
    jnz yam_free_lk
    call y_gc_alloc_free
    jmp yam_free_done
yam_free_lk:
    call *%rax
yam_free_done:
    test %rax, %rax
    jnz y_alloc_free_hit
    mov $262144, %rsi
    cmp %rsi, %rbx
    jge y_alloc_big
    mov $4194304, %rsi
    call y_alloc_map
    mov %rax, %rdi
    mov $4194304, %rsi
    xor %edx, %edx
    mov y_gc_chunk_fn(%rip), %rax
    test %rax, %rax
    jnz yam_chunk1_lk
    call y_gc_chunk_add
    jmp yam_chunk1_done
yam_chunk1_lk:
    call *%rax
yam_chunk1_done:
    lea y_heap(%rip), %rdx
    cmp %rdx, %r12
    jne yam_nc
    xor %ecx, %ecx
    mov %rcx, 32(%r12)
    mov %r12, %rcx
    call y_gc_close
yam_nc:
    mov %rax, %rdx
    add %rbx, %rdx
    mov %rdx, 0(%r12)
    mov $4194304, %rdx
    add %rax, %rdx
    mov %rdx, 8(%r12)
    jmp y_alloc_out
y_alloc_big:
    mov %rbx, %rsi
    add $4095, %rsi
    and $-4096, %rsi
    call y_alloc_map
    mov %rax, %rdi
    mov $1, %edx
    mov y_gc_chunk_fn(%rip), %rax
    test %rax, %rax
    jnz yam_chunk2_lk
    call y_gc_chunk_add
    jmp yam_chunk2_done
yam_chunk2_lk:
    call *%rax
yam_chunk2_done:
    jmp y_alloc_out
y_alloc_free_hit:
    mov 16(%r12), %rdx
    add %rbx, %rdx
    mov %rdx, 16(%r12)
    add $8, %rax
    jmp y_alloc_ret
y_alloc_out:
    mov 16(%r12), %rdx
    add %rbx, %rdx
    mov %rdx, 16(%r12)
    lea 1(%rbx), %rdx
    mov %rdx, (%rax)
    add $8, %rax
y_alloc_ret:
    add $8, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %r10
    pop %r9
    pop %r8
    pop %rsi
    pop %rbx
    pop %rbp
    ret
# ── regions: the slow path's side ─────────
# The region runtime itself is arch/regions.s, linked only into a program
# that opens a region or a heap block. What stays here is what other code
# reaches without one: the trap (the thread runtime's first spawn tests for an
# open region), and y_alloc_more's test of the open region (y_region+0) and
# y_gc_roots' call through the hook (y_region+16), both cells regions.s fills.
y_region_trap:
    mov $1, %rax
    mov $2, %rdi
    lea ystr_region(%rip), %rsi
    mov $ystr_region_end-ystr_region, %rdx
    syscall
    mov $231, %rax
    mov $1, %rdi
    syscall
# y_gc_unmap(addr, len): the collector returns a dedicated large block to
# the kernel when a sweep finds it unreachable.
y_gc_unmap:
    mov $11, %rax
    syscall
    ret
y_alloc_map:
    mov $9, %rax
    xor %edi, %edi
    mov $3, %rdx
    mov $34, %r10
    mov $-1, %r8
    xor %r9d, %r9d
    syscall
    test %rax, %rax
    js y_alloc_fail
    ret

# ── the collector ───────────────────────────────────────────────────────
# The allocator side: every block carries an
# 8-byte size/flag header in what used to be the allocator's spare, block
# sizes are 16-byte classed, heap_used() is unchanged. The collector below
# is wired up (y_alloc_more calls y_gc_maybe / y_gc_alloc_free /
# y_gc_chunk_add) with coalescing free runs and largest-run splitting; see
# test/oom for the acceptance programs.
# One non-moving, conservative mark-sweep over every block the allocator
# hands out. A block's 8-byte header is its size in the high bits with three
# flags in the low three (1 allocated, 2 marked, 4 pointer-free). A chunk is
# one mapping (4 MB, or one dedicated large block); its blocks are walked
# from the base until a zero header, so the never-allocated tail needs no
# length. A per-chunk bit map -- one bit per 8 bytes, a set bit meaning "a
# block starts here" -- is how an interior pointer (a str's value at
# base+16, a .ptr + n) resolves to its block. Roots are the stack (its top
# was recorded by _start), the writable data (y_bss_lo/hi, the assembler's)
# and the registers y_alloc_more saved before it called in. Nothing moves,
# so every pointer stays valid; false retention is allowed, dangling is not.

# y_gc_meta_alloc(n) -> n zeroed bytes the collector owns. These mappings
# are never collected and never counted by heap_used.
# y_gc_meta_alloc: the metadata arena, under its own lock. Every thread can
# reach it (a chunk registration, a free-list table, the collector's own bit
# maps), so the raw bump it wraps is serialized.
# y_gc_lock(lk) / y_gc_unlock(lk): a spin lock on the word at %rdi. The
# collector's allocation-side state is shared by every thread; the collector's
# own cycle runs with the world stopped, so it never contends for these.
y_gc_lock:
    mov $1, %rax
ygl_try:
    xchg %rax, (%rdi)
    test %rax, %rax
    jz ygl_done
    mov $1, %rax
    jmp ygl_try
ygl_done:
    ret

y_gc_unlock:
    xor %eax, %eax
    mov %rax, (%rdi)
    ret

y_gc_meta_alloc:
    push %rbp
    mov %rsp, %rbp
    push %rdi
    lea y_gc_mlk(%rip), %rdi
    call y_gc_lock
    pop %rdi
    call y_gc_meta_alloc_raw
    push %rax
    lea y_gc_mlk(%rip), %rdi
    call y_gc_unlock
    pop %rax
    pop %rbp
    ret

y_gc_meta_alloc_raw:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    mov %rdi, %rbx
    mov y_gc_meta_cur(%rip), %rax
    mov %rax, %rdx
    add %rbx, %rdx
    mov y_gc_meta_end(%rip), %rcx
    cmp %rcx, %rdx
    ja ygma_more
    mov %rdx, y_gc_meta_cur(%rip)
    jmp ygma_out
ygma_more:
    mov $1048576, %rsi
    cmp %rsi, %rbx
    jbe ygma_map
    lea 4095(%rbx), %rsi
    and $-4096, %rsi
ygma_map:
    push %rsi
    call y_alloc_map
    pop %rsi
    mov %rax, %rdx
    add %rsi, %rdx
    mov %rdx, y_gc_meta_end(%rip)
    mov %rax, %rdx
    add %rbx, %rdx
    mov %rdx, y_gc_meta_cur(%rip)
ygma_out:
    pop %rbx
    pop %rbp
    ret

# y_gc_chunk_add(base, size) -> base: register one mapping. A 40-byte
# descriptor {base, end, map, all_next} joins y_gc_all, and one 16-byte
# window link {bucket_next, desc} per 4 MB window the mapping overlaps joins
# that window's y_gc_tab bucket, so a candidate address finds its chunk in
# one probe.
y_gc_chunk_add:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8, %rsp
    mov %rdi, %rbx
    mov %rsi, %r12
    mov %rdx, %r14
    mov y_gc_tab(%rip), %rax
    test %rax, %rax
    jnz ygca_tab
    mov $131072, %rdi
    call y_gc_meta_alloc
    mov %rax, y_gc_tab(%rip)
ygca_tab:
    mov $40, %rdi
    call y_gc_meta_alloc
    mov %rax, %r13
    mov %rbx, 0(%r13)
    mov %rbx, %rdx
    add %r12, %rdx
    mov %rdx, 8(%r13)
    mov %r14, 32(%r13)
    mov %r12, %rdi
    shr $3, %rdi
    add $7, %rdi
    shr $3, %rdi
    call y_gc_meta_alloc
    mov %rax, 16(%r13)
    mov y_gc_all(%rip), %rax
    mov %rax, 24(%r13)
    mov %r13, y_gc_all(%rip)
    mov %rbx, %r14
    shr $22, %r14
    mov 8(%r13), %r15
    dec %r15
    shr $22, %r15
ygca_win:
    mov $16, %rdi
    call y_gc_meta_alloc
    mov %r13, 8(%rax)
    mov %r14, %rdx
    and $16383, %rdx
    mov y_gc_tab(%rip), %rcx
    lea (%rcx,%rdx,8), %rdx
    mov (%rdx), %rcx
    mov %rcx, 0(%rax)
    mov %rax, (%rdx)
    cmp %r15, %r14
    jae ygca_bounds
    inc %r14
    jmp ygca_win
ygca_bounds:
    mov y_gc_lo(%rip), %rax
    test %rax, %rax
    jz ygca_setlo
    cmp %rbx, %rax
    jbe ygca_hi
ygca_setlo:
    mov %rbx, y_gc_lo(%rip)
ygca_hi:
    mov 8(%r13), %rdx
    mov y_gc_hi(%rip), %rcx
    cmp %rcx, %rdx
    jbe ygca_out
    mov %rdx, y_gc_hi(%rip)
ygca_out:
    mov %rbx, %rax
    add $8, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_gc_mark(block base): set the mark bit and push the block on the worklist.
y_gc_mark:
    mov (%rdi), %rax
    test $1, %rax
    jz ygm_no
    test $2, %rax
    jnz ygm_no
    mov %rax, %rcx
    or $2, %rcx
    mov %rcx, (%rdi)
    mov y_gc_ms_end(%rip), %rdx
    mov y_gc_ms_cur(%rip), %rcx
    cmp %rdx, %rcx
    jb ygm_push
    mov y_gc_ms_seg(%rip), %rsi
    mov %rcx, %r8
    sub %rsi, %r8
    add %r8, %r8
    mov $1048576, %r9
    cmp %r9, %r8
    jae ygm_gsz
    mov %r9, %r8
ygm_gsz:
    push %rdi
    push %r8
    mov %r8, %rdi
    call y_gc_meta_alloc
    pop %r8
    pop %rdi
    mov y_gc_ms_seg(%rip), %rsi
    mov y_gc_ms_cur(%rip), %rcx
    mov %rcx, %r9
    sub %rsi, %r9
    mov %rax, %r10
    xor %edx, %edx
ygm_gcp:
    cmp %r9, %rdx
    jae ygm_gdone
    mov (%rsi,%rdx,1), %rcx
    mov %rcx, (%r10,%rdx,1)
    add $8, %rdx
    jmp ygm_gcp
ygm_gdone:
    mov %r10, y_gc_ms_seg(%rip)
    lea (%r10,%r9,1), %rcx
    mov %rcx, y_gc_ms_cur(%rip)
    lea (%r10,%r8,1), %rdx
    mov %rdx, y_gc_ms_end(%rip)
ygm_push:
    mov %rdi, (%rcx)
    add $8, %rcx
    mov %rcx, y_gc_ms_cur(%rip)
ygm_no:
    ret

# y_gc_resolve(w): conservatively mark the block w points into, if any.
y_gc_resolve:
    mov y_gc_lo(%rip), %rax
    cmp %rax, %rdi
    jb ygr_no
    mov y_gc_hi(%rip), %rax
    cmp %rax, %rdi
    jae ygr_no
# y_gc_resolve_in: the same, for a caller that has checked the bounds
y_gc_resolve_in:
    mov %rdi, %rax
    shr $22, %rax
    and $16383, %rax
    mov y_gc_tab(%rip), %rdx
    mov (%rdx,%rax,8), %rcx
ygr_chain:
    test %rcx, %rcx
    jz ygr_no
    mov 8(%rcx), %r8
    mov 0(%r8), %r9
    test %r9, %r9
    jz ygr_next
    cmp %r9, %rdi
    jb ygr_next
    mov 8(%r8), %r10
    cmp %r10, %rdi
    jb ygr_chunk
ygr_next:
    mov 0(%rcx), %rcx
    jmp ygr_chain
ygr_chunk:
# The block w points into is the nearest block start at or below w: pass1 has
# just rebuilt the start map (a bit per 8 bytes, set at every block), so it is
# the highest set bit at or below w's, found a 64-bit word of the map at a
# time. Probing w-8 and w-16 and walking the chunk from its start for anything
# else cost 174 instructions a candidate over a self-compile, a fifth of it.
# A w past the last block's end (the chunk's unused tail) points at nothing.
    mov 16(%r8), %rdx
    mov %rdi, %r11
    sub %r9, %r11
    shr $3, %r11
    mov %r11, %rcx
    and $63, %ecx
    shr $6, %r11
# the bits at and below w's in its own word: (2 << b) - 1 is all ones for b = 63
    mov $2, %rax
    shl %cl, %rax
    dec %rax
    mov (%rdx,%r11,8), %rcx
    and %rcx, %rax
    jnz ygr_found
ygr_back:
    test %r11, %r11
    jz ygr_no
    dec %r11
    mov (%rdx,%r11,8), %rax
    test %rax, %rax
    jz ygr_back
ygr_found:
    bsr %rax, %rax
    shl $6, %r11
    add %rax, %r11
    lea (%r9,%r11,8), %rax
    mov (%rax), %rcx
    and $-8, %rcx
    add %rax, %rcx
    cmp %rcx, %rdi
    jae ygr_no
    mov %rax, %rdi
    jmp y_gc_mark
ygr_no:
    ret

# y_gc_scan_words(from, to): every 8-byte word in [from, to) is a candidate
# root.
y_gc_scan_words:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi, %rbx
    mov %rsi, %r12
    mov y_gc_lo(%rip), %r13
    mov y_gc_hi(%rip), %r14
ygsw_loop:
    cmp %r12, %rbx
    jae ygsw_done
    mov (%rbx), %rdi
    add $8, %rbx
    cmp %r13, %rdi
    jb ygsw_loop
    cmp %r14, %rdi
    jae ygsw_loop
    call y_gc_resolve_in
    jmp ygsw_loop
ygsw_done:
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_gc_roots: the stack below the entry point, the writable data, and the
# registers (already pushed on the stack by y_alloc_more).
y_gc_roots:
    push %rbp
    mov %rsp, %rbp
    mov %rsp, %rdi
# The top is THIS thread's: y_gc_stack_top is where _start recorded the main
# thread's stack, and a spawned thread runs on an 8 MiB mapping of its own
# (word 4 of its tcb; 0 for the main thread).
    lea y_heap(%rip), %rax
    mov 24(%rax), %rax
    test %rax, %rax
    jz ygr_main
    mov %fs:24, %rax
    mov 32(%rax), %rsi
    test %rsi, %rsi
    jz ygr_main
    add $8392704, %rsi
    jmp ygr_scan
ygr_main:
    mov y_gc_stack_top(%rip), %rsi
ygr_scan:
    cmp %rsi, %rdi
    jae ygr_bss
    call y_gc_scan_words
ygr_bss:
    lea y_bss_lo(%rip), %rdi
    lea y_bss_hi(%rip), %rsi
    call y_gc_scan_words
# The chunks of every region a `heap { .. }` suspended: through a pointer the
# first suspension installs, so a program with none carries no walk.
    mov y_region+16(%rip), %rax
    test %rax, %rax
    jz ygr_out
    call *%rax
ygr_out:
    pop %rbp
    ret

# y_gc_pass1: record every block start in its chunk's bit map.
y_gc_pass1:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8, %rsp
    mov y_gc_all(%rip), %rbx
ygp1_chunk:
    test %rbx, %rbx
    jz ygp1_done
    mov 0(%rbx), %r11
    test %r11, %r11
    jz ygp1_next
    mov %r11, %r12
    mov 16(%rbx), %r13
    mov 8(%rbx), %r10
# Rebuild the start map from scratch: a bit left over from a block that has
# since been coalesced into a larger free run would otherwise resolve a
# candidate to the middle of that run -- and shadow the real block, so a
# live object could go unmarked.
    mov 8(%rbx), %rdx
    sub %r11, %rdx
    add $63, %rdx
    shr $6, %rdx
    add $7, %rdx
    shr $3, %rdx
    mov %r13, %rcx
    test %rdx, %rdx
    jz ygp1_block
ygp1_zmap:
    xor %eax, %eax
    mov %rax, (%rcx)
    add $8, %rcx
    dec %rdx
    jnz ygp1_zmap
ygp1_block:
    cmp %r10, %r12
    jae ygp1_next
    mov (%r12), %r15
    and $-8, %r15
    jz ygp1_hdr0
    lea (%r12,%r15,1), %r14
    cmp %r10, %r14
    ja y_bad_trap
    mov %r12, %rcx
    sub %r11, %rcx
    shr $3, %rcx
    mov %rcx, %r9
    shr $3, %r9
    movzbq (%r13,%r9,1), %rdx
    and $7, %ecx
    mov $1, %rax
    shl %cl, %rax
    or %rax, %rdx
    mov %dl, (%r13,%r9,1)
    mov %r14, %r12
    jmp ygp1_block
# a zero size: the end of the chunk's blocks when the whole header is 0, a
# broken header otherwise
ygp1_hdr0:
    mov (%r12), %rax
    test %rax, %rax
    jnz y_bad_trap
ygp1_next:
    mov 24(%rbx), %rbx
    jmp ygp1_chunk
ygp1_done:
    add $8, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_gc_drain: process the mark worklist. A marked block's payload words are
# candidates too, unless the block is pointer-free.
y_gc_drain:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
ygd_loop:
    mov y_gc_ms_cur(%rip), %rbx
    mov y_gc_ms_seg(%rip), %rax
    cmp %rax, %rbx
    jbe ygd_done
    sub $8, %rbx
    mov %rbx, y_gc_ms_cur(%rip)
    mov (%rbx), %r12
    mov (%r12), %rax
    test $4, %rax
    jnz ygd_loop
    mov %rax, %rsi
    and $-8, %rsi
    lea 8(%r12), %rdi
    add %r12, %rsi
    call y_gc_scan_words
    jmp ygd_loop
ygd_done:
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_gc_block_begin / y_gc_block_end: a thread about to wait on a futex
# publishes state 3 ("blocked") and the %rsp the collector should scan from.
# NOTE: state 3 does NOT satisfy the stop-the-world walk (see y_gc_stw_begin):
# --gc=stress on t160_threads showed that sweeping while a mutex-waiting thread
# was "blocked" corrupts the heap, so a cycle now waits for a real park. The
# scan below still handles state 3, because that is the shape the fix wants.
#
# That %rsp is the CALLER's, not this function's (lea 8(%rsp) -- the return
# address sits at (%rsp)): this frame is gone by the time the futex syscall
# runs, and the values that matter are the ones the caller has already pushed
# -- a mutex's address in a saved %rbx, say. The contract for callers is
# therefore: a value live across this call must be in a frame slot or a pushed
# callee-saved register, because caller-saved registers are dead across a call
# (and the Y emitter keeps every live value in a slot). --gc=stress on
# t160_threads caught the first version, which published this function's own
# frame: the saved %rbx was popped before the syscall, so a mutex-waiting
# thread's only root was swept.
y_gc_block_begin:
    lea y_heap(%rip), %rcx
    mov 24(%rcx), %rcx
    test %rcx, %rcx
    jz ygbb_done
    mov y_gc_stw(%rip), %rax
    test %rax, %rax
    jnz ygbb_park
    mov %fs:24, %rcx
    lea 8(%rsp), %rax
    mov %rax, 88(%rcx)
    mov $3, %rax
    mov %rax, 96(%rcx)
ygbb_done:
    ret
ygbb_park:
    jmp y_gc_safepoint

# The end half clears the state and parks if a cycle started meanwhile, so a
# waking thread runs no user code while the world is supposedly stopped (the
# safepoint spills every callee-saved register, so a park from here is safe).
y_gc_block_end:
    lea y_heap(%rip), %rcx
    mov 24(%rcx), %rcx
    test %rcx, %rcx
    jz ygbe_done
    mov %fs:24, %rcx
    xor %eax, %eax
    mov %rax, 96(%rcx)
    mov y_gc_stw(%rip), %rax
    test %rax, %rax
    jz ygbe_done
    jmp y_gc_safepoint
ygbe_done:
    ret

# y_gc_syscall: a `syscall` that may block, emitted by gen_syscall in place of
# the instruction itself (number in %rax, arguments in the syscall registers,
# the result in %rax, every other register but %rcx/%r11 preserved). A thread
# sitting in a blocking syscall (a read on a socket, a poll) never reaches a
# safepoint, so a cycle would wait for it, give up and skip -- and a program with
# such a thread would never collect. The thread therefore publishes state 4
# ("in a syscall") with an %rsp below every register it holds, and the stop-the-
# world walk takes that as stopped. On the way out it clears the state with a
# full fence (xchg) and parks if a cycle began meanwhile, as y_gc_block_end does,
# so no user code runs while the world is stopped. A single-threaded program
# takes the first three instructions and the syscall.
y_gc_syscall:
    lea y_heap(%rip), %r11
    mov 24(%r11), %r11
    test %r11, %r11
    jnz ygsc_threaded
    syscall
    ret
ygsc_threaded:
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    push %rdi
    push %rsi
    push %rdx
    push %r10
    push %r8
    push %r9
    push %rax
ygsc_check:
    mov y_gc_stw(%rip), %rax
    test %rax, %rax
    jz ygsc_go
    mov y_gc_safe_fn(%rip), %rax
    call *%rax
    jmp ygsc_check
ygsc_go:
    mov %fs:24, %rcx
    mov %rsp, 88(%rcx)
    mov $4, %rax
    mov %rax, 96(%rcx)
    mov 0(%rsp), %rax
    mov 8(%rsp), %r9
    mov 16(%rsp), %r8
    mov 24(%rsp), %r10
    mov 32(%rsp), %rdx
    mov 40(%rsp), %rsi
    mov 48(%rsp), %rdi
    syscall
    mov %rax, 0(%rsp)
    mov %fs:24, %rcx
    xor %eax, %eax
    xchg %rax, 96(%rcx)
    mov y_gc_stw(%rip), %rax
    test %rax, %rax
    jz ygsc_out
    mov y_gc_safe_fn(%rip), %rax
    call *%rax
ygsc_out:
    pop %rax
    pop %r9
    pop %r8
    pop %r10
    pop %rdx
    pop %rsi
    pop %rdi
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_gc_stw_begin: ask every other registered thread to park at the safepoint,
# and wait until they all have. Returns 1 when the world is stopped (the
# caller owns it and must call y_gc_stw_end) and 0 when it could not be
# stopped in time -- the cycle is then SKIPPED. A running thread may hold the
# only pointer to a live object in a register that is not on its stack, so
# collecting is only safe with every thread parked; a thread blocked on a
# mutex never reaches the safepoint, and waiting forever would be worse than a
# skipped cycle. There is no counter to keep atomic: the wait walks the tcb
# list and asks whether every entry but this thread is parked. Registration
# goes through the safepoint and deregistration takes this flag, so the list
# cannot change while a cycle owns it.
y_gc_stw_begin:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    mov $1, %rax
    xchg %rax, y_gc_stw(%rip)
    test %rax, %rax
    jnz ygsb_other
    mov $16777216, %r13
ygsb_wait:
    xor %r12d, %r12d
    mov y_gc_threads(%rip), %rbx
ygsb_walk:
    test %rbx, %rbx
    jz ygsb_counted
    mov %fs:24, %rax
    cmp %rax, %rbx
    je ygsb_walk_next
    mov 96(%rbx), %rax
    cmp $1, %rax
    je ygsb_walk_next
    cmp $4, %rax
    je ygsb_walk_next
    add $1, %r12
ygsb_walk_next:
    mov 80(%rbx), %rbx
    jmp ygsb_walk
ygsb_counted:
    test %r12, %r12
    jz ygsb_ok
# every 64th spin, sched_yield: on one CPU the thread we wait for must get to run
    test $63, %r13d
    jnz ygsb_spin
    mov $24, %eax
    syscall
ygsb_spin:
    sub $1, %r13
    jz ygsb_lose
    jmp ygsb_wait
ygsb_ok:
    mov $1, %rax
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
ygsb_lose:
    mov $0, %rax
    mov %rax, y_gc_stw(%rip)
ygsb_other:
    xor %eax, %eax
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_gc_stw_end: let the parked threads go.
y_gc_stw_end:
    xor %eax, %eax
    mov %rax, y_gc_stw(%rip)
    ret

# y_gc_mark_threads: after a cycle, remember where each thread had got to, so
# its own next trigger measures from here. Every thread is parked (the cycle
# owns the world), so word 2 of each tcb -- its `used` -- is stable.
y_gc_mark_threads:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    mov y_gc_threads(%rip), %rbx
ygmt_loop:
    test %rbx, %rbx
    jz ygmt_done
    mov 16(%rbx), %rax
    mov %rax, 104(%rbx)
    mov 80(%rbx), %rbx
    jmp ygmt_loop
ygmt_done:
    pop %rbx
    pop %rbp
    ret

# y_gc_thread_roots: the OTHER threads' stacks. Every parked thread published
# its %rsp (word 11) and its registers are above it, so [rsp, stack top) is its
# root set. The main thread's block has no mapping of its own (word 4 is 0);
# its top is the y_gc_stack_top _start recorded.
y_gc_thread_roots:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    mov y_gc_threads(%rip), %rbx
ygtr_loop:
    test %rbx, %rbx
    jz ygtr_done
    mov %fs:24, %rax
    cmp %rax, %rbx
    je ygtr_next
    mov 96(%rbx), %rax
    cmp $1, %rax
    je ygtr_scan_go
    cmp $3, %rax
    je ygtr_scan_go
    cmp $4, %rax
    jne ygtr_next
ygtr_scan_go:
    mov 88(%rbx), %rdi
    test %rdi, %rdi
    jz ygtr_next
    mov 32(%rbx), %rsi
    test %rsi, %rsi
    jz ygtr_main
    add $8392704, %rsi
    jmp ygtr_scan
ygtr_main:
    mov y_gc_stack_top(%rip), %rsi
ygtr_scan:
    cmp %rsi, %rdi
    jae ygtr_next
    call y_gc_scan_words
ygtr_next:
    mov 80(%rbx), %rbx
    jmp ygtr_loop
ygtr_done:
    pop %rbx
    pop %rbp
    ret

# y_gc_collect: the whole cycle. Callers are the allocator's slow path, so
# every live value is on the stack or in a saved register.
y_gc_collect:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8, %rsp
    mov y_gc_run(%rip), %rax
    test %rax, %rax
    jnz ygc_out
    mov y_gc_off(%rip), %rax
    test %rax, %rax
    jnz ygc_out
    lea y_heap(%rip), %rax
    mov 24(%rax), %rax
    test %rax, %rax
    jz ygc_run
    call y_gc_stw_begin
    test %rax, %rax
    jz ygc_out
ygc_run:
    lea y_heap(%rip), %rcx
    mov 24(%rcx), %rax
    test %rax, %rax
    jnz ygc_noclose
    xor %esi, %esi
    mov %rsi, 32(%rcx)
    call y_gc_close
    mov 8(%rcx), %rsi
    mov %rsi, 0(%rcx)
ygc_noclose:
    mov $1, %rax
    mov %rax, y_gc_run(%rip)
    mov y_gc_ms_seg(%rip), %rax
    mov %rax, y_gc_ms_cur(%rip)
    call y_gc_pass1
    call y_gc_roots
    lea y_heap(%rip), %rax
    mov 24(%rax), %rax
    test %rax, %rax
    jz ygc_drain
    call y_gc_thread_roots
ygc_drain:
    call y_gc_drain
# The free lists are rebuilt from the walk below, so drop last cycle's:
# a run that was on a list and is now coalesced into a bigger one would
# otherwise stay reachable through its old slot, and a later pop would hand
# out memory inside the new run. A null table is allocated (zeroed) by the
# first flush.
    mov y_gc_free(%rip), %rcx
    test %rcx, %rcx
    jz ygc_clear_done
    mov y_gc_tabn(%rip), %rdx
    inc %rdx
    xor %eax, %eax
ygc_clear:
    mov %rax, (%rcx)
    add $8, %rcx
    dec %rdx
    jnz ygc_clear
    mov %rax, y_gc_tabn(%rip)
ygc_clear_done:
    xor %r12d, %r12d
    xor %r14d, %r14d
    xor %r15d, %r15d
    mov y_gc_all(%rip), %rbx
ygc_sweep_chunk:
    test %rbx, %rbx
    jz ygc_sweep_done
    mov 0(%rbx), %r13
    test %r13, %r13
    jz ygc_sweep_next
    mov 8(%rbx), %r10
    mov %r10, (%rsp)
    mov y_gc_threads(%rip), %rdx
ygc_clamp_loop:
    test %rdx, %rdx
    jz ygc_clamp_done
    mov 0(%rdx), %rax
# An exhausted bump block can end at another chunk's base. Clamping
# that chunk would leave stale marks and skip its children next cycle.
    cmp 8(%rdx), %rax
    jae ygc_clamp_next
    cmp %r13, %rax
    jb ygc_clamp_next
    mov (%rsp), %rcx
    cmp %rcx, %rax
    jae ygc_clamp_next
    mov %rax, (%rsp)
ygc_clamp_next:
    mov 80(%rdx), %rdx
    jmp ygc_clamp_loop
ygc_clamp_done:
ygc_sweep_block:
    mov (%rsp), %r10
    cmp %r10, %r13
    jae ygc_sweep_runend
    mov (%r13), %rax
    test %rax, %rax
    jz ygc_sweep_runend
    mov %rax, %rsi
    and $-8, %rsi
    jz y_bad_trap
    lea (%r13,%rsi,1), %rcx
    cmp %r10, %rcx
    ja y_bad_trap
# live is allocated (bit 0) and marked (bit 1): both, in one test
    mov %rax, %rcx
    and $3, %rcx
    cmp $3, %rcx
    jne ygc_sweep_dead
# a live block closes the open free run, if there is one; the call returned
# at once when there was not, and that was most of the calls
    test %r14, %r14
    jz ygc_sweep_live
    call y_gc_flush_run
    mov (%r13), %rax
    mov %rax, %rsi
    and $-8, %rsi
ygc_sweep_live:
    and $-3, %rax
    mov %rax, (%r13)
    add %rsi, %r12
    add %rsi, %r13
    jmp ygc_sweep_block
ygc_sweep_dead:
    cmp $0, 32(%rbx)
    jne ygc_sweep_big
    test %r14, %r14
    jz ygc_sweep_open
    add %rsi, %r15
    add %rsi, %r13
    jmp ygc_sweep_block
ygc_sweep_open:
    mov %r13, %r14
    mov %rsi, %r15
    add %rsi, %r13
    jmp ygc_sweep_block
ygc_sweep_big:
    call y_gc_flush_run
    mov 0(%rbx), %rdi
    mov 8(%rbx), %rsi
    sub %rdi, %rsi
    call y_gc_unmap
    xor %ecx, %ecx
    mov %rcx, 0(%rbx)
    jmp ygc_sweep_next
ygc_sweep_runend:
    call y_gc_flush_run
ygc_sweep_next:
    mov 24(%rbx), %rbx
    jmp ygc_sweep_chunk
ygc_sweep_done:
    call y_gc_flush_run
    mov %r12, y_gc_live(%rip)
    lea y_heap(%rip), %rax
    mov 16(%rax), %rax
    mov %rax, y_gc_last(%rip)
    xor %eax, %eax
    mov %rax, y_gc_run(%rip)
    lea y_heap(%rip), %rax
    mov 24(%rax), %rax
    test %rax, %rax
    jz ygc_out
    call y_gc_mark_threads
    call y_gc_stw_end
ygc_out:
    add $8, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# y_gc_flush_run: close the open run of adjacent free blocks (r14 start,
# r15 size) as one free block and push it on its exact size class, keeping
# the highest-class watermark in y_gc_tabn.
y_gc_flush_run:
    test %r14, %r14
    jz ygfr_done
    mov y_gc_free(%rip), %rdx
    test %rdx, %rdx
    jnz ygfr_tab
    push %r9
    push %rcx
    push %rsi
    push %r8
    mov $4194312, %rdi
    call y_gc_meta_alloc
    pop %r8
    pop %rsi
    pop %rcx
    pop %r9
    mov %rax, y_gc_free(%rip)
    mov %rax, %rdx
ygfr_tab:
    mov %r15, (%r14)
# A run of one word (a bump block's last 8 bytes, closed by y_gc_close) has no
# room for the list link: its header stays, off every list, and the next cycle's
# walk coalesces it.
    cmp $16, %r15
    jb ygfr_clear
    mov %r15, %rcx
    shr $3, %rcx
    mov (%rdx,%rcx,8), %r8
    mov %r8, 8(%r14)
    mov %r14, (%rdx,%rcx,8)
    mov y_gc_tabn(%rip), %r9
    cmp %r9, %rcx
    jbe ygfr_clear
    mov %rcx, y_gc_tabn(%rip)
ygfr_clear:
    xor %r14d, %r14d
    xor %r15d, %r15d
ygfr_done:
    ret

# y_gc_maybe: collect when the bytes handed out since the last cycle reach
# 2.5 * the live set (12 MB floor): a cycle walks every block of the heap, live
# or dead, so the longer the gap the fewer walks per byte allocated. Called
# from the allocator's slow path.
y_gc_maybe:
# With threads on the global block is empty (y_threads_on moved its state into
# the main thread's tcb), so the bytes handed out are the CO thread's: word 2
# of its tcb is `used`, word 13 the mark the last cycle left there.
    lea y_heap(%rip), %rax
    mov 24(%rax), %rcx
    test %rcx, %rcx
    jz ygmb_main
    mov %fs:24, %rax
    mov 16(%rax), %rdx
    mov 104(%rax), %rcx
    jmp ygmb_have
ygmb_main:
    mov 16(%rax), %rdx
    mov y_gc_last(%rip), %rcx
ygmb_have:
    sub %rcx, %rdx
# The gap is 2.5 * live, with a 12 MB floor. A cycle walks every block, live or
# dead, so its cost is the heap's size while the gap is what the walk buys. The
# old rule was 1.5 * max(live, 8 MB); at 2.5 * live a self-compile runs 1.33 s
# -> 1.06 s (-20%) for 632 -> 684 MB peak RSS, serve.y -12% and t199_std_tui.y
# -17%. The 12 MB floor is the old effective floor, so a heap whose live set is
# under ~5 MB collects exactly as often as it did (the 64 MiB thread fixture).
    mov y_gc_live(%rip), %rcx
    mov %rcx, %r8
    add %rcx, %rcx
    shr $1, %r8
    add %r8, %rcx
    cmp $12582912, %rcx
    jae ygmb_cmp
    mov $12582912, %rcx
ygmb_cmp:
    cmp %rcx, %rdx
    jb ygmb_out
    call y_gc_collect
ygmb_out:
    ret

# y_gc_alloc_free(p) -> the base of a recycled block of exactly p bytes, or
# 0. Free lists are segregated by block size (8-byte steps up to 256 KB,
# every size a non-dedicated block can have); the link is the block's first
# payload word, and the payload is zeroed, so a recycled block looks like
# the fresh mmap memory it replaces.
y_gc_alloc_free:
    mov y_gc_free(%rip), %rdx
    test %rdx, %rdx
    jnz ygaf_tab
    push %rdi
    mov $4194312, %rdi
    call y_gc_meta_alloc
    pop %rdi
    mov %rax, y_gc_free(%rip)
    mov %rax, %rdx
ygaf_tab:
    mov %rdi, %rcx
    shr $3, %rcx
    cmp $524289, %rcx
    jae ygaf_no
    mov (%rdx,%rcx,8), %rax
    test %rax, %rax
    jz ygaf_hi
    mov 8(%rax), %r8
    mov %r8, (%rdx,%rcx,8)
    lea 1(%rdi), %r8
    mov %r8, (%rax)
    jmp ygaf_zero
ygaf_hi:
    mov y_gc_tabn(%rip), %r9
    cmp %rcx, %r9
    jbe ygaf_no
    mov (%rdx,%r9,8), %rax
    test %rax, %rax
    jz ygaf_lower
    mov 8(%rax), %r8
    mov %r8, (%rdx,%r9,8)
    mov (%rax), %r8
    and $-8, %r8
    mov %r8, %r10
    sub %rdi, %r10
    cmp $32, %r10
    jl ygaf_whole
    lea (%rax,%rdi,1), %r11
    lea y_heap(%rip), %rcx
    mov 24(%rcx), %r8
    test %r8, %r8
    jnz ygaf_list
# Single-threaded: the remainder becomes the bump block, so the allocations
# that follow are plain y_alloc bumps instead of one list pop and one split
# each. The old block's unused tail is closed first (a free header over it:
# a bump block inside a recycled run is followed by live blocks, and the heap
# walk must step over what is left of it); y_heap+32 records that the block is
# a recycled run (y_threads_on). The remainder is zeroed as a recycled block is.
    mov %r11, %r8
    call y_gc_close
    mov %r8, (%rcx)
    add %r10, %r8
    mov %r8, 8(%rcx)
    mov $1, %r11
    mov %r11, 32(%rcx)
    mov (%rcx), %r11
    xor %r9d, %r9d
ygaf_rz:
    cmp %r8, %r11
    jae ygaf_rzd
    mov %r9, (%r11)
    add $8, %r11
    jmp ygaf_rz
ygaf_rzd:
    lea 1(%rdi), %r8
    mov %r8, (%rax)
    jmp ygaf_zero
ygaf_list:
    mov %r10, (%r11)
    mov %r10, %rcx
    shr $3, %rcx
    mov (%rdx,%rcx,8), %r8
    mov %r8, 8(%r11)
    mov %r11, (%rdx,%rcx,8)
    lea 1(%rdi), %r8
    mov %r8, (%rax)
    jmp ygaf_zero
ygaf_whole:
    or $1, %r8
    mov %r8, (%rax)
    mov %r8, %rdi
    and $-8, %rdi
    jmp ygaf_zero
ygaf_lower:
    dec %r9
    mov %r9, y_gc_tabn(%rip)
    jmp ygaf_hi
ygaf_zero:
    lea 8(%rax), %r8
    lea (%rax,%rdi,1), %r9
    xor %ecx, %ecx
ygaf_z:
    cmp %r9, %r8
    jae ygaf_zdone
    mov %rcx, (%r8)
    add $8, %r8
    jmp ygaf_z
ygaf_zdone:
    ret
ygaf_no:
    xor %eax, %eax
    ret

# y_bad_trap: an internal collector invariant failed (a block header whose
# size runs past its chunk, or a zero size). Traps loudly rather than
# walking off the end of a chunk.
y_bad_trap:
    mov $1, %rax
    mov $2, %rdi
    lea ystr_bad(%rip), %rsi
    mov $ystr_bad_end-ystr_bad, %rdx
    syscall
    mov $231, %rax
    mov $1, %rdi
    syscall
ystr_bad: .ascii "collector: bad block header\n"
ystr_bad_end:
# y_os_exit(status) -- exit_group(status), and it does NOT return. Called from
# the emitter's `exit(N)` rather than inlined, because rt.y's own error paths
# call exit(1): rt.y is compiled into the std pack, and the pack is written by
# ONE compiler with ONE res_target, so any target test the emitter makes while
# compiling rt.y is baked into every program built from that pack. Naming a
# label instead puts the choice where it belongs -- the arch module -- and makes
# rt.y's compiled body identical for both targets. Status in %rdi, the calling
# convention every function here uses.
y_os_exit:
    push %rbp
    mov %rsp, %rbp
    mov 16(%rbp), %rdi
    mov $231, %rax
    syscall
    mov %rbp, %rsp
    pop %rbp
    ret
# y_os_write(fd, buf, len) -> bytes written, or a negative errno. The named-syscall-layer
# entry point rt.y's y_put_hstr reaches (os_write in the checker): write(2)
# here, NtWriteFile on Windows (src/y/arch/wsys.s). One label, one calling
# convention, so shared std code does not have to know which target it is
# compiled for -- which is the whole point, since the four embedded std units
# are shared by both and serialized into one pack.
#
# It reads its three arguments off the stack -- 24(%rsp) for the descriptor,
# 16 for the bytes, 8 for the count -- rather than out of %rdi/%rsi/%rdx.
# Arguments are pushed left to right by gen_push_args, so the LAST one pushed
# is the first parameter and sits lowest, just above the return address the
# `call` pushed; that is the same rbp+16+8*(n-1-k) layout every Y function
# uses, and the reason a `call` cannot leave them in registers.
y_os_write:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $1, %eax
    syscall
    ret
# The named syscall layer: the blocks std code reaches the kernel through, by
# name, so that rt.y/prelude.y/process.y compile to the same bytes on every
# target and the std pack stays target-independent (types.y os_call_names has
# the argument for why that is not a simplification).
#
# Every one of these is frameless and reads its arguments off the stack, the
# way y_os_write above does: pushed left to right, so the LAST parameter sits
# lowest, just above the return address the `call` pushed. `ret` and nothing
# else -- the block's result is in %rax, and a negative return is the kernel's
# own errno-negative convention, which is what the caller's `>= 0` checks want.
#
# Each name here needs a Windows body in wsys.s, and types.y's os_call_names is
# the list of the names both halves must define: adding a name to one and not
# the other is a link error on the target that is missing it, and native.y
# check_os_call_names turns that into a compile error here instead.
#
# These three read and fill a struct timespec { i64 sec; i64 nsec; }, which is
# the Linux layout and is also what rt.y allocates. The Windows halves CONVERT
# -- a FILETIME is two 32-bit fields and a QPC tick is not a nanosecond -- so
# nothing above the arch module has to know either.
#
# y_os_read(fd, buf, len) -> bytes read, or a negative errno. read(2).
# y_os_lseek(fd, off, whence) -> the new offset, or a negative errno. lseek(2).
# prelude.y's readline uses it to push back what it read too much of: whence 1
# (SEEK_CUR) with a negative offset. The Windows half is not a transliteration
# of this one -- Windows has no lseek at all -- and says so.
y_os_lseek:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $8, %eax
    syscall
    ret
# y_os_clock_gettime(clock, ts) -> 0, or a negative errno. clock is 0 for
# CLOCK_REALTIME (microseconds since the epoch) and 1 for CLOCK_MONOTONIC.
# clock_gettime(2) is ONE syscall number for every clock, hence one entry in
# arch_x64.y's table rather than two.
y_os_clock_gettime:
    mov 16(%rsp), %rdi
    mov 8(%rsp), %rsi
    mov $228, %eax
    syscall
    ret
# y_os_nanosleep(ts) -> 0, or a negative errno (a negative EINTR means the sleep
# was cut short, which rt.y's sleep ignores). nanosleep(2). The second argument
# stays 0: `rem` is the remaining time and nothing here wants it.
y_os_nanosleep:
    mov 8(%rsp), %rdi
    xor %esi, %esi
    mov $35, %eax
    syscall
    ret
# y_os_read(fd, buf, len) -> the bytes read, or a negative errno: read(2), through
# y_gc_syscall, so a thread blocked in it (a pipe nothing writes to yet) does not
# hold up a collector cycle.
y_os_read:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    xor %eax, %eax
    call y_gc_syscall
    ret
# y_os_random(buf, len) -> the bytes written, or a negative errno. Two
# arguments and frameless, so arg2 (the length) is at 8(%rsp) and arg1 (the
# buffer) at 16. getrandom(2) with flags 0, which blocks only until the
# kernel's pool is initialised. This is the ONE place std/crypto.y reaches for
# randomness; the Windows half is in wsys.s and answers ENOSYS, which is why
# random_bytes below fails closed rather than trusting whatever came back.
y_os_random:
    mov 16(%rsp), %rdi
    mov 8(%rsp), %rsi
    xor %edx, %edx
    mov $318, %eax
    syscall
    ret
# y_os_wait4(pid, status) -> the pid that changed state, or a negative errno.
# wait4(2) with options 0, so the wait is not WNOHANG and not __WCLONE. The
# status word is written as a plain 32-bit int, which is what rt.y's
# `status[0] & 65535` reads.
y_os_wait4:
    mov 16(%rsp), %rdi
    mov 8(%rsp), %rsi
    xor %edx, %edx
    xor %r10d, %r10d
    mov $61, %eax
    call y_gc_syscall
    ret
# y_os_fork() -> 0 in the child, the child's pid in the parent, or a negative
# errno. fork(2). Only one argument register is live here, so the ABI delta
# this block would otherwise carry is nothing at all.
y_os_fork:
    mov $57, %eax
    syscall
    ret
# y_os_execve(path, argv, envp) -> does not return on success; a negative errno
# on failure. execve(2). `path` and `argv` are NUL-terminated C strings and
# `envp` is an array of them.
y_os_execve:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $59, %eax
    syscall
    ret
# y_os_pipe(child_input, buf) writes a pair of 32-bit descriptors. Make
# both ends close-on-exec atomically, including across simultaneous spawns.
# For child stdin use a stream pair: send(MSG_NOSIGNAL) reports EPIPE to
# the caller without changing signal handling for the entire program.
y_os_pipe:
    mov 8(%rsp), %rdi
    mov 16(%rsp), %rax
    test %rax, %rax
    jnz yop_stream
    mov $524288, %esi
    mov $293, %eax
    syscall
    ret
yop_stream:
    mov %rdi, %r10
    mov $1, %edi
    mov $524289, %esi
    xor %edx, %edx
    mov $53, %eax
    syscall
    ret
# y_os_dup2(old, new) -> new, or a negative errno.
y_os_dup2:
    mov 16(%rsp), %rdi
    mov 8(%rsp), %rsi
    mov $33, %eax
    syscall
    ret
# y_heap_used() -> the arena bytes handed out, NOT counting the heap copy of
# argv the prologue makes (y_heap_base). A spawned thread
# reads its own heap, which holds no argv copies, so the subtraction is on the
# main-heap path only.
y_heap_used:
    lea y_heap(%rip), %rcx
    mov 24(%rcx), %rdx
    test %rdx, %rdx
    je y_heap_used_main
    mov %fs:24, %rcx
    mov 16(%rcx), %rax
    ret
y_heap_used_main:
    mov 16(%rcx), %rax
    mov y_heap_base(%rip), %rdx
    sub %rdx, %rax
    ret
# y_mem_gc_all() / y_mem_gc_live() / y_mem_gc_last(): the collector's state for rt/memstat.y -- the head
# of the chunk list ({base, end, bitmap, next, dedicated} descriptors), the bytes the last cycle found
# live, and the bytes handed out (the main heap's `used`) when it ended.
y_mem_gc_all:
    mov y_gc_all(%rip), %rax
    ret
y_mem_gc_live:
    mov y_gc_live(%rip), %rax
    ret
y_mem_gc_last:
    mov y_gc_last(%rip), %rax
    ret
y_alloc_fail:
    mov $1, %rax
    mov $2, %rdi
    lea ystr_oom(%rip), %rsi
    mov $ystr_oom_end-ystr_oom, %rdx
    syscall
    mov $231, %rax
    mov $1, %rdi
    syscall
y_opt_unwrap:
    mov $1, %rax
    mov $2, %rdi
    lea ystr_opt(%rip), %rsi
    mov $ystr_opt_end-ystr_opt, %rdx
    syscall
    mov $231, %rax
    mov $1, %rdi
    syscall
# y_arr_slice(arr, lo, hi, esz) -> new array. esz is the element
# width in bytes (1, 2, 4 or 8).
y_arr_slice:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov 40(%rbp), %rbx
    mov 32(%rbp), %r12
    mov 24(%rbp), %r13
    mov 16(%rbp), %r9
    mov (%rbx), %r15
    test %r12, %r12
    jns yas_lo1
    xor %r12d, %r12d
yas_lo1:
    cmp %r15, %r12
    jle yas_lo2
    mov %r15, %r12
yas_lo2:
    test %r13, %r13
    jns yas_hi1
    xor %r13d, %r13d
yas_hi1:
    cmp %r15, %r13
    jle yas_hi2
    mov %r15, %r13
yas_hi2:
    mov %r13, %r14
    sub %r12, %r14
    test %r14, %r14
    jns yas_n
    xor %r14d, %r14d
yas_n:
    mov %r14, %rdi
    imul %r9, %rdi
    cmp $8, %rdi
    jge yas_sz
    mov $8, %rdi
yas_sz:
    push %r9
    cmp $1, %r9
    jne yas_plain
    call y_alloc_pf
    jmp yas_ok
yas_plain:
    call y_alloc
yas_ok:
    pop %r9
    mov %rax, %r15
    push %r15
    mov $32, %rdi
    call y_alloc
    pop %r15
    mov %r14, (%rax)
    mov %r14, 8(%rax)
    mov %r15, 16(%rax)
    mov %rax, %r13
    mov 16(%rbx), %rsi
    mov %r12, %rax
    imul %r9, %rax
    add %rax, %rsi
    mov %r15, %rdi
    mov %r14, %rcx
    imul %r9, %rcx
    call y_mem_copy
    mov %r13, %rax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_arr_eq(a, b, esz) -> bool. Structural: same length, same
# elements. esz selects the element width.
y_arr_eq:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    mov 32(%rbp), %rbx
    mov 24(%rbp), %r12
    mov 16(%rbp), %r9
    mov (%rbx), %rcx
    mov (%r12), %rdx
    cmp %rdx, %rcx
    jnz yae_ne
    mov 16(%rbx), %rbx
    mov 16(%r12), %r12
    imul %r9, %rcx
    xor %edx, %edx
    mov %rcx, %r9
    and $-8, %r9
yae_loop:
    cmp %r9, %rdx
    jge yae_tail
    mov (%rbx,%rdx,1), %rax
    mov (%r12,%rdx,1), %rsi
    cmp %rsi, %rax
    jne yae_ne
    add $8, %rdx
    jmp yae_loop
yae_tail:
    cmp %rcx, %rdx
    jge yae_eq
    movzbq (%rbx,%rdx,1), %rax
    movzbq (%r12,%rdx,1), %rsi
    cmp %rsi, %rax
    jne yae_ne
    inc %rdx
    jmp yae_tail
yae_eq:
    mov $1, %rax
    jmp yae_done
yae_ne:
    xor %eax, %eax
yae_done:
    pop %r12
    pop %rbx
    pop %rbp
    ret
y_arr_eq_str:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    mov 24(%rbp), %rbx
    mov 16(%rbp), %r12
    mov (%rbx), %r13
    mov (%r12), %rdx
    cmp %rdx, %r13
    jnz yaes_ne
    mov 16(%rbx), %rbx
    mov 16(%r12), %r12
    xor %r14d, %r14d
yaes_loop:
    cmp %r13, %r14
    jge yaes_eq
    mov (%rbx,%r14,8), %rax
    push %rax
    mov (%r12,%r14,8), %rax
    push %rax
    call y_str_eq
    add $16, %rsp
    test %rax, %rax
    jz yaes_ne
    inc %r14
    jmp yaes_loop
yaes_eq:
    mov $1, %rax
    jmp yaes_done
yaes_ne:
    xor %eax, %eax
yaes_done:
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# long -> decimal string: digits from one idiv each into a stack
# buffer, filled from the end; the remainder takes the dividend's
# sign, so negating it per digit is exact for LONG_MIN too. One
# allocation of exactly the used length.
y_long_tostr:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    sub $32, %rsp
    mov 16(%rbp), %rax
    lea -16(%rbp), %rsi
    mov $10, %rcx
ylts_loop:
    cqo
    idiv %rcx
    test %rdx, %rdx
    jns ylts_pos
    neg %rdx
ylts_pos:
    add $48, %rdx
    dec %rsi
    movb %dl, (%rsi)
    test %rax, %rax
    jnz ylts_loop
    mov 16(%rbp), %rax
    test %rax, %rax
    jns ylts_mk
    dec %rsi
    movb $45, (%rsi)
ylts_mk:
    lea -16(%rbp), %rbx
    sub %rsi, %rbx
    mov %rsi, %r12
    mov %rbx, %rdi
    add $16, %rdi
    call y_alloc_pf
    mov %rbx, (%rax)
    xor %ecx, %ecx
ylts_cp:
    cmp %rbx, %rcx
    jge ylts_done
    movzbq (%r12,%rcx,1), %rdx
    movb %dl, 8(%rax,%rcx,1)
    inc %rcx
    jmp ylts_cp
ylts_done:
    movb $0, 8(%rax,%rbx,1)
    add $32, %rsp
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_os_print_int(v): print a long as decimal and a newline, writing the digits
# from a STACK buffer -- no allocation. println(<integer>) reaches this instead
# of y_print_long (which builds a heap string), so a program that only prints
# numbers never allocates and the allocator and collector shake out of it
# (test/treeshake/minimal.y is the gate). Same digit loop as y_long_tostr
# above, then ONE write of digits+newline. It goes through the named syscall
# layer (y_os_write) so it is the same bytes on both targets.
y_os_print_int:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    sub $56, %rsp
    mov 16(%rbp), %rax
    lea -24(%rbp), %rsi
    mov $10, %rcx
ypi_loop:
    cqo
    idiv %rcx
    test %rdx, %rdx
    jns ypi_pos
    neg %rdx
ypi_pos:
    add $48, %rdx
    dec %rsi
    movb %dl, (%rsi)
    test %rax, %rax
    jnz ypi_loop
    mov 16(%rbp), %rax
    test %rax, %rax
    jns ypi_nl
    dec %rsi
    movb $45, (%rsi)
ypi_nl:
    lea -24(%rbp), %rbx
    sub %rsi, %rbx
    mov %rsi, %r12
    mov $1, %rax
    push %rax
    push %rsi
    push %rbx
    call y_os_write
    add $24, %rsp
    lea (%r12,%rbx,1), %rsi
    movb $10, (%rsi)
    mov $1, %rax
    push %rax
    push %rsi
    mov $1, %rax
    push %rax
    call y_os_write
    add $24, %rsp
    xor %eax, %eax
    add $56, %rsp
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_print_lit(ptr, len): write len bytes at ptr, then a newline -- what
# println("literal") reaches, so a program that only prints literals links this
# instead of the string helpers (y_put_hstr/y_print_hstr). Args on the stack,
# left to right: the last pushed is lowest, so 16(%rbp) is the length and
# 24(%rbp) the pointer.
y_print_lit:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    sub $8, %rsp
    mov 24(%rbp), %rbx
    mov 16(%rbp), %rsi
    mov $1, %rax
    push %rax
    push %rbx
    push %rsi
    call y_os_write
    add $24, %rsp
    movb $10, -16(%rbp)
    lea -16(%rbp), %rsi
    mov $1, %rax
    push %rax
    push %rsi
    mov $1, %rax
    push %rax
    call y_os_write
    add $24, %rsp
    xor %eax, %eax
    add $8, %rsp
    pop %rbx
    pop %rbp
    ret

# println(f) / tostring(f): the float's IEEE-754 bits, as y_fmt_f takes
# them, formatted at the 6 places this has always printed. It USED to
# be the double arithmetic below -- int part by cvttsd2si, fraction
# times 1e6, +0.5, truncate -- which is round-half-up and loses the
# digits below the 53 the product carries, so println(x) and
# f"{x:.6f}" disagreed on a tie and neither always matched C:
# 3123845.1640625 printed 3123845.164063 here and 3123845.164062
# there, and 0.0000025 (whose exact value is a hair above the
# midpoint) printed 0.000002 against C's 0.000003. std/str.y's
# y_fmt_f writes the exact binary value out in decimal and rounds
# half to even, so one call gives print and the f-string the same
# text, C's answer, and -0.0 its sign (the sign is the top bit of the
# bits, which `x < 0` never sees). It also formats a magnitude at or
# past 2^63 exactly, where this used to give up with
# "<float magnitude >2^63>".
#
# Args: (bits: long, code: long, width: long, prec: long), pushed
# right to left; code 102 is 'f' with no fill, alignment, alternate
# form, grouping or sign override, width -1 none, 6 places.
y_float_tostr:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
# the float arrives as the first stack argument, not in %xmm0 (the
# old body read it from 16(%rbp) for the same reason)
    mov 16(%rbp), %rax
    push %rax
    mov $102, %rax
    push %rax
    mov $-1, %rax
    push %rax
    mov $6, %rax
    push %rax
    call y_fmt_f
    add $32, %rsp
yft_ret:
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_fmod(x, y) -> x % y: the IEEE remainder truncated toward zero, the
# one C's fmod returns -- the result keeps the sign of the dividend and
# is under |y| in magnitude. x87 had fprem for it in one instruction
# and SSE2 has nothing, so this is long division on the significands.
#
# Registers, not the stack: only gen_float_bin's `%` calls this, and it
# has both operands in SSE registers already. %xmm0 = x and %xmm1 = y
# on entry, the remainder in %xmm0 on return.
#
# Each side comes apart into a significand and an exponent: a normal
# double is (mantissa | 2^52) * 2^(field - 1075), and a subnormal has
# no implicit leading bit, so its significand is the raw mantissa at
# the fixed exponent -1074. Measured in the unit 2^-1074 that they
# share, x is mx * 2^(ex - ey + 1074) and y is my * 2^-1074, so
#
#     x % y == ((mx * 2^e) % my) * 2^ey,   e = ex - ey >= 0,
#
# because |x| >= |y| is all that is left of the early exits. mx and my
# are both under 2^53, so mx % my is one `div`, and the e passes after
# it double a remainder already known to be under my: no overflow, and
# no rounding either, since scaling by a power of two and subtracting
# an integer are both exact. Every bit pattern compared below has its
# sign cleared, so the signed jumps are the unsigned ones; this
# assembler has jb/jl/jg/jge/jle and no jae.
y_fmod:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    movq %xmm0, %rbx
    movq %xmm1, %r12
    mov $9223372036854775807, %rax
    mov %rbx, %r13
    and %rax, %r13
    and %rax, %r12
# x infinite or NaN, y zero, or y NaN: all NaN. A NaN sorts above
# infinity as a bit pattern, which is the whole test, and the order is
# what makes an infinite y answer with x itself: y is known finite by
# the time |x| < |y| runs, and the only y that reaches here as
# infinity is the one every finite x is under.
    mov $9218868437227405312, %rax
    cmp %rax, %r13
    jge yfm_nan
    test %r12, %r12
    jz yfm_nan
    cmp %rax, %r12
    jle yfm_y_le_inf
    jmp yfm_nan
yfm_y_le_inf:
    cmp %r12, %r13
    jl yfm_ret_x
# e = field(x) - field(y), plus one for each side that is subnormal:
# its significand is half as big, so it sits a power of two lower
    mov %r13, %rsi
    shr $52, %rsi
    mov %r12, %rcx
    shr $52, %rcx
    sub %rcx, %rsi
# A subnormal's significand carries no implicit bit, so its exponent is
# one lower than its field says -- +1 for x above, and the same -1 for
# y here, since e is the difference of the two.
    test %rcx, %rcx
    jnz yfm_ynorm
    dec %rsi
yfm_ynorm:
    mov %r13, %rdx
    shr $52, %rdx
    test %rdx, %rdx
    jnz yfm_got_e
    inc %rsi
yfm_got_e:
    mov %rsi, %r14
# ey: a subnormal sits at -1074, everything else at field - 1075
    test %rcx, %rcx
    jnz yfm_ey_norm
    mov $-1074, %r15
    jmp yfm_have_ey
yfm_ey_norm:
    mov %rcx, %r15
    add $-1075, %r15
yfm_have_ey:
# mx and my, with the implicit leading bit where there is one
    mov $4503599627370495, %rax
    mov %r13, %rdx
    and %rax, %rdx
    mov %r12, %rdi
    and %rax, %rdi
    mov $4503599627370496, %rax
    mov %r13, %rsi
    shr $52, %rsi
    test %rsi, %rsi
    jz yfm_mx_done
    add %rax, %rdx
yfm_mx_done:
    mov %r12, %rsi
    shr $52, %rsi
    test %rsi, %rsi
    jz yfm_my_done
    add %rax, %rdi
yfm_my_done:
# mx % my -- both fit in 53 bits, so the 128-bit divide never widens
    mov %rdi, %rcx
    mov %rdx, %rax
    xor %edx, %edx
    div %rcx
    mov %rdx, %r12
    mov %rdi, %r13
    mov $1, %rcx
yfm_loop:
    cmp %r14, %rcx
    jg yfm_put
    add %r12, %r12
    cmp %r13, %r12
    jl yfm_next
    sub %r13, %r12
yfm_next:
    inc %rcx
    jmp yfm_loop
# The remainder is r * 2^ey, and r is under 2^53, so its bit length
# and y's exponent place it exactly.
yfm_put:
    test %r12, %r12
    jz yfm_zero
    mov %r12, %rax
    xor %rcx, %rcx
# shifts needed to empty r, so the loop leaves k = the exponent
yfm_len:
    test %rax, %rax
    jz yfm_len_done
    shr $1, %rax
    inc %rcx
    jmp yfm_len
yfm_len_done:
    dec %rcx
    mov %rcx, %rsi
    mov %rsi, %rdx
    add %r15, %rdx
    add $1023, %rdx
    cmp $1, %rdx
    jl yfm_sub
    mov $52, %rcx
    sub %rsi, %rcx
    mov %r12, %rax
    shl %cl, %rax
# a normal's leading bit is implicit, and bit 52 of the pattern is the
# exponent's -- so it comes off before the field goes in
    mov $4503599627370496, %rsi
    sub %rsi, %rax
    shl $52, %rdx
    or %rdx, %rax
    jmp yfm_sign
yfm_zero:
    xor %eax, %eax
    jmp yfm_sign
# Under the smallest normal, so the value is m * 2^-1074. The bits
# that shift out are zero -- or this remainder would not be a double.
yfm_sub:
    mov %r15, %rdx
    add $1074, %rdx
    mov %rdx, %rcx
    test %rcx, %rcx
    jle yfm_sub_shr
    mov %r12, %rax
    shl %cl, %rax
    jmp yfm_sign
yfm_sub_shr:
    neg %rcx
    mov %r12, %rax
    shr %cl, %rax
    jmp yfm_sign
yfm_sign:
# The remainder carries x's sign and nothing else. A shift by 63 keeps
# bit 0, not bit 63, so the sign comes down and goes back up.
    mov %rbx, %rcx
    shr $63, %rcx
    shl $63, %rcx
    or %rcx, %rax
    movq %rax, %xmm0
    jmp yfm_done
yfm_nan:
    mov $9220233022162178560, %rax
    movq %rax, %xmm0
    jmp yfm_done
yfm_ret_x:
    mov %rbx, %rax
    movq %rax, %xmm0
yfm_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_str_slice(s, lo, hi) -> NEW str = s[lo:hi], half-open and
# clamped like an array slice: lo < 0 counts from 0, hi > len stops
# at len, hi <= lo is "".
y_str_slice:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    mov 32(%rbp), %rbx
    mov 24(%rbp), %rax
    mov 16(%rbp), %r14
    mov (%rbx), %rcx
    cmp $0, %rax
    jge ysb_look
    xor %eax, %eax
ysb_look:
    cmp %rcx, %r14
    jle ysb_hiok
    mov %rcx, %r14
ysb_hiok:
    sub %rax, %r14
    jle ysb_empty
    mov %r14, %rdi
    add $16, %rdi
    mov %rax, %r12
    call y_alloc
    mov %rax, %r13
    mov %r13, %rdi
    add $8, %rdi
    mov %rbx, %rsi
    add $8, %rsi
    add %r12, %rsi
    mov %r14, %rcx
    test %rcx, %rcx
    jz ysb_nocopy
    push %r13
    push %r14
    call ysc_copy
    pop %r14
    pop %r13
ysb_nocopy:
    mov %r14, (%r13)
    movb $0, 8(%r13,%r14,1)
    mov %r13, %rax
    jmp ysb_done
ysb_empty:
    mov $16, %rdi
    call y_alloc
    mov $0, (%rax)
    movb $0, 8(%rax)
ysb_done:
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_str_index(hay, needle, start) -> the first i >= start at which needle
# occurs in hay, or -1 (an empty needle never matches): a scan for the
# needle's first byte, the rest compared where it is found. Assembly, as the
# scan cost ~40 instructions a byte in Y (the assembler searches each of its
# lines). The `start` is what a hand-written scanner wants -- "the next )
# from here" -- and it is a PARAMETER rather than a slice of the tail,
# because a slice allocates a copy and returns an index into the copy. The
# two-argument callers pass 0 (native.y's gen_index_of).
y_str_index:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    mov 32(%rbp), %rsi
    mov 24(%rbp), %rdi
    mov 16(%rbp), %rcx
    cmp $0, %rcx
    jge ysi_start
    xor %ecx, %ecx
ysi_start:
    mov $-1, %rax
    mov (%rdi), %r9
    test %r9, %r9
    jz ysi_done
    mov (%rsi), %r10
    sub %r9, %r10
    js ysi_done
    movzbq 8(%rdi), %r11
ysi_scan:
    cmp %r10, %rcx
    jg ysi_done
    movzbq 8(%rsi,%rcx,1), %rdx
    cmp %r11, %rdx
    je ysi_first
ysi_next:
    add $1, %rcx
    jmp ysi_scan
ysi_first:
    mov %rsi, %rbx
    add %rcx, %rbx
    mov $1, %r8
ysi_rest:
    cmp %r9, %r8
    jge ysi_hit
    movzbq 8(%rbx,%r8,1), %rdx
    movzbq 8(%rdi,%r8,1), %r12
    cmp %r12, %rdx
    jne ysi_next
    add $1, %r8
    jmp ysi_rest
ysi_hit:
    mov %rcx, %rax
ysi_done:
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_str_trim(s) -> s without the spaces, tabs, newlines and carriage
# returns at its ends; s itself when there are none.
y_str_trim:
    push %rbp
    mov %rsp, %rbp
    mov 16(%rbp), %rsi
    mov (%rsi), %r9
    xor %ecx, %ecx
yst_lead:
    cmp %r9, %rcx
    jge yst_cut
    movzbq 8(%rsi,%rcx,1), %rdx
    cmp $32, %rdx
    je yst_lead1
    cmp $9, %rdx
    je yst_lead1
    cmp $10, %rdx
    je yst_lead1
    cmp $13, %rdx
    jne yst_trail
yst_lead1:
    add $1, %rcx
    jmp yst_lead
yst_trail:
    cmp %rcx, %r9
    jle yst_cut
    movzbq 7(%rsi,%r9,1), %rdx
    cmp $32, %rdx
    je yst_trail1
    cmp $9, %rdx
    je yst_trail1
    cmp $10, %rdx
    je yst_trail1
    cmp $13, %rdx
    jne yst_cut
yst_trail1:
    sub $1, %r9
    jmp yst_trail
yst_cut:
    test %rcx, %rcx
    jnz yst_slice
    mov (%rsi), %rdx
    cmp %rdx, %r9
    jne yst_slice
    mov %rsi, %rax
    pop %rbp
    ret
yst_slice:
    push %rsi
    push %rcx
    push %r9
    call y_str_slice
    add $24, %rsp
    pop %rbp
    ret
# y_str_split(s, sep) -> [str]: s cut at every non-overlapping match
# of sep; a trailing empty piece is dropped ("a," -> ["a"]), an empty
# sep gives no pieces. Assembly for the scan, as y_str_index.
y_str_split:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov $8, %rdi
    call y_alloc
    push %rax
    mov $32, %rdi
    call y_alloc
    pop %rdx
    mov %rdx, 16(%rax)
    mov %rax, %r15
    mov 24(%rbp), %rbx
    mov 16(%rbp), %r12
    mov (%r12), %r13
    test %r13, %r13
    jz yss_done
    xor %r14d, %r14d
    xor %ecx, %ecx
yss_scan:
    mov (%rbx), %rax
    sub %r13, %rax
    cmp %rax, %rcx
    jg yss_tail
    movzbq 8(%rbx,%rcx,1), %rax
    movzbq 8(%r12), %rdx
    cmp %rdx, %rax
    jne yss_next
    mov $1, %r8
yss_rest:
    cmp %r13, %r8
    jge yss_hit
    mov %rcx, %r9
    add %r8, %r9
    movzbq 8(%rbx,%r9,1), %rax
    movzbq 8(%r12,%r8,1), %rdx
    cmp %rdx, %rax
    jne yss_next
    add $1, %r8
    jmp yss_rest
yss_hit:
    push %rcx
    push %rbx
    push %r14
    push %rcx
    call y_str_slice
    add $24, %rsp
    push %r15
    push %rax
    mov $8, %rax
    push %rax
    call y_arr_push
    add $24, %rsp
    pop %rcx
    add %r13, %rcx
    mov %rcx, %r14
    jmp yss_scan
yss_next:
    add $1, %rcx
    jmp yss_scan
yss_tail:
    mov (%rbx), %rax
    cmp %rax, %r14
    jge yss_done
    push %rbx
    push %r14
    push %rax
    call y_str_slice
    add $24, %rsp
    push %r15
    push %rax
    mov $8, %rax
    push %rax
    call y_arr_push
    add $24, %rsp
yss_done:
    mov %r15, %rax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_arr_cat(l, r, esz) -> NEW array = l ++ r (the copy form of
# `+`; the operands are untouched). esz is the element width.
y_arr_cat:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov 32(%rbp), %rbx
    mov 24(%rbp), %r12
    mov 16(%rbp), %r9
    mov (%rbx), %r13
    mov (%r12), %rdx
    add %rdx, %r13
    mov %r13, %rdi
    imul %r9, %rdi
    cmp $8, %rdi
    jge ycat_sz
    mov $8, %rdi
ycat_sz:
    push %r13
    cmp $1, %r9
    jne ycat_plain
    call y_alloc_pf
    jmp ycat_ok
ycat_plain:
    call y_alloc
ycat_ok:
    pop %r13
    mov %rax, %r14
    push %r14
    mov $32, %rdi
    call y_alloc
    pop %r14
    mov %r13, (%rax)
    mov %r13, 8(%rax)
    mov %r14, 16(%rax)
    push %rax
    mov %r14, %rdi
    mov 16(%rbx), %rsi
    mov (%rbx), %rcx
    imul %r9, %rcx
    call y_mem_copy
    add %rcx, %rdi
    mov 16(%r12), %rsi
    mov (%r12), %rcx
    imul %r9, %rcx
    call y_mem_copy
    pop %rax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_arr_prepend(arr, val, esz) -> arr with val inserted at the
# front, IN PLACE (the header never moves — every alias sees it).
# The header's fourth word, front, counts the free element slots
# before data in its block: a prepend with front > 0 steps data
# back one slot. Otherwise move the elements right by max(len, 8)
# slots, reusing tail space left by pops when possible. The move is
# disjoint and pays for at least len prepends, just as for y_arr_push.
y_arr_prepend:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov 32(%rbp), %rbx
    mov 24(%rbp), %r12
    mov 16(%rbp), %r9
    mov (%rbx), %rcx
    mov 24(%rbx), %rdx
    test %rdx, %rdx
    jz yapd_grow
    dec %rdx
    mov %rdx, 24(%rbx)
    mov 16(%rbx), %r13
    sub %r9, %r13
    mov %r13, 16(%rbx)
    mov 8(%rbx), %rdx
    inc %rdx
    mov %rdx, 8(%rbx)
    jmp yapd_put
yapd_grow:
    mov %rcx, %r14
    cmp $8, %r14
    jge yapd_room
    mov $8, %r14
yapd_room:
    mov 8(%rbx), %rdi
    lea (%rcx,%r14,1), %rdx
    cmp %rdx, %rdi
    jb yapd_alloc
    sub %r14, %rdi
    mov %rdi, 8(%rbx)
    mov 16(%rbx), %rax
    jmp yapd_move
yapd_alloc:
    add %r14, %rdi
    imul %r9, %rdi
    push %rcx
    push %r9
    cmp $1, %r9
    jne yapd_plain
    call y_alloc_pf
    jmp yapd_ok
yapd_plain:
    call y_alloc
yapd_ok:
    pop %r9
    pop %rcx
yapd_move:
    mov 16(%rbx), %r15
    mov %r14, %r13
    mov %rax, %r14
    dec %r13
    mov %r13, 24(%rbx)
    imul %r9, %r13
    add %rax, %r13
    mov %r13, 16(%rbx)
    mov 8(%rbx), %rdx
    inc %rdx
    mov %rdx, 8(%rbx)
    mov %r15, %rsi
    mov %r13, %rdi
    add %r9, %rdi
    imul %r9, %rcx
    call y_mem_copy
# Vacated word slots in a reused block must not keep pointers alive.
    cmp %r15, %r14
    jne yapd_copied
    cmp $8, %r9
    jne yapd_copied
    xor %eax, %eax
yapd_clear:
    test %rcx, %rcx
    jz yapd_copied
    sub $8, %rcx
    mov %rax, (%r15,%rcx,1)
    jmp yapd_clear
yapd_copied:
    mov (%rbx), %rcx
yapd_put:
    mov %r13, %rax
    mov %r12, %rdx
    call y_arr_put
    inc %rcx
    mov %rcx, (%rbx)
    mov %rbx, %rax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# Store the low %r9 bytes of %rdx at %rax, leaving all registers intact.
# Wider inline descriptors are passed by address, in whole words.
y_arr_put:
    cmp $8, %r9
    je yaput8
    jg yaput_inline
    cmp $4, %r9
    je yaput4
    cmp $2, %r9
    je yaput2
    movb %dl, (%rax)
    ret
yaput2:
    movw %dx, 0(%rax)
    ret
yaput4:
    movl %edx, 0(%rax)
    ret
yaput8:
    mov %rdx, (%rax)
    ret
yaput_inline:
    push %rcx
    push %r11
    mov %r9, %rcx
yaput_word:
    sub $8, %rcx
    mov (%rdx,%rcx,1), %r11
    mov %r11, (%rax,%rcx,1)
    test %rcx, %rcx
    jnz yaput_word
    pop %r11
    pop %rcx
    ret
# y_arr_push_pf(arr, val, 8) -> arr: y_arr_push for elements that can't hold a
# reference. A grown block is a new one, which y_arr_push leaves unflagged; the
# collector would read its numbers, and in wasm's 4 GiB many of them are
# addresses. A frame header's elements follow it, with no block header between.
y_arr_push_pf:
    mov 24(%rsp), %rax
    mov (%rax), %rcx
    cmp 8(%rax), %rcx
    jae yappf_full
    lea 1(%rcx), %rdx
    mov %rdx, (%rax)
    mov 16(%rax), %rdx
    lea (%rdx,%rcx,8), %rdx
    mov 16(%rsp), %rcx
    mov %rcx, (%rdx)
    ret
yappf_full:
    push 24(%rsp)
    push 24(%rsp)
    push 24(%rsp)
    call y_arr_push
    add $24, %rsp
    mov 16(%rax), %rdx
    lea 32(%rax), %rcx
    cmp %rcx, %rdx
    je yappf_done
    or $4, -8(%rdx)
yappf_done:
    ret
# y_arr_push(arr, val, esz) -> arr. esz is the element width.
# The header is {len, cap, data, front} and NEVER moves
# (elements live in a separate block), so growth is invisible to
# aliases, `arr += v` is truly in place, and the returned header is
# the one the caller passed in. Capacity doubles when reached (8
# first), matching yv.c's ya_push; a grown block has no room in
# front, so front becomes 0 (y_arr_prepend). When shifts have left
# at least len free slots in front, the elements slide back over
# them instead: a queue of steady length neither grows nor
# allocates, and each slide is paid for by the shifts before it.
# A free slot at the back (len < cap) is the common case: stored without a
# frame, in %rax %rcx %rdx alone. Assembly callers (y_str_split, the insert
# helper) keep their own registers across the call, %r9 (the element size
# they passed) among them.
y_arr_push:
    mov 24(%rsp), %rax
    mov (%rax), %rcx
    cmp 8(%rax), %rcx
    jae yap_full
    lea 1(%rcx), %rdx
    mov %rdx, (%rax)
    mov 16(%rax), %rdx
    cmp $8, 8(%rsp)
    jne yap_small
    lea (%rdx,%rcx,8), %rdx
    mov 16(%rsp), %rcx
    mov %rcx, (%rdx)
    ret
yap_small:
    jg yap_inline
    cmp $1, 8(%rsp)
    je yap_st1
    cmp $2, 8(%rsp)
    je yap_st2
    lea (%rdx,%rcx,4), %rdx
    mov 16(%rsp), %rcx
    movl %ecx, 0(%rdx)
    ret
yap_st2:
    lea (%rdx,%rcx,2), %rdx
    mov 16(%rsp), %rcx
    movw %cx, 0(%rdx)
    ret
yap_st1:
    add %rcx, %rdx
    mov 16(%rsp), %rcx
    movb %cl, (%rdx)
    ret
yap_inline:
    push %r9
    push %rax
    mov 24(%rsp), %r9
    imul %r9, %rcx
    lea (%rdx,%rcx,1), %rax
    mov 32(%rsp), %rdx
    call y_arr_put
    pop %rax
    pop %r9
    ret
yap_full:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov 32(%rbp), %rbx
    mov 24(%rbp), %r12
    mov 16(%rbp), %r9
    mov (%rbx), %rcx
    mov 8(%rbx), %rdx
    mov 24(%rbx), %r13
    test %r13, %r13
    jz yap_grow
    cmp %rcx, %r13
    jb yap_grow
    add %r13, %rdx
    mov %rdx, 8(%rbx)
    mov 16(%rbx), %rsi
    imul %r9, %r13
    mov %rsi, %rdi
    sub %r13, %rdi
    mov %rdi, 16(%rbx)
    mov %rdi, %r14
    xor %edx, %edx
    mov %rdx, 24(%rbx)
    push %rcx
    imul %r9, %rcx
    call y_mem_copy
    jmp yap_moved
yap_grow:
    mov %rdx, %r13
    shl $1, %r13
    cmp $8, %r13
    jge yap_cap
    mov $8, %r13
yap_cap:
    mov %r13, %rdi
    imul %r9, %rdi
    push %rcx
    push %r9
    cmp $1, %r9
    jne yap_plain
    call y_alloc_pf
    jmp yap_ok
yap_plain:
    call y_alloc
yap_ok:
    pop %r9
    pop %rcx
    mov %rax, %r14
    mov 16(%rbx), %r15
    mov %r13, 8(%rbx)
    mov %r14, 16(%rbx)
    xor %esi, %esi
    mov %rsi, 24(%rbx)
    push %rcx
    mov %r15, %rsi
    mov %r14, %rdi
    imul %r9, %rcx
    call y_mem_copy
yap_moved:
    pop %rcx
    mov %rcx, %rax
    imul %r9, %rax
    add %r14, %rax
    mov %r12, %rdx
    call y_arr_put
    inc %rcx
    mov %rcx, (%rbx)
    mov %rbx, %rax
yap_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
y_arr_insert:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov 40(%rbp), %rbx
    mov 32(%rbp), %r12
    cmp (%rbx), %r12
    ja y_oob
    mov 24(%rbp), %r13
    mov 16(%rbp), %r9
    push %rbx
    push %r13
    push %r9
    call y_arr_push
    add $24, %rsp
    mov %rax, %rbx
    mov 16(%rbx), %r14
    mov (%rbx), %r15
    dec %r15
    imul %r9, %r15
    imul %r9, %r12
# Move the suffix backwards, so the store cannot clobber a later read.
    lea (%r14,%r12,1), %rax
    add %r14, %r15
ins_loop:
    cmp %rax, %r15
    jle ins_put
    dec %r15
    movzbq (%r15), %rdx
    movb %dl, (%r15,%r9,1)
    jmp ins_loop
ins_put:
    mov %r13, %rdx
    call y_arr_put
    mov %rbx, %rax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_arr_extend(arr, other, esz) -> arr: other's elements appended
# (`arr += other` when the element types are one: native.y
# gen_opassign_arr). The block grows once, to the capacity pushing them
# one by one would reach (doubling from 8), and the elements move in
# bulk. other's length and block are read first, so `a += a` doubles a.
y_arr_extend:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov 32(%rbp), %rbx
    mov 24(%rbp), %rax
    mov 16(%rbp), %r9
    mov (%rax), %r12
    mov 16(%rax), %r13
    mov (%rbx), %r14
    mov %r14, %r15
    add %r12, %r15
    mov 8(%rbx), %rdx
    cmp %rdx, %r15
    jle yax_copy
yax_cap:
    shl $1, %rdx
    cmp $8, %rdx
    jge yax_cap1
    mov $8, %rdx
yax_cap1:
    cmp %r15, %rdx
    jl yax_cap
    mov %rdx, %rdi
    imul %r9, %rdi
    push %r9
    push %rdx
    cmp $1, %r9
    jne yax_plain
    call y_alloc_pf
    jmp yax_ok
yax_plain:
    call y_alloc
yax_ok:
    pop %rdx
    pop %r9
    mov %rdx, 8(%rbx)
    mov 16(%rbx), %rsi
    mov %rax, 16(%rbx)
    xor %ecx, %ecx
    mov %rcx, 24(%rbx)
    mov %rax, %rdi
    mov %r14, %rcx
    imul %r9, %rcx
    call y_mem_copy
yax_copy:
    mov %r14, %rdi
    imul %r9, %rdi
    mov 16(%rbx), %rax
    add %rax, %rdi
    mov %r13, %rsi
    mov %r12, %rcx
    imul %r9, %rcx
    call y_mem_copy
    mov %r15, (%rbx)
    mov %rbx, %rax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_bytes_zero(n): a new [byte] of n zero bytes (len = cap = n), its data
# block pointer-free, in one allocation and one word loop. A negative n, or
# one of 2^47 bytes or more (past any address space, and where y_alloc's own
# rounding would wrap), is out of memory. The stack convention: n at 16(%rbp)
# here, the caller pops.
y_bytes_zero:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    mov 16(%rbp), %rbx
    mov $140737488355328, %rax
    cmp %rax, %rbx
    jae y_alloc_fail
    lea 7(%rbx), %rdi
    and $-8, %rdi
    cmp $8, %rdi
    jge ybz_size
    mov $8, %rdi
ybz_size:
    mov %rdi, %r12
    call y_alloc_pf
    mov %rax, %rdx
    mov %r12, %rcx
    shr $3, %rcx
    xor %r8d, %r8d
ybz_zero:
    mov %r8, (%rdx)
    add $8, %rdx
    dec %rcx
    jnz ybz_zero
    push %rax
    mov $32, %rdi
    call y_alloc
    pop %rdx
    mov %rbx, (%rax)
    mov %rbx, 8(%rax)
    mov %rdx, 16(%rax)
    xor %ecx, %ecx
    mov %rcx, 24(%rax)
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_copy_fwd(dst, src, n), the stack convention (n at 8(%rsp), src at 16, dst
# at 24; the caller pops): n bytes front to back. When the destination starts
# less than eight bytes after the source the copy goes a byte at a time, so it
# repeats what it has just written (an lz match, native.y lz_fill); otherwise
# eight at a time, which reads only bytes already in place.
y_copy_fwd:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rcx
    mov %rdi, %rax
    sub %rsi, %rax
    cmp $8, %rax
    jb ycf_bytes
ycf_words:
    cmp $8, %rcx
    jl ycf_bytes
    mov (%rsi), %rax
    mov %rax, (%rdi)
    add $8, %rsi
    add $8, %rdi
    sub $8, %rcx
    jmp ycf_words
ycf_bytes:
    test %rcx, %rcx
    jle ycf_done
    movzbq (%rsi), %rax
    movb %al, (%rdi)
    inc %rsi
    inc %rdi
    dec %rcx
    jmp ycf_bytes
ycf_done:
    xor %eax, %eax
    ret
# y_mem_copy: %rcx bytes from %rsi to %rdi (apart), eight at a time,
# then the rest one by one: nothing read or written past either end.
# Clobbers %rax, %rdx and %r8.
y_mem_copy:
    xor %r8d, %r8d
    mov %rcx, %rax
    and $-8, %rax
ymc_words:
    cmp %rax, %r8
    jge ymc_bytes
    mov (%rsi,%r8,1), %rdx
    mov %rdx, (%rdi,%r8,1)
    add $8, %r8
    jmp ymc_words
ymc_bytes:
    cmp %rcx, %r8
    jge ymc_done
    movzbq (%rsi,%r8,1), %rdx
    movb %dl, (%rdi,%r8,1)
    add $1, %r8
    jmp ymc_bytes
ymc_done:
    ret
y_argv_init:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r13
    push %r14
    push %r15
    mov 24(%rbp), %rbx
    mov 16(%rbp), %r13
    lea 8(%rbx,%r13,8), %rax
    lea y_heap(%rip), %rcx
    mov %rax, 120(%rcx)
    mov %r13, %rax
    shl $3, %rax
    cmp $8, %rax
    jge yai_sz
    mov $8, %rax
yai_sz:
    mov %rax, %rdi
    push %rbx
    push %r13
    call y_alloc
    pop %r13
    pop %rbx
    mov %rax, %r14
    push %r14
    mov $32, %rdi
    call y_alloc
    pop %r14
    mov %rax, %r15
    mov %r13, (%r15)
    mov %r13, 8(%r15)
    mov %r14, 16(%r15)
    xor %r14d, %r14d
yai_loop:
    cmp %r13, %r14
    jge yai_done
    mov (%rbx,%r14,8), %rcx
    push %rcx
    push %rbx
    push %r13
    push %r14
    push %r15
    mov %rcx, %rdi
    call y_cstr_to_str
    mov %rax, %rcx
    pop %r15
    pop %r14
    pop %r13
    pop %rbx
    add $8, %rsp
    mov 16(%r15), %rax
    mov %rcx, (%rax,%r14,8)
    inc %r14
    jmp yai_loop
yai_done:
    mov %r15, %rax
    add $8, %rsp
    pop %r14
    pop %r13
    pop %rbx
    pop %rbp
    ret
y_argv:
    mov %r15, %rax
    ret

# y_heap_base_set() -> the pre-main baseline, in y_heap_base. The prologue
# calls it AFTER y_argv_init, so the baseline the accessor subtracts is what
# the runtime had already handed out -- the argument vector's heap copies
# included -- and heap_used() stops moving with the command line.
y_heap_base_set:
    lea y_heap(%rip), %rcx
    mov 24(%rcx), %rdx
    test %rdx, %rdx
    je y_hbs_main
    mov %fs:24, %rcx
y_hbs_main:
    mov 16(%rcx), %rax
    mov %rax, y_heap_base(%rip)
    ret
y_cstr_to_str:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r13
    push %r14
    mov %rdi, %rbx
    xor %ecx, %ecx
ycs_len:
    movzbq (%rbx,%rcx,1), %rax
    test %rax, %rax
    jz ycs_mk
    inc %rcx
    jmp ycs_len
ycs_mk:
    mov %rcx, %r13
    mov %rcx, %r14
    mov %rcx, %rdi
    add $16, %rdi
    push %rbx
    push %r13
    push %r14
    call y_alloc_pf
    pop %r14
    pop %r13
    pop %rbx
    mov %rax, %rdi
    mov %r13, (%rdi)
    mov %r14, %rcx
    mov %rbx, %rsi
    mov %rdi, %rax
    add $8, %rax
    mov %rax, %rdi
    push %rdi
    push %rsi
    push %rcx
    push %r13
    push %r14
    push %rbx
    call ysc_copy
    pop %rbx
    pop %r14
    pop %r13
    pop %rcx
    pop %rsi
    pop %rdi
    movb $0, 8(%rdi,%r13,1)
    mov %rdi, %rax
    sub $8, %rax
    pop %r14
    pop %r13
    pop %rbx
    pop %rbp
    ret
# y_str_to_bytes(s) -> [byte]: copy the string's bytes into a
# packed array header {len, cap, data...}. One byte per element.
y_str_to_bytes:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r13
    push %r14
    mov 16(%rbp), %rbx
    mov (%rbx), %r13
    mov %r13, %rdi
    cmp $8, %rdi
    jge ystb_sz
    mov $8, %rdi
ystb_sz:
    call y_alloc
    mov %rax, %r14
    push %r14
    mov $32, %rdi
    call y_alloc
    pop %r14
    mov %r13, (%rax)
    mov %r13, 8(%rax)
    mov %r14, 16(%rax)
    push %rax
    mov %rbx, %rsi
    add $8, %rsi
    mov %r14, %rdi
    mov %r13, %rcx
    call y_mem_copy
    pop %rax
    pop %r14
    pop %r13
    pop %rbx
    pop %rbp
    ret
# y_bytes_to_str(b) -> str: the inverse. The result is a string
# header {len, data..., NUL}.
y_bytes_to_str:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r13
    push %r14
    mov 16(%rbp), %rbx
    mov (%rbx), %r13
    mov 16(%rbx), %rbx
    mov %r13, %rdi
    add $16, %rdi
    call y_alloc_pf
    mov %rax, %r14
    mov %r13, (%r14)
    mov %rbx, %rsi
    mov %r14, %rdi
    add $8, %rdi
    mov %r13, %rcx
    call y_mem_copy
    mov %r14, %rsi
    add $8, %rsi
    add %r13, %rsi
    movb $0, (%rsi)
    mov %r14, %rax
    pop %r14
    pop %r13
    pop %rbx
    pop %rbp
    ret
# openat2 with O_PATH | O_CLOEXEC and RESOLVE_NO_SYMLINKS.
y_os_open_path:
    mov 8(%rsp), %rsi
    sub $24, %rsp
    mov $2621440, %rax
    mov %rax, (%rsp)
    xor %eax, %eax
    mov %rax, 8(%rsp)
    mov $4, %rax
    mov %rax, 16(%rsp)
    mov $-100, %rdi
    mov %rsp, %rdx
    mov $24, %r10
    mov $437, %eax
    call y_gc_syscall
    add $24, %rsp
    ret
# statx(fd, "", AT_EMPTY_PATH | AT_STATX_DONT_SYNC, STATX_MNT_ID, &result)
y_os_mount_id:
    mov 8(%rsp), %rdi
    sub $264, %rsp
    xor %eax, %eax
    mov %rax, 144(%rsp)
    mov %rax, 256(%rsp)
    lea 256(%rsp), %rsi
    mov $20480, %rdx
    mov $4096, %r10
    mov %rsp, %r8
    mov $332, %eax
    call y_gc_syscall
    test %rax, %rax
    js yom_done
    mov (%rsp), %rcx
    and $4096, %rcx
    mov $-95, %rax
    test %rcx, %rcx
    jz yom_done
    mov 144(%rsp), %rax
yom_done:
    add $264, %rsp
    ret
# fstatfs(fd, &result). Publish only the four portable counters.
y_os_space:
    mov 16(%rsp), %rdi
    sub $120, %rsp
    mov %rsp, %rsi
    mov $138, %eax
    call y_gc_syscall
    test %rax, %rax
    js yos_done
    mov 128(%rsp), %rdx
    mov 72(%rsp), %rcx
    test %rcx, %rcx
    jnz yos_unit
    mov 8(%rsp), %rcx
yos_unit:
    mov %rcx, (%rdx)
    mov 16(%rsp), %rcx
    mov %rcx, 8(%rdx)
    mov 24(%rsp), %rcx
    mov %rcx, 16(%rdx)
    mov 32(%rsp), %rcx
    mov %rcx, 24(%rdx)
yos_done:
    add $120, %rsp
    ret
# y_os_openat(dirfd, path, plen, flags, mode) -> the fd, or -1.
# The shared std code names ONE entry point for both kernels:
# here it is openat(2) with dirfd AT_FDCWD (-100) and the Linux O_* flags fs.y
# already computes. plen is passed and IGNORED -- openat(2) takes a NUL-
# terminated path, so the byte is already there. The Windows half needs the
# length to widen the path into UTF-16, so the shared signature carries it and
# only one target has a use for it.
# Arguments arrive cdecl-style, pushed right to left, so argN is the closest to
# the return address and arg1 is the furthest: for five arguments that is 8, 16,
# 24, 32 and 40 (%rsp) for args five down to one. y_os_read's three arguments at
# 24, 16 and 8 are the same rule seen from the other end. openat(2) wants four
# of the five in rdi, rsi, rdx and r10, so arg3 (plen) is stepped over.
y_os_openat:
    mov 8(%rsp), %r10
    mov 16(%rsp), %rdx
    mov 32(%rsp), %rsi
    mov 40(%rsp), %rdi
    mov $257, %eax
    syscall
    ret
# y_os_stat(dirfd, path, len, out, flags) -> 0, or -1. `out` is the caller's
# struct-stat-sized buffer and this half lets newfstatat(2) fill it whole;
# fs.y reads st_mode at long 3 and st_size at long 6, and the Windows half
# synthesizes exactly those two fields, which is the contract (see wsys.s).
# Frameless, five arguments: flags at 8(%rsp), out at 16, path at 32.
y_os_stat:
    mov 8(%rsp), %r10
    mov 16(%rsp), %rdx
    mov 32(%rsp), %rsi
    mov 40(%rsp), %rdi
    mov $262, %eax
    syscall
    test %rax, %rax
    jns yostat_ret
    mov $-1, %rax
yostat_ret:
    ret
# y_os_mkdir(path, len, mode) -> 0, or -1, and y_os_unlink(path, len, isdir) ->
# 0, or -1. THREE arguments each and these bodies are frameless, so the last
# pushed (arg3) is at 8(%rsp), arg2 at 16 and arg1 (the path) at 24 --
# mkdirat(2) and unlinkat(2) with AT_FDCWD, and unlinkat's flag is AT_REMOVEDIR
# (512) for a directory. (The first cut used the framed offsets, 32/24/16, so
# make_dir passed a length where mkdirat wanted the path.) The Windows halves
# are in wsys.s.
y_os_mkdir:
    mov 8(%rsp), %rdx
    mov 24(%rsp), %rsi
    mov $-100, %rdi
    mov $258, %eax
    syscall
    test %rax, %rax
    jns yomkdir_ret
    mov $-1, %rax
yomkdir_ret:
    ret
y_os_unlink:
# arg3 is a BOOLEAN (fs.remove_dir passes 1), while unlinkat(2) wants a flag:
# AT_REMOVEDIR is 512.
    mov 8(%rsp), %rdx
    cmp $0, %rdx
    je younlink_file
    mov $512, %rdx
younlink_file:
    mov 24(%rsp), %rsi
    mov $-100, %rdi
    mov $263, %eax
    syscall
    test %rax, %rax
    jns younlink_ret
    mov $-1, %rax
younlink_ret:
    ret
# THE FRAMELESS ARGUMENT TABLE, because three bodies here got it wrong once by
# copying a framed body's numbers: the last pushed argument is at 8(%rsp), so
# with n arguments the pointers are  p1 8n, p2 8(n-1), ... pn 8.
#   n=2: 16/8   n=3: 24/16/8   n=4: 32/24/16/8   n=5: 40/32/24/16/8
# y_os_rename(from, fromlen, to, tolen) -> 0, or -1. FOUR arguments:
# from at 32, to at 16 -- renameat(2). y_os_getcwd(buf, len) and
# y_os_chdir(path, len) are TWO: the pointer at 16, len at 8.
y_os_rename:
    mov 16(%rsp), %r10
    mov 32(%rsp), %rsi
    mov $-100, %rdi
    mov $-100, %rdx
    mov $264, %eax
    syscall
    test %rax, %rax
    jns yorename_ret
    mov $-1, %rax
yorename_ret:
    ret
y_os_getcwd:
    mov 16(%rsp), %rdi
    mov 8(%rsp), %rsi
    mov $79, %eax
    syscall
    test %rax, %rax
    jns yogetcwd_ret
    mov $-1, %rax
yogetcwd_ret:
    ret
y_os_chdir:
    mov 16(%rsp), %rdi
    mov $80, %eax
    syscall
    test %rax, %rax
    jns yochdir_ret
    mov $-1, %rax
yochdir_ret:
    ret
# y_os_list(fd, buf, len, restart) -> the number of BYTES written to buf, or -1.
# The bytes are NUL-terminated names, "." and ".." left out -- ONE format on
# both kernels, because fs.list_dir parses it and must not branch on the
# target. This half reads getdents64 records and rewrites them in place: a
# record is 19 bytes of header plus a NUL-terminated name, so the packed output
# is always shorter than the input and writing at the front cannot catch up
# with the read cursor. FOUR arguments, frameless, so fd is at 32, buf at 24,
# len at 16 and restart (unused here) at 8.
y_os_list:
    mov 32(%rsp), %rdi
    mov 24(%rsp), %rsi
    mov 16(%rsp), %rdx
    mov $217, %eax
    syscall
    test %rax, %rax
    js yolist_fail
    mov $0, %r8
    mov $0, %r9
yolist_rec:
    cmp %rax, %r8
    jge yolist_done
    mov %rsi, %rcx
    add %r8, %rcx
    movzbq 16(%rcx), %r10
    movzbq 17(%rcx), %rdx
    shl $8, %rdx
    add %rdx, %r10
    lea 19(%rcx), %r11
# "." and ".." are dropped here so that every consumer of y_os_list sees the
# same names
    movzbq (%r11), %rdx
    cmp $46, %rdx
    jne yolist_copy
    movzbq 1(%r11), %rdx
    cmp $0, %rdx
    je yolist_next
    cmp $46, %rdx
    jne yolist_copy
    movzbq 2(%r11), %rdx
    cmp $0, %rdx
    je yolist_next
yolist_copy:
    mov $0, %rcx
yolist_cloop:
    mov %r11, %rdx
    add %rcx, %rdx
    movzbq (%rdx), %rdx
    mov %rsi, %rdi
    add %r9, %rdi
    mov %rdx, (%rdi)
    add $1, %r9
    cmp $0, %rdx
    je yolist_next
    add $1, %rcx
    jmp yolist_cloop
yolist_next:
    add %r10, %r8
    jmp yolist_rec
yolist_done:
    mov %r9, %rax
    ret
yolist_fail:
    mov $-1, %rax
    ret
# y_os_set_mode(path, len, mode) -> 0, or -1. THREE arguments, frameless: path
# at 24, len at 16, mode at 8. fchmodat(2) with no flags. The Windows half
# cannot do modes and maps what it can (see wsys.s).
y_os_set_mode:
    mov 8(%rsp), %rdx
    mov 24(%rsp), %rsi
    mov $-100, %rdi
    mov $0, %r10
    mov $268, %eax
    syscall
    test %rax, %rax
    jns yosetmode_ret
    mov $-1, %rax
yosetmode_ret:
    ret
# y_os_close(fd) -> 0, or -1. One contract on both kernels: zero for success,
# negative for failure, which is what fs.close_file's `== 0` asks for and what
# close(2) already returns. NtClose answers an NTSTATUS instead, so the Windows
# half folds "not a success" into -1 rather than handing a 0xC00000xx back as
# if it were a descriptor.
y_os_close:
    mov 8(%rsp), %rdi
    mov $3, %eax
    syscall
    test %rax, %rax
    jns yosc_ret
    mov $-1, %rax
yosc_ret:
    ret
# y_os_cmdline_ptr() / y_os_cmdline_len(): the process's UTF-16 command line and
# its length in units. A Linux process has no such thing (argv comes in on the
# stack), so both answer 0; the Windows half reads the PEB (wsys.s).
y_os_cmdline_ptr:
    xor %eax, %eax
    ret
y_os_cmdline_len:
    xor %eax, %eax
    ret
# y_os_spawn(paths, argv, envp, in, out, err) -> pid or negative errno.
# A close-on-exec pipe distinguishes a failed execve from a program that
# really exits 127. The child only uses async-signal-safe syscalls.
y_os_spawn:
    sub $32, %rsp
    mov %rsp, %rdi
    mov $524288, %esi
    mov $293, %eax
    syscall
    test %rax, %rax
    js ysp_done
    mov $57, %eax
    syscall
    test %rax, %rax
    jz ysp_child
    mov %rax, 8(%rsp)
    mov 0(%rsp), %rdi
    shr $32, %rdi
    mov $3, %eax
    syscall
    mov 8(%rsp), %rax
    test %rax, %rax
    js ysp_closed
ysp_read:
    mov 0(%rsp), %rdi
    shl $32, %rdi
    shr $32, %rdi
    lea 16(%rsp), %rsi
    mov $8, %edx
    xor %eax, %eax
    call y_gc_syscall
    cmp $-4, %rax
    je ysp_read
    test %rax, %rax
    jz ysp_closed
    jns ysp_reap
    mov %rax, 16(%rsp)
ysp_reap:
    mov 8(%rsp), %rdi
    xor %esi, %esi
    xor %edx, %edx
    xor %r10d, %r10d
    mov $61, %eax
    syscall
    cmp $-4, %rax
    je ysp_reap
    mov 16(%rsp), %rax
    mov %rax, 8(%rsp)
ysp_closed:
    mov 0(%rsp), %rdi
    shl $32, %rdi
    shr $32, %rdi
    mov $3, %eax
    syscall
    mov 8(%rsp), %rax
ysp_done:
    add $32, %rsp
    ret
ysp_child:
    mov 56(%rsp), %rdi
    xor %esi, %esi
    call ysp_stdio
    mov 48(%rsp), %rdi
    mov $1, %esi
    call ysp_stdio
    mov 40(%rsp), %rdi
    mov $2, %esi
    call ysp_stdio
    mov 80(%rsp), %r8
    mov $-2, %r9
ysp_next:
    mov (%r8), %rdi
    test %rdi, %rdi
    jz ysp_missing
    add $8, %r8
    mov 72(%rsp), %rsi
    mov 64(%rsp), %rdx
    mov $59, %eax
    syscall
    cmp $-2, %rax
    je ysp_next
    cmp $-20, %rax
    je ysp_next
    cmp $-13, %rax
    jne ysp_error
    mov %rax, %r9
    jmp ysp_next
ysp_missing:
    mov %r9, %rax
ysp_error:
    mov %rax, 16(%rsp)
ysp_report:
    mov 0(%rsp), %rdi
    shr $32, %rdi
    lea 16(%rsp), %rsi
    mov $8, %edx
    mov $1, %eax
    syscall
    cmp $-4, %rax
    je ysp_report
    mov $127, %edi
    mov $231, %eax
    syscall
ysp_stdio:
    test %rdi, %rdi
    js ysp_stdio_done
    cmp %rdi, %rsi
    je ysp_already
    mov $33, %eax
    syscall
    jmp ysp_check
ysp_already:
    mov $2, %esi
    xor %edx, %edx
    mov $72, %eax
    syscall
ysp_check:
    test %rax, %rax
    jns ysp_stdio_done
    add $8, %rsp
    jmp ysp_error
ysp_stdio_done:
    ret
# ── sockets: the Linux calls net.y and ipc.y make, one block each (wnet.s is the
# Windows half). The ones that can block go through y_gc_syscall, as a literal
# syscall number in the emitter's list does.
# y_os_socket(domain, type, proto) -> a descriptor, or a negative errno.
y_os_socket:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $41, %eax
    syscall
    ret
# y_os_connect(fd, addr, alen) / y_os_bind(fd, addr, alen) -> 0, or a negative errno.
y_os_connect:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $42, %eax
    call y_gc_syscall
    ret
y_os_bind:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $49, %eax
    syscall
    ret
# y_os_listen(fd, backlog) -> 0, or a negative errno.
y_os_listen:
    mov 16(%rsp), %rdi
    mov 8(%rsp), %rsi
    mov $50, %eax
    syscall
    ret
# y_os_accept(fd) -> a connected descriptor, or a negative errno.
y_os_accept:
    mov 8(%rsp), %rdi
    xor %esi, %esi
    xor %edx, %edx
    mov $43, %eax
    call y_gc_syscall
    ret
# y_os_getsockname(fd, addr, lenp) -> 0, or a negative errno.
y_os_getsockname:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $51, %eax
    syscall
    ret
# y_os_setsockopt(fd, level, opt, val, len) -> 0, or a negative errno.
y_os_setsockopt:
    mov 40(%rsp), %rdi
    mov 32(%rsp), %rsi
    mov 24(%rsp), %rdx
    mov 16(%rsp), %r10
    mov 8(%rsp), %r8
    mov $54, %eax
    syscall
    ret
# y_os_send(fd, buf, len, flags) -> bytes sent, or a negative errno: sendto(2)
# without an address.
y_os_send:
    mov 32(%rsp), %rdi
    mov 24(%rsp), %rsi
    mov 16(%rsp), %rdx
    mov 8(%rsp), %r10
    xor %r8d, %r8d
    xor %r9d, %r9d
    mov $44, %eax
    call y_gc_syscall
    ret
# y_os_recv(fd, buf, len) -> bytes received (0 at end of stream), or a negative
# errno: read(2).
y_os_recv:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    xor %eax, %eax
    call y_gc_syscall
    ret
# y_os_closesocket(fd) -> 0, or a negative errno: close(2).
y_os_closesocket:
    mov 8(%rsp), %rdi
    mov $3, %eax
    syscall
    ret
# y_os_poll(fds, nfds, ms) -> the number of ready entries, 0 on timeout, or a
# negative errno: poll(2).
y_os_poll:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $7, %eax
    call y_gc_syscall
    ret
# y_os_getuid() -> the user id: getuid(2).
y_os_getuid:
    mov $102, %eax
    syscall
    ret
# y_os_dns_servers(buf, cap) -> the length of resolv.conf-format text naming the
# system's DNS servers, written to buf. A Linux system keeps them in
# /etc/resolv.conf, which net.y reads itself, so there is nothing to add here.
y_os_dns_servers:
    xor %eax, %eax
    ret
# y_os_ioctl(fd, req, argp) -> 0 or more, or a negative errno: ioctl(2). tui.y
# asks the terminal's termios and window size through it (wcon.s is the Windows
# half, which translates them to the console).
y_os_ioctl:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $16, %eax
    syscall
    ret
# y_os_tty_read(buf, len) -> bytes read from the terminal (fd 0), 0 at end of
# input or when the terminal's VTIME ran out, or a negative errno: read(2), which
# the kernel gives the VMIN/VTIME of the termios set before.
y_os_tty_read:
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    xor %edi, %edi
    xor %eax, %eax
    call y_gc_syscall
    ret
# y_os_setsid() -> the new session's id, or a negative errno: setsid(2).
y_os_setsid:
    mov $112, %eax
    syscall
    ret
# y_os_audio_devs() / y_os_audio_open(rate, channels) / y_os_audio_write(h, buf,
# len) / y_os_audio_close(h): the system's own audio output, which a Linux
# system does not have in this sense (it has a sound server: std/snd.y speaks to
# one over a socket). The Windows half (wcon.s) is waveOut.
y_os_audio_devs:
    xor %eax, %eax
    ret
y_os_audio_open:
    mov $-38, %rax
    ret
y_os_audio_write:
    mov $-38, %rax
    ret
y_os_audio_close:
    mov $-38, %rax
    ret
# y_os_gui_sym(dll, name) / y_os_gui_call(fn, args, n) / y_os_gui_wndproc(ring, defproc): the way into
# user32 and gdi32 for a Win32 window. A Linux process has no such DLLs, so: no
# symbol, -ENOSYS, no procedure. The Windows half is wgui.s.
y_os_gui_sym:
    xor %eax, %eax
    ret
y_os_gui_call:
    mov $-38, %rax
    ret
y_os_gui_wndproc:
    xor %eax, %eax
    ret
# The three names below let std/ui call the system's shared libraries (OpenGL ES)
# from a static program: std/ui/ui_dl.y maps the system's ld.so and has it start a
# program that is only a description. x86-64 only: AArch64 (linker.y arch_core),
# Windows (wgui.s) and the web (web.s) answer -ENOSYS.
#
# y_os_lib_host(&open, &symbol) -> an existing loader context or 0.
# A static image needs the standalone graphics bootstrap. The dynamic
# Linux x64 link replaces this probe and y_os_lib_call together.
y_os_lib_host:
    xor %eax, %eax
    ret
# y_os_lib_call(fn, args, n, fs) -> fn(args[0], .., args[n-1]) in the System V
# convention, with `fs`, the C library's %fs base, in place of ours: the C library and
# Y's threads each keep their own state behind it, so no Y code may run in between.
# The block holds at least six quadwords, so the register loads read inside it. Once
# there are threads this counts as a system call (y_gc_syscall): waiting for the
# display must not hold up a collection. The standalone loaders negate
# the base only if Linux advertised FSGSBASE in AT_HWCAP2. In that case
# exchange bases in user mode instead of three arch_prctl calls per draw
# command. Preserve the original safe-point and parking protocol.
y_os_lib_call:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8, %rsp
    mov 40(%rbp), %r14
    mov 32(%rbp), %r13
    mov 24(%rbp), %r12
    mov 16(%rbp), %r15
    test %r15, %r15
    js yll_user_get
    mov %rsp, %rsi
    mov $4099, %rdi
    mov $158, %eax
    syscall
    jmp yll_stack
yll_user_get:
# rdfsbase %rax
    .byte 243,72,15,174,192
    mov %rax, (%rsp)
yll_stack:
    mov %r12, %rax
    add $1, %rax
    and $-2, %rax
    shl $3, %rax
    sub %rax, %rsp
    and $-16, %rsp
    mov %r12, %rcx
    sub $6, %rcx
    cmp $0, %rcx
    jle yll_copied
    lea 48(%r13), %rsi
    mov %rsp, %rdi
yll_copy:
    mov (%rsi), %rax
    mov %rax, (%rdi)
    add $8, %rsi
    add $8, %rdi
    sub $1, %rcx
    jnz yll_copy
yll_copied:
    lea y_heap(%rip), %rbx
    mov 24(%rbx), %rbx
    test %rbx, %rbx
    jz yll_go
yll_check:
    mov y_gc_stw(%rip), %rax
    test %rax, %rax
    jz yll_park
    mov y_gc_safe_fn(%rip), %rax
    call *%rax
    jmp yll_check
yll_park:
    mov %fs:24, %rbx
    mov %rsp, 88(%rbx)
    mov $4, %rax
    mov %rax, 96(%rbx)
yll_go:
    mov %r15, %rsi
    test %rsi, %rsi
    js yll_user_set
    mov $4098, %rdi
    mov $158, %eax
    syscall
    jmp yll_args
yll_user_set:
    neg %rsi
# wrfsbase %rsi
    .byte 243,72,15,174,214
yll_args:
    mov (%r13), %rdi
    mov 8(%r13), %rsi
    mov 16(%r13), %rdx
    mov 24(%r13), %rcx
    mov 32(%r13), %r8
    mov 40(%r13), %r9
# Mirror the first two words for fixed (float, float) calls, as in y_ffi_lib_call.
    movq %rdi, %xmm0
    movq %rsi, %xmm1
    xor %eax, %eax
    call *%r14
    mov %rax, %r12
    mov -48(%rbp), %rsi
    test %r15, %r15
    js yll_user_restore
    mov $4098, %rdi
    mov $158, %eax
    syscall
    jmp yll_restored
yll_user_restore:
# wrfsbase %rsi
    .byte 243,72,15,174,214
yll_restored:
    test %rbx, %rbx
    jz yll_out
    xor %eax, %eax
    xchg %rax, 96(%rbx)
    mov y_gc_stw(%rip), %rax
    test %rax, %rax
    jz yll_out
    mov y_gc_safe_fn(%rip), %rax
    call *%rax
yll_out:
    mov %r12, %rax
    lea -40(%rbp), %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_os_lib_start(entry, sp, slot) -> the C library's %fs base, once ld.so, entered at
# `entry` on the stack `sp`, has started the program it was told about. That program's
# entry point is yll_back, whose address goes into *slot (AT_ENTRY's value, in the
# auxiliary vector on that stack) before the jump. ld.so passes %rsp on as it got it, so
# argv[0] is where our own stack pointer waits: at 8 in the 16 bytes it points to. The
# caller's %fs base is put back.
y_os_lib_start:
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16, %rsp
    mov %rsp, %rsi
    mov $4099, %rdi
    mov $158, %eax
    syscall
    mov 72(%rsp), %rcx
    lea yll_back(%rip), %rax
    mov %rax, (%rcx)
    mov 88(%rsp), %rax
    mov 80(%rsp), %rsi
    mov 8(%rsi), %rcx
    mov %rsp, 8(%rcx)
    mov %rsi, %rsp
    xor %edx, %edx
    xor %ebp, %ebp
    jmp *%rax
yll_back:
    mov 8(%rsp), %rcx
    mov 8(%rcx), %rsp
    lea 8(%rsp), %rsi
    mov $4099, %rdi
    mov $158, %eax
    syscall
    mov (%rsp), %rsi
    mov $4098, %rdi
    mov $158, %eax
    syscall
    mov 8(%rsp), %rax
    add $16, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
# y_os_map(at, len, prot, flags, fd, off) -> mmap(2)'s address, or a negative errno.
y_os_map:
    mov 48(%rsp), %rdi
    mov 40(%rsp), %rsi
    mov 32(%rsp), %rdx
    mov 24(%rsp), %r10
    mov 16(%rsp), %r8
    mov 8(%rsp), %r9
    mov $9, %eax
    syscall
    ret
# y_os_environ(buf, cap) -> the process's environment in /proc/self/environ's
# shape, or -1. A Linux process reads /proc/self/environ itself (std/fs.y), so
# there is nothing to answer here; the Windows half (wsys.s) converts the
# environment block.
y_os_environ:
    mov 16(%rsp), %rdi
    mov 8(%rsp), %rsi
    test %rdi, %rdi
    jz yoenv_none
    lea y_heap(%rip), %r8
    mov 120(%r8), %r8
    test %r8, %r8
    jz yoenv_none
    xor %eax, %eax
yoenv_entry:
    mov (%r8), %r9
    test %r9, %r9
    jz yoenv_done
    add $8, %r8
yoenv_byte:
    cmp %rsi, %rax
    jge yoenv_over
    movzbq (%r9), %rcx
    mov %cl, (%rdi,%rax,1)
    inc %rax
    inc %r9
    test %rcx, %rcx
    jnz yoenv_byte
    jmp yoenv_entry
yoenv_done:
    ret
yoenv_over:
    mov $-3, %rax
    ret
yoenv_none:
    mov $-1, %rax
    ret

# y_os_host_sym(name, len) -> a handle for a host symbol, and
# y_os_host_call(handle, args, n) -> the call's result. Only the web target has
# a host object; src/y/arch/web.s replaces both with its private
# syscalls. A native build answers "no such symbol" and -ENOSYS, the same
# failure std/web reports on Linux.
y_os_host_sym:
    xor %eax, %eax
    ret
y_os_host_call:
    mov $-38, %rax
    ret

# The architecture of the executable, independent of its chosen output target.
y_host_machine:
    mov $62, %rax
    ret

# The host OS of the executable: 0 = linux, 1 = win, -1 = other.
y_host_os:
    xor %eax, %eax
    ret

# y_os_exe_path(buf, cap) -> byte length of this executable's path (no NUL),
# or a negative error code. readlinkat(267) maps to AArch64 78 as well.
y_os_exe_path:
    mov $-100, %rdi
    lea y_proc_self_exe(%rip), %rsi
    mov 16(%rsp), %rdx
    mov 8(%rsp), %r10
    mov $267, %eax
    syscall
    ret
y_proc_self_exe: .string "/proc/self/exe"

# y_os_system_certs(buf, cap) -> total bytes needed for [u32_le len, DER...]
# entries from the OS trust store, or -1 on Linux where std/x509 reads PEM files.
y_os_system_certs:
    mov $-1, %rax
    ret

# y_os_cpu_count() -> number of usable logical CPUs (cpusets / taskset).
# sched_getaffinity needs room for the kernel's entire mask, not only
# the CPUs in this task's set. Allow up to 8192 logical CPUs.
y_os_cpu_count:
    sub $1024, %rsp
    mov $0, %rdi
    mov $1024, %rsi
    mov %rsp, %rdx
    mov $204, %eax
    call y_gc_syscall
    test %rax, %rax
    jle yocc_one
    mov %rax, %rcx
    xor %eax, %eax
    xor %r8, %r8
yocc_byte:
    cmp %rcx, %r8
    jge yocc_done
    movzbq (%rsp,%r8,1), %rdx
yocc_bit:
    test %rdx, %rdx
    jz yocc_next
    mov %rdx, %r9
    and $1, %r9
    add %r9, %rax
    shr $1, %rdx
    jmp yocc_bit
yocc_next:
    inc %r8
    jmp yocc_byte
yocc_done:
    test %rax, %rax
    jnz yocc_ret
yocc_one:
    mov $1, %rax
yocc_ret:
    add $1024, %rsp
    ret
