// Maps {K => V}: dynamic keys, one value type, reads always optional.
let m = {"a": 1, "b": 2};
println(m);
println(len(m));
println(m["a"]);
println(m["zz"]);
println(m["zz"] == none);

// set: overwrite keeps the position, a new key appends
m["a"] = 10;
m["c"] = 3;
println(m);
println(len(m));
println(m["a"]! + m["c"]!);

// duplicate literal keys: last value wins, first position stays
let d = {"x": 1, "y": 2, "x": 3}; // expect-warning: duplicate key 'x' in a map literal; the last one wins
println(d);

// keys built at run time compare by content
let k = "b" + "";
println(m[k]!);

// maps are references: an alias sees the write
let alias = m;
alias["d"] = 4;
println(m["d"]!);

// an empty map needs its type from an annotation
let e: {str => str} = {};
println(e);
e["hi"] = "there";
println(e["hi"]!);
println(e as str);

// other hashable key types
let n: {long => str} = {};
n[3] = "three";
n[3] = "THREE";
n[7] = "seven";
println(n);
println(n[3]!);

// maps cross function boundaries (by reference)
def bump(t: {str => long}, key: str) -> long {
    let cur = t[key];
    if (cur == none) { t[key] = 1; 1 } else { t[key] = cur! + 1; cur! + 1 }
};
let counts: {str => long} = {};
bump(counts, "w");
bump(counts, "w");
bump(counts, "v");
println(counts);

// function values are map values too
def twice(x: long) -> long { x * 2 };
def thrice(x: long) -> long { x * 3 };
let ops = {"two": twice, "three": thrice};
println(ops["three"]!(5));// keys(m): the keys in insertion order, a copy (growing it leaves m alone)
let ages: {str => long} = {};
ages["bo"] = 31;
ages["al"] = 42;
ages["bo"] = 32;
let ks = keys(ages);
foreach (k in ks) { println(k, " ", ages[k]!); };
ks += "zed";
println(len(ks), " ", len(ages), " ", len(keys({"x": true})));
let byk: {long => str} = {};
byk[7] = "seven";
byk[3] = "three";
println(keys(byk));
