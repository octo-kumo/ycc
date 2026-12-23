// expect-error: 'iter()' on { n: long } must take no extra arguments
type BadIterArg = { n: long };
def (b: BadIterArg) iter(k: long) -> long { k }
let x: BadIterArg = { n: 1 };
for v in x { println(v); }
