// flags: --gc=never
// memory-kb: 65536
// A variable a closure uses lives in a cell of its own, made again each round.
let t = 0;
// The cell is all this loop allocates. Nobody counted it: the loop passed the
// check, got no region and ran out of memory.
for i in 0..6000000 { let f = () => i + 1; t += f() }
println(t);
def apply(f: () -> long) -> long { f() }
for i in 0..1000000 { let k = i % 7; t += apply(() => k + i) }
println(t);
def each(k: long) -> long { let f = () => k; f() }
for i in 0..1000000 { t += each(i % 3) }
println(t);
for s in ["a", "bc"] { let f = () => s.length; t += f() }
println(t);
