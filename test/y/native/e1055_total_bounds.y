// expect-error: 'shrink' is total, but may trap or fail to terminate
// expect-error: 'rewind' is total, but may trap or fail to terminate
// expect-error: 'extend_iteration' is total, but may trap or fail to terminate
def shrink(xs: [long]) total -> long {
    let alias = xs;
    let sum = 0;
    for i in 0..len(xs) {
        sum += xs[i];
        alias.pop();
    }
    sum
}
def rewind(n: long) total -> void {
    for i in 0..n { i--; }
}
def extend_iteration(xs: [long]) total -> void {
    for x in xs { xs += x; }
}
