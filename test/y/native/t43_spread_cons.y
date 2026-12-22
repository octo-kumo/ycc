// Record spread is a STATIC shape union: first appearance keeps the
// position, later entries win the value. Cons (x :: a) prepends exactly
// ONE element -- even an array-typed one -- and chains to the right.

// spread overlaps
let base = { x: 1, y: 2 };
println({ a: 0, ...base });
println({ ...base, ...{ y: 9, z: 3 } });
println({ ...base, y: 100 });
println({ x: 7, ...base, x: 8 }); // expect-warning: duplicate field 'x' in a record literal; the last one wins
let copy = { ...base };
println(copy.x + copy.y);

// spread of a computed record
def make() { { p: 1, q: 2 } };
println({ ...make(), r: 3 });

// cons: exactly one element
println(0 :: [1, 2, 3]);
println(1 :: 2 :: [3]);
println([8] :: [[9]]);
let a = [2, 3];
println(1 :: a);
println(len(a));

// + splices the two sides' elements; :: takes one element whole
println([8] + [9]);
println([8] :: [[9]]);

// options round trip
let o: long? = some(5);
println(o);
let n: long? = none;
println(n);
println(unwrap(o));
println(is_some(n));
