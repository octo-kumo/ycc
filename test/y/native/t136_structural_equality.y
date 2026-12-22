// == and != look inside options and nested arrays. Two options are equal
// when both are none, or both are some with equal payloads, each payload
// compared with its own ==. An array whose elements are arrays or options
// compares length, then each pair of elements the same way, at any depth.
// Records and maps stay identities, wherever they appear.

let n: long? = none;
let n2: long? = none;
let s1 = some(1);

// options
println(some(1) == some(1));
println(some(1) == some(2));
println(some(1) != some(1));
println(some(1) != some(2));
println(s1 == s1);
println(n == some(1));
println(some(1) == n);
println(n == n2);
println(n != n2);
println(s1 != n);
println(n == none);
println(none == n);
println(s1 == none);

// the payload's own ==
println(some("ab") == some("a" + "b"));
println(some("a") == some("b"));
println(some([1, 2]) == some([1, 2]));
println(some([1, 2]) == some([1, 2, 3]));
println(some(some(1)) == some(some(1)));
println(some(some(1)) == some(some(2)));
let one = 1.0;
let nz = 0.0 * -one;  // a negative zero: 0.0 == nz, as numbers
println(some(0.0) == some(nz));
println(some(1.5) != some(2.5));
let b1: byte = 65;
let b2: byte = 66;
println(some(b1) == some(b1));
println(some(b1) == some(b2));
println(some(true) == some(true));

// records are identities, inside an option too
let r = {x: 1};
println({x: 1} == {x: 1});
println(some(r) == some(r));
println(some({x: 1}) == some({x: 1}));
println([r] == [r]);
println([{x: 1}] == [{x: 1}]);

// nested arrays
println([[1, 2]] == [[1, 2]]);
println([[1, 2]] == [[1, 3]]);
println([[1], [2]] == [[1]]);
println([[1, 2]] != [[1, 2]]);
println([["a", "b"], ["c"]] == [["a", "b"], ["c"]]);
println([["a"]] == [["b"]]);
let bs: [[byte]] = [bytes("hi")];
println(bs == [bytes("hi")]);
println(bs == [bytes("ho")]);
println([[[1], [2, 3]]] == [[[1], [2, 3]]]);
println([[[1], [2, 3]]] == [[[1], [2, 4]]]);
let e: [[long]] = [];
println(e == []);
println([[1]] == e);
println([[]] == e);

// float elements compare as numbers, not as bit patterns
println([0.0] == [nz]);
println([[1.5, 0.0]] == [[1.5, nz]]);
println([0.5] == [1.5]);

// arrays of options
println([some(1), n] == [some(1), n]);
println([n] == [some(1)]);
println([[some("x")]] == [[some("x")]]);
println([[some("x")]] == [[some("y")]]);
println([some([1])] == [some([1])]);

// map reads are options too
let m: {str => long} = {};
m["a"] = 1;
m["b"] = 1;
println(m["a"] == some(1));
println(m["a"] == m["b"]);
println(m["a"] == m["zz"]);
println(m["zz"] == m["yy"]);
println(m["zz"] == none);

// each side runs once, left then right
let trace: [str] = [];
def lo(s: str, v: long?) -> long? { trace += s; v };
def la(s: str, v: [[long]]) -> [[long]] { trace += s; v };
println(lo("l", some(5)) == lo("r", some(5)));
println(la("L", [[1]]) != la("R", [[2]]));
println(trace);

// a long walk ends on its last pair
let big: [[long]] = [];
for i in 0..1000 { big += [[i, i + 1]]; };
let big2: [[long]] = [];
for i in 0..1000 { big2 += [[i, i + 1]]; };
println(big == big2);
big2[999] = [999, 0];
println(big == big2);
