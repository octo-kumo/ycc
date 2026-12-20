def id<T>(x: T) -> T { x }
def plus(x: long) -> long { x + 1 }
def pick<A, B>(x: A, y: B) -> B { print(x); y }
let ns = [1, 2];
print(id(plus(4)), " ", id(1 + 2), " ", id({ v: 1 }).v);
print(pick(y: "done", x: ns[0]));
