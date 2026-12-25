// expect-error: cannot modify through readonly view
let mat: [[long]] = [[1]];
let rmat: readonly [[long]] = mat;
rmat[0][0] = 2;
println(mat[0][0]);
