// expect-error: is total, but may trap or fail to terminate
def spin(n: long) total -> long {
    let i = 0;
    while (i < n) { i++; };
    i
}
println(spin(3));
