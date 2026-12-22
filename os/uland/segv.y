// segv -- touch an unmapped address: the kernel must end this task (exit status
// 139) and leave the shell running.
let p: *long = ptr_from(8);
print("before\n");
*p = 1;
print("not reached\n");
