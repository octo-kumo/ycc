import std.sort;
def first<T>(xs: [T]) -> T { xs[0] }
def value(x: long?) -> long {
    if (x == none) { return -1; };
    x
}
def fallback() -> long { print("fallback"); 4 }
let xs = sort.asc([3, 1, 2]);
let words = ["hi", "hello"];
print(xs, " ", first(words));
print(value(none), " ", value(some(7)));
let n: long? = none;
print(some(2) ?? fallback());
print(n ?? fallback());
