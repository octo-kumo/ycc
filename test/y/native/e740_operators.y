// expect-error: 33:14: error: operator '+' on Vec and Vec is already defined
// expect-error: 38:14: error: operator '-' needs an operand of a declared record, union, enum or distinct type, got [long] and [long]
// expect-error: 39:15: error: operator '-' needs an operand of a declared record, union, enum or distinct type, got long and long
// expect-error: 40:14: error: operator '<' must give a bool, got long
// expect-error: 34:14: error: '==' always compares what two values hold and cannot be defined
// expect-error: 35:14: error: define '<' instead: '>', '<=' and '>=' follow from it
// expect-error: 36:14: error: define '+' instead: '+=' follows from it
// expect-error: 37:14: error: operator '&&' cannot be defined
// expect-error: 41:14: error: write 'def (a: T) * (b: T)'
// expect-error: 42:5: error: '+' takes two operands
// expect-error: 43:5: error: write 'def -(a: T)' for one operand and 'def (a: T) - (b: T)' for two
// expect-error: 44:14: error: '~' takes one operand
// expect-error: 45:14: error: an operand is always there, so it has no default
// expect-error: 50:11: error: '+' is not defined on Vec and long; define it with 'def (a: Vec) + (b: long) { ... }'
// expect-error: 51:9: error: unary '-' is not defined on Vec; define it with 'def -(a: Vec) { ... }'
// expect-error: 52:11: error: operator '<' must give a bool, got long
// expect-error: 55:28: error: cannot assign to constant 'c' ('+=')
// expect-error: 56:26: error: '+' left operand: expected long, got Id; use 'as long' or 'to long'
// expect-error: 56:30: error: '+' right operand: expected long, got Id; use 'as long' or 'to long'
// expect-error: 56:35: error: cannot mix Id and long without an explicit conversion
// expect-error: 57:16: error: assignment to 's': expected { x: long }, got long
// expect-error: 58:11: error: '*' is not defined on Vec and Vec; define it with 'def (a: Vec) * (b: Vec) { ... }'
// expect-error: 58:18: error: '+' is not defined on Vec and long; define it with 'def (a: Vec) + (b: long) { ... }'
// expect-error: 58:25: error: '*' is not defined on Vec and long; define it with 'def (a: Vec) * (b: long) { ... }'
// expect-error: 58:32: error: operator '<' must give a bool, got long
// expect-error: 58:39: error: '-' is not defined on long and Vec; define it with 'def (a: long) - (b: Vec) { ... }'
// expect-error: 58:46: error: '&' is not defined on Vec and long; define it with 'def (a: Vec) & (b: long) { ... }'
// expect-error: 62:11: error: more than one operator '<<' fits Vec and Vec
type Vec = { x: long };
type Row = [long];
distinct type Id = long;
def (a: Vec) + (b: Vec) -> Vec { a }
def (a: Vec) + (b: Vec) -> Vec { b }
def (a: Vec) == (b: Vec) -> bool { true }
def (a: Vec) > (b: Vec) -> bool { true }
def (a: Vec) += (b: Vec) -> Vec { a }
def (a: Vec) && (b: Vec) -> bool { true }
def (a: Row) - (b: Row) -> Row { a }
def (a: long) - (b: long) -> long { a }
def (a: Vec) < (b: Vec) -> long { 1 }
def (a: Vec) * (b: Vec, c: Vec) -> Vec { a }
def +(a: Vec) -> Vec { a }
def -(a: Vec, b: Vec) -> Vec { a }
def (a: Vec) ~ (b: Vec) -> Vec { a }
def (a: Vec) / (k: long = 3) -> Vec { a }
def (a: Vec) % (k: long | str) -> Vec { a }
def (a: Vec) % (k: long) -> Vec { a }
let v: Vec = { x: 1 };
println(v - v);
println(v + 1);
println(-v);
println(v < v);
println(v % 1, v % "s");
v -= v;
const c: Vec = { x: 1 }; c += v;
let i = 3 as Id; println(i + i, i + 1);
let s = v + v; s = 3;
println(v * v, v + 1, v * 2, v < v, 3 - v, v & 1);
type Either = Vec | long;
def (a: Vec) << (k: Either) -> Vec { a }
def (a: Either) << (k: Vec) -> Vec { k }
println(v << v);
