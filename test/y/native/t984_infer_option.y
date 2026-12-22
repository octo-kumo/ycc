import std.sort;
def first<T>(xs: [T]) -> T { xs[0] }
def value(x: long?) -> long {
    if (x == none) { return -1; };
    x
}
def fallback() -> long { println("fallback"); 4 }
let xs = sort.asc([3, 1, 2]);
let words = ["hi", "hello"];
println(xs, " ", first(words));
println(value(none), " ", value(some(7)));
let n: long? = none;
println(some(2) ?? fallback());
println(n ?? fallback());
