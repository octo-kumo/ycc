export { fit, least };

def fit(v: long) -> long { clamp(v, 0, 10) + min(v, 3) + len("abc") }
def least(xs: [long]) -> long {
    let low = xs[0];
    for x in xs { low = min(low, x) }
    low
}
