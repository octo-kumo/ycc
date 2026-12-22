// Array operator semantics. `+` always makes a NEW array (the operands
// are untouched), `+=` and `*=` mutate IN PLACE (every alias sees the
// change), `=` aliases. Arrays are homogeneous: the element types must
// match.

let p = [1, 2];
let q = [3, 4];

// arr + arr2 -> a new third array
let r = p + q;
println(len(r));
println(r[0]);
println(r[3]);
println(len(p));
println(len(q));

// arr + elem / elem + arr -> new arrays with one element added
let e1 = p + 9;
println(len(e1));
println(e1[2]);
let e2 = 8 + p;
println(e2[0]);
println(e2[2]);

// arr = arr2 aliases: one array, two names
let m1 = [1, 2];
let m2 = m1;
m1 += 3;
println(len(m2));
println(m2[2]);

// arr += elem -> in-place push
p += 5;
println(len(p));
println(p[2]);

// arr += arr2 -> in-place append of arr2's elements
p += q;
println(len(p));
println(p[4]);
println(len(q));

// a += a appends a snapshot of its own elements
let s2 = [1, 2];
s2 += s2;
println(len(s2));
println(s2[2]);
println(s2[3]);

// arr *= elem -> in-place prepend of one item
p *= 0;
println(len(p));
println(p[0]);
println(p[1]);

// nested arrays: the element type is the inner array
let grid = [[1, 2], [3, 4]];
grid[0] += 10;
println(len(grid[0]));
println(grid[0][2]);
grid[0] *= 0;
println(grid[0][0]);
println(len(grid[0]));

// an array VALUE under += appends its elements — so `rows += [[3]]`
// appends the single row [3]
let rows = [[1], [2]];
rows += [[3]];
println(len(rows));
println(rows[2][0]);
rows *= [0];
println(len(rows));
println(rows[0][0]);
println(rows[1][0]);
