// An index valid for the source can be past the end of a filtered copy.
let xs: [long; 3] = [1, 2, 3];
let ys = xs.filter(x => x < 2);
println(ys[1])
