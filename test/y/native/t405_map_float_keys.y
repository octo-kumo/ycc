// A float-keyed map has the hash index too (past 8 entries), with 0.0 and -0.0 one
// key and a NaN key never found again (every insert of one is a new entry).
let m: { float => long } = {};
for i in 0..2000 { m[(i to float)! * 0.5] = i; };
println(len(m));
println(m[0.0]); println(m[1.5]); println(m[999.5]); println(m[1000.0]);
println(m[0.25] == none);
m[1.5] = 7;
println(m[1.5]); println(len(m));
let z = 0.0 - 0.0;
println(m[z]);
m[z] = 11;
println(m[0.0]); println(len(m));
let nan = 0.0 / 0.0;
m[nan] = 5;
println(len(m));
println(m[nan] == none);
m[nan] = 6;
println(len(m));
let s = 0;
for i in 0..2000 { s += m[(i to float)! * 0.5]!; };
println(s);
let small: { float => str } = {};
small[1.5] = "a"; small[2.5] = "b";
println(small[1.5]); println(small[2.5]); println(small[3.5] == none);
