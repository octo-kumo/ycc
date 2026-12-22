// `+` on an array of arrays: [[T]] + [T] appends the [T] as one element,
// [T] + [[T]] prepends it; [[T]] + [[T]] concatenates. `+=` on a [[T]]
// pushes a [T] whole and appends the elements of a [[T]].
let aa: [[long]] = [[1, 2], [3, 4], [5, 6]];
let b = aa + [13, 14];
println(b);
println(aa);
let c = [13, 14] + aa;
println(c);
aa += [7, 8];
println(aa);
let d = aa + [[9]];
println(d);
let e = [1, 2] + [3];
println(e);
let f = [1, 2] + 3;
println(f);
let g = 0 + [1, 2];
println(g);
let ss: [str] = ["x"];
ss += "y";
ss += ["z", "w"];
println(ss);
let rr: [[str]] = [];
rr += ["a", "b"];
rr += [["c"], ["d"]];
println(rr);