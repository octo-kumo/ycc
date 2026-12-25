// expect-error: 'pick' is not a function
def pick<T>(x: T) -> T { x }
def apply(f: (long) -> long) -> long { f(1) }
let _ = apply(pick => pick(4));
