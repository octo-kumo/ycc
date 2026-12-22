// Calls to another binding of the same spelling cannot contribute hints.
def outer() -> str {
    def pick(x) -> str { x };
    pick("nested")
};
def pick(x) -> float { x };
def reverse(x) -> float { x };
def body(a: long, b) -> str { b + "!" };
println(pick(1), " ", pick(2.5));
println(reverse(2.5), " ", reverse(1));
println(outer());
println(body(0, "ok"));
