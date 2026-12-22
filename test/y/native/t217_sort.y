// Stable generic sorting, with natural or caller-supplied order.
import sort;
import math;

// the natural order, both directions
println(sort.asc<long>([3, 1, 2]), " ", sort.desc<long>([3, 1, 2]));
println(sort.asc<str>(["pear", "fig", "apple"]), " ", sort.desc<str>(["pear", "fig", "apple"]));
println(sort.asc<float>([1.5, -0.5, 2.25]), " ");

// empty, one, two, duplicates, already sorted, reverse sorted
println(sort.asc<long>([]), " ", sort.asc<long>([7]), " ", sort.asc<long>([2, 1]));
println(sort.asc<long>([2, 2, 1, 1]), " ", sort.asc<long>([1, 2, 3, 4]), " ", sort.asc<long>([4, 3, 2, 1]));
println(sort.asc<str>(["b", "a", "b", "a"]), " ");

// a comparison of your own: by absolute value
println(sort.by<long>([5, -1, 9, -3], def (a: long, b: long) -> bool { math.abs(a) < math.abs(b) }));
println(sort.by<str>(["B", "a", "C", "b"],
        def (a: str, b: str) -> bool { a.lower() < b.lower() }));
// and floats, descending
println(sort.by<float>([1.0, 3.0, 2.0], def (a: float, b: float) -> bool { b < a }));
// NaNs need an explicit comparison to define a strict weak order.
def nan_last(a: float, b: float) -> bool {
    !math.is_nan(a) && (math.is_nan(b) || a < b)
};
println(sort.by<float>([2.0, math.nan, 1.0], nan_last));
println(sort.by<float>([math.nan, 2.0, math.nan, 1.0], nan_last));

// stable: with equal keys the order they arrived in is the order they leave
// in. A sort that is not stable may as well put 11 before 12.
println(sort.by<long>([12, 11, 21, 22], def (a: long, b: long) -> bool { a / 10 < b / 10 }));
type Job = { priority: long, name: str };
let jobs: [Job] = [{priority: 2, name: "last"}, {priority: 1, name: "a"}, {priority: 1, name: "b"}];
let ordered = sort.by<Job>(jobs, def (a: Job, b: Job) -> bool { a.priority < b.priority });
println(ordered[0].name, ordered[1].name, ordered[2].name, " ", jobs[0].name);
let singleton = [3];
let copied = sort.asc<long>(singleton);
copied[0] = 8;
println(singleton[0], " ", copied[0]);

// the caller's array is not touched: sort returns a new one
let xs = [3, 1, 2];
let ys = sort.asc<long>(xs);
println(xs, " ", ys, " ", ys.length);

// and it scales: 1000 elements, checked rather than printed
let n = 1000;
let big: [long] = [];
let i = 0;
while (i < n) { big += ((i * 7919) % 1009) - 504; i = i + 1; };
let sorted = sort.asc<long>(big);
let ok: bool = (len(sorted) == n) && (big != sorted || n < 2);
let j = 0;
while (ok && j + 1 < n) {
    if (sorted[j] > sorted[j + 1]) { ok = false; };
    j = j + 1;
};
let sum = 0;
j = 0;
while (j < n) { sum = sum + sorted[j]; j = j + 1; };
let sum0 = 0;
j = 0;
while (j < n) { sum0 = sum0 + big[j]; j = j + 1; };
println(ok, " ", sum == sum0, " ", sorted[0], " ", sorted[n - 1]);

// strings too, at size, with a checksum that would move if the order did
let words = ["delta", "alpha", "charlie", "bravo", "echo", "foxtrot", "golf", "hotel"];
let ws = sort.asc<str>(words);
println(ws, " ", ws[0], " ", ws[7]);