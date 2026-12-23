// expect-error: iterator type { i: long } from 'iter()' must define 'next() -> T?'
type NoNextIt = { i: long };
type HasIt = { n: long };
def (h: HasIt) iter() -> NoNextIt { { i: 0 } }
let x: HasIt = { n: 1 };
for v in x { println(v); }
