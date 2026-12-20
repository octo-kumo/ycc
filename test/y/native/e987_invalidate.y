// expect-error: expected long, got long?
def bad(x: long?) -> long {
    if (x == none) { return -1; };
    x = none;
    x
}
