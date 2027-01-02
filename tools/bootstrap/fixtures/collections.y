let xs = [3, 1, 2];
let alias = xs;
let calls = 0;
println(xs.map((x, i) => x + i));
println(xs.map(() => "fixed"));
println(xs.filter((x, i) => i != 1));
println(xs.all((x) => { calls++; x < 3 }));
println(calls);
let empty: [long] = [];
println(empty.peek() ?? -1, xs.peek()!, len(xs));
println(empty.all(() => false), empty.some(() => true));
println(empty.map((x) => x + 1));
println(empty.filter((x) => true));
println(xs.sorted((a, b) => a < b ? -1 : a > b ? 1 : 0));
println(xs);
xs.sort((a, b) => a > b ? -1 : a < b ? 1 : 0);
println(alias);
println(["bb", "a", "bb", "ccc"].sorted((a, b) => a < b ? -1 : a > b ? 1 : 0));
let growing = [1];
growing.foreach((x, i) => { if (i == 0) { growing += 2; }; });
println(growing);

def discard(f: (long) -> void) -> void { f(7); };
discard((n: long) => { println(n); n + 1 });
discard((n: long) => { });

let text = "aaaaa";
println(text.count("aa"), text.replace("aa", "b"));
println(text.count(""), text.replace("", "z"));
println("a\nb\n".count("\n"), "abcabc".replace("abc", "x"));
println(text.count("z"), text.replace("a", ""));

let groups: {str => [str]} = {};
println("choice" in groups);
groups["choice"] = ["first"];
println("choice" in groups, "missing" in groups);
groups["0"] = ["second"];
groups["choice"] = ["updated"];
for key in groups { println(key, groups[key]!) }
let snapshot = keys(groups);
groups["later"] = [];
println(snapshot, keys(groups));
let counts: {long => long} = {};
counts[42] = 0;
println(42 in counts, 0 in counts);
counts[-7] = 5;
for key in counts { println(key + 1, counts[key]!) }
println(keys(counts));
let flags: {bool => long} = {};
flags[false] = 3;
flags[true] = 4;
for key in flags { println(!key, flags[key]!) }
let weights: {float => long} = {};
weights[1.25] = 8;
for key in weights { println(key * 2.0, weights[key]!) }
let words = [10, 20, 30, 40]
let before = words
let span = words.remove(1, 2)
println(span[0], span[1], before[1], len(words), len(words.remove(len(words), 0)))
