// expect-error: atomic_add needs an array as its first argument, got long
let _ = atomic_add(42, 0, 1);
