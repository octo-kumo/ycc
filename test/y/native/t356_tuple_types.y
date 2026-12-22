// Tuples: a parenthesized type list is a record with positional field names,
// so `.0`/`.1` reads and a tuple returned from a function are ordinary
// first-class record values.
def divmod(a: long, b: long) -> (long, long) {
    (a / b, a % b)
};

def sum(t: (long, long)) -> long { t.0 + t.1 };

def main() -> long {
    let tup: (long, str, float) = (1, "hello", 3.14);
    let inferred = (2, "world", 2.71);
    println(tup.0);
    println(tup.1);
    println(tup.2);
    println(inferred.0);
    println(inferred.2);
    let q = divmod(17, 5);
    println(q.0);
    println(q.1);
    println(sum((10, 20)));
    0
};

exit(main());
