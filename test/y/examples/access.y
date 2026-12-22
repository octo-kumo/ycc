const map = {
    a: 1,
    b: def(a: long, b: long) {a+b}
};
println(map);
println("map.a = "+map.a);
println("map.b(1,2) = "+ ((map.b)(1,2)) + 1);
