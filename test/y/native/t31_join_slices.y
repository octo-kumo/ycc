// join over every element type, and open-ended slices
println(join([1, 2, 3], ","));
println(join([true, false], "-"));
println(join([1.5, 2.5], " "));
println(join(["a", "b"], "+"));

let empty: [long] = [];
println("[" + join(empty, ",") + "]");
println(join([7], ","));

let a = [1, 2, 3, 4, 5];
println(join(a[:], ","));
println(join(a[1:], ","));
println(join(a[:2], ","));
println(join(a[1:3], ","));
println(join(a[3:1], ","));
println(len(a[3:1]));

// slices are copies: writing through one does not touch the other
let b = a[0:3];
b[0] = 99;
println(join(a, ","));
println(join(b, ","));

// negative-ish and clamped bounds behave like the VM
println(join(a[0:99], ","));
