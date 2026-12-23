// Collection hooks: `len(v)`, `x in v`, `for x in v`, `for k, v in m`.
type Counter = { n: long };
type CounterIter = { cur: long, stop: long };
def new Counter(n: long) { { n: n } }
def (c: Counter) len() -> long { c.n }
def (c: Counter) has(x: long) -> bool { x >= 0 && x < c.n }
def (c: Counter) iter() -> CounterIter { { cur: 0, stop: c.n } }
def (it: CounterIter) next() -> long? {
    if (it.cur >= it.stop) { return none; };
    let v = it.cur;
    it.cur = it.cur + 1;
    some(v)
}

type PairBag = { ks: [str], vs: [long] };
type PairIter = { bag: PairBag, i: long };
def (b: PairBag) iter() -> PairIter { { bag: b, i: 0 } }
def (it: PairIter) next() -> (str, long)? {
    if (it.i >= len(it.bag.ks)) { return none; };
    let p = (it.bag.ks[it.i], it.bag.vs[it.i]);
    it.i = it.i + 1;
    some(p)
}

let c = new Counter(4);
println(len(c), " ", 2 in c, " ", 5 in c);
let s = 0;
for x in c {
    if (x == 1) { continue; };
    s += x;
}
println(s);

let b: PairBag = { ks: ["x", "y", "z"], vs: [10, 20, 30] };
let total = 0;
for k, v in b {
    if (k == "y") { break; };
    total += v;
}
println(total);
