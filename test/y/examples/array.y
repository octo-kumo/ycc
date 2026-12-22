const arr = [1, 2, 3, 4, 5];
println("arr[2] = " + arr[2]);
// `as str` is explicit: `+` would treat the array as the winning operand
// and CONCATENATE it (prepending the string), not stringify it.
println("arr[:] = " + arr[:] as str);
println("arr[1:] = " + arr[1:] as str);
println("arr[:2] = " + arr[:2] as str);
println("arr[1:3] = " + arr[1:3] as str);
println("arr[3:1] = " + arr[3:1] as str);
