// expect-error: 'indirect' is pure, but has side effects or mutates arguments
// expect-error: 'field_call' is total, but may trap or fail to terminate
// expect-error: 'each_call' is deterministic, but has nondeterministic behavior
// expect-error: 'unconstrained' is total, but may trap or fail to terminate
type Holder = { cb: (long) noalloc -> long };
def indirect(f: (long) noalloc -> long) pure -> long { f(1) }
def field_call(h: Holder) total -> long { h.cb(1) }
def each_call(xs: [long], f: (long) noalloc -> void) deterministic -> void { xs.foreach(f); }
def unconstrained(f: (long) -> long) total -> long { f(1) }
