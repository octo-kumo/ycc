// expect-error: allocates
// expect-error: allocates
// expect-error: allocates
// expect-error: allocates
def f1(xs: [long]) noalloc -> long? { xs.pop() }
def f2(xs: [long]) noalloc -> bigint { xs.reduce((a: bigint, x: long) => a + x, 0n) }
def f3(m: {str => long}) noalloc -> void { m.put("a", 1); }
def f4(xs: [long]) noalloc -> [long] { xs.sorted((a, b) => a - b) }
