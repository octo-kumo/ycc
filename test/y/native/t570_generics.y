// Generic declarations are hoisted, can use other templates and remain
// ordinary function values. A field and a parameter may share a spelling.
let make: (str) -> Box<str> = box<str>;
println(make("hello").T);
println(box<long>(9).T);

type Box<T> = { T: T };
def box<T>(x: T) -> Box<T> { { T: x } };
type Pair<A, B> = { first: A, second: B };
def pair<A, B>(x: A, y: B) -> Pair<A, Box<B>> {
    { first: x, second: box<B>(y) }
};
let p: Pair<[long], Box<str>>=pair<[long], str>([4, 8], "yes");
println(p.first[1]);
println(p.second.T);
println(box<(long, str) -> bool>(def (n: long, s: str) -> bool { len(s) == n }).T(3, "abc"));
println(box<{ x: long, y: long }>({ x: 10, y: 20 }).T.y);

type Chain<T> = { item: T, next: Chain<T>? };
def last<T>(node: Chain<T>) -> T {
    if (node.next == none) { return node.item; };
    self(node.next!)
};
let tail: Chain<str> = { item: "last", next: none };
println(last<str>({ item: "first", next: some(tail) }));

def first<T>(xs: [T]) -> Result<T, str> {
    if (len(xs) == 0) { return { error: "empty" }; };
    { value: xs[0] }
};
foreach (xs in [[23], [45]]) {
    match first<long>(xs) {
        Ok<long> x => println(x.value),
        Err<str> e => println(e.error)
    };
};
let empty: Result<Box<long>, str> = first<Box<long>>([]);
match empty {
    Ok<Box<long>> x => println(x.value.T),
    Err<str> e => println(e.error)
};
// Neither shifts nor angles in literal text are type arguments.
println((32 >> 2) < (1 << 4));
println("Result<T, E>");
