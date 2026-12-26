// expect-error: is deterministic, but has nondeterministic behavior
def noisy(x: long) deterministic -> long {
    println(x);
    x
}
noisy(1);
