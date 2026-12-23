// expect-error: 9:1: error: 'if' condition: [long] is true even when it is empty; test '.length'
// expect-error: 10:3: error: '&&' left operand: { a: long } is always true
// expect-error: 11:1: error: unary '!': long | str has no empty value to test; match it first
// expect-error: 12:6: error: '||' right operand: expected bool, got void
// expect-error: 13:1: error: 'while' condition: () -> void is always true
type Label = long | str;
type R = { a: long };
let xs = [1]; let r: R = { a: 1 }; let u: Label = 1; def v() -> void {}
if xs { }
r && true;
!u;
true || v();
while v { }
// expect-error: 16:9: error: unary '!': *long is not a condition; compare 'ptr_addr' of it
let n = 1; let p = &n;
println(!p);
// expect-error: 18:28: error: 'for' condition: {str => long} is true even when it is empty; test '.length'
let m: {str => long} = {}; for (; m; ) { }
// expect-error: 21:1: error: let 'name': expected str, got bool
let who: str? = none;
let name: str = who || 5;
// expect-error: 23:1: error: let 'plain': expected str, got bool
let plain: str = "" || 5;
