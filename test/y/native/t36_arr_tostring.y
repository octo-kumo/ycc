// `as str` of arrays, matching the VM's format exactly
print([1, 2, 3] as str);
print(["a", "b"] as str);
print([true, false] as str);
print([1.5, 2.5] as str);
print([[1, 2], [3]] as str);
print([42] as str);

let e: [long] = [];
print(e as str);

// slices stringify like any other array (examples/array.y relies on this)
let arr = [1, 2, 3, 4, 5];
print("arr[:] = " + arr[:] as str);
print("arr[1:] = " + arr[1:] as str);
print("arr[:2] = " + arr[:2] as str);
print("arr[1:3] = " + arr[1:3] as str);
print("arr[3:1] = " + arr[3:1] as str);

// nested in a bigger string, and through a function boundary
def show(a: [long]) -> str { "<" + a as str + ">" };
print(show(arr));
print("x=" + [9, 8] as str + "!");
