// Each argument uses its target parameter's type, not its source index.
def message(count: long, text: str, visible = false) -> str {
    if (visible) { text + count as str } else { "hidden" }
};
println(message(visible: true, text: "n=", count: 7));
println(message(text: "n=", count: 7));

def sum<T>(x: T, f: (T) -> long, offset = 10) -> long { f(x) + offset };
println(sum<long>(f: n => n * 2, x: 4));

// The literal determines both the order and the parameter names.
println((def (x: long, y: long) -> long { x - y })(y: 3, x: 8));
