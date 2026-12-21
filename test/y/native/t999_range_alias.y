// The upper bound is a snapshot. A mutation through an alias can invalidate it.
def scan(xs: [long]) {
    let alias = xs;
    for i in 0..xs.length {
        if i == 0 { alias.pop(); }
        let v = xs[i];
        if v < 0 { break }
    }
}
scan([1, 2])
