// A union value holds its member with the union's shared fields (every
// member has them, with one type) first, then the member's own: a shared
// field is one load at one place, whatever the member. A standalone record
// has all its fields sorted by name. A value going from one layout to the
// other -- a member into the union, the union into a member, one union
// into another -- is a cast: the record is copied where the layouts
// differ, wherever the value goes.
type Leaf = { id: long, tag: str, v: long };
type Add = { a: Expr, b: Expr, id: long, tag: str };
type Mul = { a: Expr, b: Expr, id: long, scale: long, tag: str };
type Neg = { e: Expr, id: long, tag: str };
type Expr = Leaf | Add | Mul | Neg;
type Bin = Add | Mul;

def leaf(n: long, v: long) -> Expr { { id: n, tag: "leaf", v: v } };

def eval(x: Expr) -> long {
    match x {
        Leaf l => l.v,
        Add { a, b } => self(a) + self(b),
        Mul m => self(m.a) * self(m.b) * m.scale,
        Neg { e: inner } => 0 - self(inner)
    }
};

let one = leaf(1, 1);
let two = leaf(2, 2);
// standalone members, laid out sorted
let s: Add = { a: one, b: two, id: 3, tag: "add" };
let m: Mul = { a: one, b: two, id: 5, scale: 10, tag: "mul" };
println(s.id, " ", s.tag, " ", m.scale);

// into the union: shared fields read through it
let e: Expr = s;
println(e.id, " ", e.tag, " ", eval(e));
let xs: [Expr] = [];
xs += s;
xs += one;
xs += { e: e, id: 4, tag: "neg" };
xs += m;
foreach (x in xs) { println(x.id, " ", x.tag, " ", eval(x)); };

// out of the union: a checked cast
let back = xs[0] as Add;
println(back.a.id, " ", back.b.id, " ", back.id, " ", back.tag);
let mb = xs[3] as Mul;
println(mb.scale, " ", mb.tag);

// one union into another: Bin shares a, b, id and tag
let bins: [Bin] = [];
bins += s;
bins += m;
foreach (b in bins) { println(b.a.id, " ", b.b.id, " ", b.id, " ", b.tag); };
let wide: Expr = bins[1];
println(wide.tag, " ", eval(wide));
let narrow = xs[3] as Bin;
println(narrow.a.id, " ", narrow.tag);
let mm = narrow as Mul;
println(mm.scale);

// arguments, returns, fields, element stores, literals, options
def ident(x: Expr) -> Expr { x };
def pick(first: bool) -> Expr {
    if (first) { return s; };
    m
};
println(ident(s).tag, " ", eval(pick(true)), " ", eval(pick(false)));
type Box = { inner: Expr, n: long };
let bx: Box = { inner: s, n: 1 };
println(bx.inner.tag, " ", eval(bx.inner));
bx.inner = m;
println(bx.inner.tag, " ", eval(bx.inner));
xs[1] = s;
println(xs[1].tag, " ", eval(xs[1]));
let arr: [Expr] = [one, s, m];
foreach (x in arr) { println(x.tag); };
let o: Expr? = some(ident(s));
println(o!.tag);
e = m;
println(e.tag, " ", eval(e));

// printing: the fields in the type's order, whatever the layout
println(e);
println(s);
println(bins[0]);

// a shared field written through the union, read back through the union
let fresh: Expr = { e: one, id: 7, tag: "neg" };
fresh.id = 42;
println(fresh.id, " ", eval(fresh));

// record patterns read in place
match xs[2] {
    { tag: "neg" } n => println("neg ", n.id),
    _ => println("other")
};
def bin_ids(b: Bin) -> long {
    match b {
        Add { id } => id,
        Mul { id: i, scale } => i * scale
    }
};
println(bin_ids(bins[0]), " ", bin_ids(bins[1]));
