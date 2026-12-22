// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation
// A function called through a name may be given any array, literals included:
// nothing it takes out of one is freed.
let fill = (xs: [str]) => { for i in 0..2 { xs[0] = i as str } };
let names = ["x"];
fill(names);
println(names);
