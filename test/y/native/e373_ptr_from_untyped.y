// expect-error: ptr_from does not say which pointer type it makes; write it: let p: *T = ptr_from(n)
let p = ptr_from(4096);
print("no\n");
