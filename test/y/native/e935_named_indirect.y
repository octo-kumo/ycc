// expect-error: named arguments require a declaration with parameter names
def run(f: (long) -> long) -> long { f(x: 3) };
def square(x: long) -> long { x * x };
print(run(square));
