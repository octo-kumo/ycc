# The AArch64 backend lowers these ordinary IR blocks to the macOS host
# boundary. Handles are local to the linked application, not code pointers.
#=== replace: y_os_host_sym ===
y_os_host_sym:
    mov 16(%rsp), %rdi
    mov 8(%rsp), %rsi
    mov $22785, %eax
    syscall
    ret
#=== replace: y_os_host_call ===
y_os_host_call:
    mov 24(%rsp), %rdi
    mov 16(%rsp), %rsi
    mov 8(%rsp), %rdx
    mov $22786, %eax
    syscall
    ret
#=== replace: y_host_os ===
y_host_os:
    mov $-1, %rax
    ret
