// expect-error: cannot modify through readonly view
// expect-error: cannot modify 'counts': it is a constant
def bump(xs: readonly [long]) -> void { atomic_add(xs, 0, 1); }
const counts = [1];
atomic_cas(counts, 0, 1, 2);
