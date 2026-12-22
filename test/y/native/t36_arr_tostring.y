// `as str` of arrays, matching the VM's format exactly
println([1, 2, 3] as str);
println(["a", "b"] as str);
println([true, false] as str);
println([1.5, 2.5] as str);
println([[1, 2], [3]] as str);
println([42] as str);

let e: [long] = [];
println(e as str);

// slices stringify like any other array (examples/array.y relies on this)
let arr = [1, 2, 3, 4, 5];
println("arr[:] = " + arr[:] as str);
println("arr[1:] = " + arr[1:] as str);
println("arr[:2] = " + arr[:2] as str);
println("arr[1:3] = " + arr[1:3] as str);
println("arr[3:1] = " + arr[3:1] as str);

// nested in a bigger string, and through a function boundary
def show(a: [long]) -> str { "<" + a as str + ">" };
println(show(arr));
println("x=" + [9, 8] as str + "!");
