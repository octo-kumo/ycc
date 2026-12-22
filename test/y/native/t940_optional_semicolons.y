// A named declaration ends before the next statement. An anonymous
// function and an if-expression can still be called across a line break.
def plus(x: long) -> long { x + 2 }
def twice(x: long) -> long { x * 2 };
def choices() -> [long] {
    def answer() -> long { 42 }
    [answer(), 7]
}
def parenthesized() -> long {
    def base() -> long { 40 }
    (base() + 2)
};
def choose(flag: bool) -> long {
    return
        if (flag) { plus } // still waiting for else
        else { twice }
        (20)
        + 1;
}
def head(flag: bool) -> long {
    if (flag) { choices() }
    /* a comment is not a separator */ else { [9, 10] }
    [0]
}
def total(n: long) -> long {
    let sum = 0;
    while (sum < n) { sum++; }
    for i in 0..3 { sum += i; };
    for (let j = 0; j < 2; j++) { sum += j; }
    foreach (x in [3, 5]) { sum += x; }
    if (sum > 0) { sum += 1; } else { return 0; }
    sum
}
println(choices()[1]);
println(parenthesized());
println(choose(true));
println(choose(false));
println(head(true));
println(head(false));
println(total(2));
println(def (x: long) -> long { x + 1 }
    (41));
