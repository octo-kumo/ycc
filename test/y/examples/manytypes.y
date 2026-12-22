def add(a: long, b: long) {
    a + b
};
const map = {
    key: "value"
};
const arr = [1, 2, 3];
add(10, 20);
42 as str + "yooo";
"yooo" + 42 as str;
const minus = def(a: long, b: long) {
    a - b
};
println("big calc = " + minus(30, add(10, minus(add(2000 * 2, 2 * 1 * 5 - 2 - (2 - 4)), 1))));
def fancy_func(other: [long] -> str) {
    other([123, 456]);
};
println("yooo" + 42 as str);
println(3.14159265);
def fancy_func(other: (long, long -> str) -> str, snd: long) {
    other(123, def(a: long) {
        a as str
    });
};
let selected: ((long, (long) -> str) -> str, long) -> void = fancy_func;
println(typeof(selected));
println(selected);
