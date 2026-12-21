// expect-error: missing type argument 'U' for 'first'
def first<T, U>(x: T) { x }
print([1, 2].map(first))
