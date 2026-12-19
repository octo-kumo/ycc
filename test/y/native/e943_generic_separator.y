// expect-error: expected ';', got 'def'
let n = 1
def identity<T>(x: T) -> T { x }
print(identity<long>(n));
