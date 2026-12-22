// c ? a : b is `if (c) { a } else { b }`; a block whose last statement
// ends in `;` is void; print takes several arguments.
let a = true;
let b = a ? 1 : 3;
println(b);
println(!a ? "yes" : "no");
// right-associative, lowest precedence
let n = 7;
println(n < 5 ? "small" : n < 10 ? "medium" : "large");
println(n > 1 && n < 9 ? n * 2 : 0);

def printa() {
    println("a = ", a);
}

// void arms are fine as a statement
a ? printa() : none;
!a ? printa() : ();

// `{ 1 }` is 1, `{ 1; }` is void
def one() { 1 }
def nothing() { 1; }
println(one());
nothing();
println(typeof(one));
println(typeof(nothing));

// a trailing `return x;` keeps the value
def pick(x: long) -> long {
    if (x > 0) { return 1; } else { return 2; };
}
println(pick(5), " ", pick(-5));

// a record, an array and a bool in one line
println("r=", {x: 1}, " a=", [1, 2], " t=", true);

// An arm may itself be an array literal. The space matters: `x?[` with no
// space is the option-propagation operator with its dot left out, and is
// rejected as such (e163).
let rows = a ? [1, 2] : [3];
println(len(rows), " ", rows[1]);
let mixed = !a ? [9] : [8, 8];
println(len(mixed), " ", mixed[1]);
