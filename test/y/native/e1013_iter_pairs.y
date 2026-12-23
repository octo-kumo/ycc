// expect-error: 'for k, v in' needs 'next()' to return a 2-tuple '(K, V)?', got long?
type NumIt = { i: long };
def (it: NumIt) next() -> long? { none }
type HasNumIt = { n: long };
def (h: HasNumIt) iter() -> NumIt { { i: 0 } }
let x: HasNumIt = { n: 1 };
for k, v in x { println(k, v); }
