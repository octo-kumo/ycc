println(0 && 5);
println(2 && 3);
println(0 || -1);
println(0 || 0);

let target = 1;
target = 7;
println(target);

let calls = 0;
def left() -> long { calls = calls + 1; println("L"); 1 };
def right() -> long { calls = calls + 1; println("R"); 2 };
let sum = left() + right();
println(sum);
println(calls);
