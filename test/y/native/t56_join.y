// join: the asm byte mover (y_str_join) -- empty array, empty sep and
// elements, word-boundary lengths, a 1000-element join, joins of joins,
// and the converted (long/bool) path.
def show(s: str) -> long {
    println("[" + s + "] " + len(s) as str);
    0
};

let e: [str] = [];
show(join(e, ","));
show(join(e, ""));
show(join(["a"], ","));
show(join(["", ""], ","));
show(join(["", "", ""], ""));
show(join(["abc", "", "defghijkl"], "--"));
show(join(["x", "y", "z"], ""));
show(join(["1234567", "12345678", "123456789"], "|"));

let big: [str] = [];
let i = 0;
while (i < 1000) {
    big += "item" + i as str;
    i = i + 1;
};
let j = join(big, ", ");
println(len(j));
println(j[:40]);
println(j[len(j) - 30:]);

let words = split("the quick brown fox jumps over the lazy dog", " ");
show(join(words, "_"));
show(join([join(["a", "b"], "+"), join(["c", "d"], "-")], " = "));
show(join([1, 22, 333], ", "));
show(join([true, false], "/"));
let sep = "<" + "sep" + ">";
show(join(["p", "q", "r", "s"], sep));
