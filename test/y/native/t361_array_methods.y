// Array methods: mutation (pop/shift/remove/push/unshift/insert), iteration
// with arrow closures (foreach/map/filter/all/some/find), reduce, flat,
// index, sort/sorted.
def main() -> long {
    let a = [1, 2, 3, 4];
    println(a);
    println(a.pop()!);
    println(a);
    println(a.shift()!);
    println(a);
    println(a.remove(0));
    println(a);
    println(a.remove(0, 1));
    println(a);
    a.push(8); a.push(9);
    a.unshift(7);
    println(a);
    a.insert(1, 100);
    println(a);
    let m = a.map((e) => e + 1);
    println(m);
    let f = a.filter((e) => e > 7);
    println(f);
    println(a.all((e) => e > 0));
    println(a.some((e) => e == 100));
    println(a.index(8));
    println(a.index(123));
    println(a.reduce((acc, v) => acc + v, 0));
    println([[1, 2], [3], [4, 5]].flat());
    if let some(x) = a.find((e) => e == 8) { println(x); } else { println(0); };
    if let some(y) = a.find((e) => e == 123) { println(y); } else { println(-1); };
    let sorted = [3, 1, 4, 2].sorted((x, y) => x - y);
    println(sorted);
    a.sort((x, y) => y - x);
    println(a);
    0
};

exit(main());
