// A record that holds a recursive type is told apart in a union however the
// type was reached.
type Ex = { v: long } | { e: Ex };
type V = { value: Ex };
type Out = { value: Ex } | { error: long };
def g(n: long) -> Out { if n > 0 { return { error: 1 } } let x: Ex = { v: 1 }; let decoded = { value: x }; decoded }
match g(0) { V => println("is"), _ => println("is not") }
type Ed = { v: long } | { k: [Ed] };
def g2(n: long) -> { value: Ed } | { error: long } { if n > 0 { return { error: 1 } } let x: Ed = { k: [{ v: 1 }] }; let decoded = { value: x }; decoded }
match g2(0) { { value: { v } } => println(v), { value: { k } } => println(len(k)), { error } => println(error) }
def g1(n: long) -> Out { if n > 0 { return { error: 1 } } let x: Ex = { v: 1 }; let decoded: V = { value: x }; decoded }
match g1(0) { V => println("is"), _ => println("is not") }
