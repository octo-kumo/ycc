// expect-error: must return an option
type Bad = { n: long };
type BadIt = { i: long };
def (b: Bad) iter() -> BadIt { { i: 0 } }
def (it: BadIt) next() -> long { it.i }
let b: Bad = { n: 1 };
for x in b { println(x); }
