// Map reads and the box cache. A read m[k] is V?, an option is a heap
// box, and a map caches the box of each entry: the first read after a
// write boxes the value, later reads share that box, and a write clears
// it (a reader still holding the old box keeps the old value). m[k]!,
// unwrap(m[k]), is_some(m[k]) and m[k] ==/!= none take or test the value
// without a box at all.

// a read is a snapshot of the entry: a later write never changes it
let m = {"a": 1, "b": 2};
let o = m["a"];
m["a"] = 5;
println(o!);
println(m["a"]!);
let o2 = m["a"];
let o3 = m["a"];
println(o2! + o3!);
m["a"] = 7;
println(o2!);
println(m["a"]);
println(m);
// ... through an alias too
let al = m;
let held = m["b"];
al["b"] = 20;
println(held!);
println(m["b"]!);

// every boxless form, on a hit and on a miss
println(is_some(m["a"]));
println(is_some(m["zz"]));
println(m["a"] == none);
println(m["zz"] == none);
println(m["a"] != none);
println(m["zz"] != none);
println(none == m["zz"]);
println(none != m["a"]);
println(unwrap(m["a"]));

// the map and the key run exactly once in every form
let calls = 0;
def key(s: str) -> str { calls = calls + 1; s };
def mp(t: {str => long}) -> {str => long} { calls = calls + 10; t };
println(mp(m)[key("a")]!);
println(is_some(mp(m)[key("b")]));
println(mp(m)[key("q")] == none);
println(none != mp(m)[key("q")]);
println(unwrap(mp(m)[key("b")]));
let e = mp(m)[key("a")];
println(e!);
println(calls);

// option values: the entry holds an option, so m[k]! is one
let mo: {str => long?} = {};
mo["x"] = some(3);
mo["y"] = none;
println(mo["x"]!!);
println(mo["y"] == none);
println(mo["y"]! == none);
println(is_some(mo["y"]));
println(mo["z"] == none);

// the cache in numbers: heap_used() deltas over 1000 iterations
let acc = 0;
let h = heap_used();
for k in 0..1000 { acc = acc + m["a"]! + unwrap(m["b"]); };
println(heap_used() - h);
h = heap_used();
for k in 0..1000 {
    if (is_some(m["a"]) && m["zz"] == none && m["b"] != none) { acc = acc + 1; };
};
println(heap_used() - h);
// a read that escapes boxes once; every later read shares the box
h = heap_used();
for k in 0..1000 { let q = m["a"]; acc = acc + q!; };
println(heap_used() - h <= 16);
// a write clears the box, so the next escaping read makes a new one
h = heap_used();
for k in 0..1000 { m["a"] = k; let q = m["a"]; acc = acc + q!; };
println(heap_used() - h <= 16 * 1000);
// the counting idiom allocates nothing once the keys exist
let words = ["x", "y", "x", "z", "x"];
let counts: {str => long} = {};
foreach (w in words) { counts[w] = 0; };
h = heap_used();
for k in 0..200 {
    foreach (w in words) {
        if (counts[w] == none) { counts[w] = 1; } else { counts[w] = counts[w]! + 1; };
    };
};
println(heap_used() - h);
println(counts);
println(acc);

// an array value is one entry, an empty one too
let am: {str => [long]} = {};
am["x"] = [1, 2];
am["y"] = [];
am["z"] = [3];
println(am);
println(len(am));
println(len(am["y"]!));
let nm: {str => [[long]]} = {};
nm["a"] = [[]];
nm["b"] = [];
println(nm);
println(len(nm["a"]!));

// the value runs before the scan, so a key it adds is found, not doubled
let w: {str => long} = {};
def side() -> long { w["k"] = 7; 8 };
w["k"] = side();
println(w);

// unwrapping a miss traps like unwrap(none)
println(m["nope"]!);
println("unreachable");
