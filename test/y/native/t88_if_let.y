// `if let PATTERN = EXPR { ... } else { ... }`: the block when EXPR matches
// PATTERN (with the pattern's names bound), the else when it does not. The
// `else` is optional, and a missing one is a statement -- not a value, and
// not an empty branch (the level-1 lint below must stay quiet).
type Leaf = { tag: str, n: long };
type Node = { leaf: Leaf?, name: str };

def payload(o: long?) -> long {
    if let some(x) = o { x } else { -1 }
};
println(payload(some(7)), " ", payload(none));

// both arms, with the binding visible in the first
let o: long? = some(7);
let n: long? = none;
if let some(v) = o { println("some ", v) } else { println("none") };
if let some(v) = n { println("some ", v) } else { println("none") };

// no else: nothing runs where the pattern does not match
if let some(v) = n { println("some ", v) };
if let some(v) = o { println("some ", v) };

// as an expression: the value is the arm that ran
println(if let some(v) = o { v * 2 } else { -1 });
println(if let some(v) = n { v * 2 } else { -1 });

// a record payload, and the fields of the bound value
let node: Node = { leaf: some({ tag: "T", n: 3 }), name: "root" };
let bare: Node = { leaf: none, name: "bare" };
if let some(rec) = node.leaf {
    println("leaf ", rec.tag, " ", rec.n);
};
if let some(rec) = bare.leaf {
    println("leaf ", rec.tag);
} else {
    println("no leaf");
};

// the record and type patterns a match arm takes, as `if let` takes them
let lf: Leaf = { tag: "L", n: 5 };
if let Leaf { n: k } = lf { println("k ", k) } else { println("no k") };
if let Leaf { tag: t } = lf { println("t ", t) } else { println("no t") };

// `some()` with no name: the test on its own
if let some() = o { println("any some") } else { println("none") };
if let some() = n { println("any some") } else { println("none") };

// a value pattern, and the subject read exactly once
let calls = 0;
def counted() -> long { calls = calls + 1; calls };
if let 2 = counted() { println("two") } else { println("not two") };
println("calls ", calls);

// `if let` over a propagated chain: the binding takes the option's payload,
// so the two agree on where the value is
let wrap: {leaf: Leaf?}? = some({ leaf: some({ tag: "P", n: 9 }) });
let hollow: {leaf: Leaf?}? = some({ leaf: none });
let absent: {leaf: Leaf?}? = none;
if let some(rec) = wrap?.leaf { println("propagated ", rec.tag) };
if let some(rec) = hollow?.leaf { println("propagated ", rec.tag) } else { println("nothing there") };
if let some(rec) = absent?.leaf { println("propagated ", rec.tag) } else { println("absent") };

// a loop over a list of options: the `if let` is the `while`'s body test
let items: [long?] = [some(1), none, some(3)];
let i = 0;
let total = 0;
while (i < len(items)) {
    if let some(v) = items[i] { total = total + v };
    i = i + 1;
};
println("total ", total);

// `_` is the wildcard: it always matches, binds nothing and tests nothing,
// so the block runs and the else cannot. The subject is still read once.
let hits = 0;
def counted_wild() -> long { hits = hits + 1; 0 };
if let _ = counted_wild() { println("wild ran") } else { println("wild else") };
println("hits ", hits);
let nothing: long? = none;
if let _ = nothing { println("wild over none") };
println(if let _ = 0 { "wild value" } else { "unreachable" });
// the level-1 lint stays quiet about the dropped value
if let _ = 1 { println("dropped") };