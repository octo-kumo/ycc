// Optional parameters `b?: T`: the body sees a T?; a call may leave the
// argument out (none) or pass a plain T (some), and they mix with defaults.
def show(a: long, b?: long) -> str {
    if (is_some(b)) { a as str + "+" + unwrap(b) as str } else { a as str }
};
println(show(1));
println(show(1, 2));
def greet(name: str, greeting?: str, punct = "!") -> str {
    let g = "hello";
    if (is_some(greeting)) { g = unwrap(greeting); };
    g + " " + name + punct
};
println(greet("bob"));
println(greet("bob", "hi"));
println(greet("bob", "hi", "?"));
def opts(a?: long, b?: [long]) -> long {
    let n = 0;
    if (is_some(a)) { n = n + unwrap(a); };
    if (is_some(b)) { n = n + len(unwrap(b)); };
    n
};
println(opts());
println(opts(5));
println(opts(5, [1, 2, 3]));