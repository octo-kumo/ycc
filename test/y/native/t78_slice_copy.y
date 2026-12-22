let xs = [1, 2, 3];
let copy = xs[:];
copy[0] = 9;
println(xs);
println(copy);
println(xs[-5:99]);
println(xs[5:1]);

let fixed: [long; 3] = [4, 5, 6];
println(fixed[1:]);
