// Conflicting literal hints require an annotation in either call order.
// expect-error: parameter 'a' has no type (annotate it)
// expect-error: parameter 'b' has no type (annotate it)
def f(a) -> long { a };
print(f(1));
print(f("x"));
def g(b) -> long { b };
print(g("x"));
print(g(1));
