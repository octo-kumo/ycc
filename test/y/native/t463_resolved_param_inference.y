// Calls to another binding of the same spelling cannot contribute hints.
def outer() -> str {
    def pick(x) -> str { x };
    pick("nested")
};
def pick(x) -> float { x };
def reverse(x) -> float { x };
def body(a: long, b) -> str { b + "!" };
print(pick(1), " ", pick(2.5));
print(reverse(2.5), " ", reverse(1));
print(outer());
print(body(0, "ok"));
