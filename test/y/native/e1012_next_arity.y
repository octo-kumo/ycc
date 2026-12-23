// expect-error: 'next()' on { i: long } must take no extra arguments
type BadNextIt = { i: long };
def (it: BadNextIt) next(k: long) -> long? { some(k) }
type HasBadNext = { n: long };
def (h: HasBadNext) iter() -> BadNextIt { { i: 0 } }
let x: HasBadNext = { n: 1 };
for v in x { println(v); }
