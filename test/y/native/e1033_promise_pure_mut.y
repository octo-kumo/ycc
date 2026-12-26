// expect-error: is pure, but has side effects or mutates arguments
def mutate(xs: [long]) pure -> void {
    xs[0] = 42;
}
let a = [1];
mutate(a);
