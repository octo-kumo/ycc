// expect-error: escapes
let out: long? = none;
region {
    let xs = [1, 2, 3];
    out = xs.pop();
};
println(out);
