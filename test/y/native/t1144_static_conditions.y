// Statically selected native branches still evaluate the observable left
// edge of a short-circuit and still take tail-call and cleanup paths.
let n = 0
def advance() -> bool { n++; true }
def never() -> bool { println("unreachable literal fixture"); false }
def choose(left: bool) -> long {
    if "yes" == "\x79es" && !("" != "") {
        if left && (false || advance()) { 3 } else { 4 }
    } else { 9 }
}
def count(i: long) -> long {
    if target.os == "not-a-target" { 0 }
    else if i == 0 { n } else { self(i - 1) }
}
let x = "ab\x00" == "ab\x00" ? 11 : 2
if "a" == "b" && never() { println("bad arm") }
if "left" != "right" || never() { n++ }
if advance() && false { n++ }
while false { never(); }
let a = choose(true)
let b = choose(false)
println(x, " ", a, " ", b, " ", count(100))
