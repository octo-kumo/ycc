let r = {n: 1};
let alias = r;
let copy = {n: r.n};
println(r == alias);
println(r == copy);
alias.n = 2;
println(r.n);

let m = {"k": 1};
let m_alias = m;
let m_copy = {"k": 1};
println(m == m_alias);
println(m == m_copy);

let a = [1, 2];
let equal = [1, 2];
println(a == equal);
let maybe: [long]? = some(a);
maybe![0] = 9;
println(a[0]);

let s = "a";
let s_alias = s;
s += "b";
println(s_alias);
println(s);
