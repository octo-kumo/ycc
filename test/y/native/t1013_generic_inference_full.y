// Regression: BUG-051, BUG-052, BUG-104, BUG-105 (full generic inference, lambdas, aliases, optionals, widening, return-type)
import std.math;
def id<T>(x: T) -> T { x }
def mapVal<T, U>(x: T, f: (T) -> U) -> U { f(x) }
def applyRev<T, U>(f: (T) -> U, x: T) -> U { f(x) }
def pipe<T, U, V>(x: T, f: (T) -> U, g: (U) -> V) -> V { g(f(x)) }
type Box<T> = { item: T };
def unbox<T>(b: Box<T>) -> T { b.item }
type Config = { host: str, port?: long };
def get_port<T: Config>(c: T) -> long { c.port ?? 80 }
def pick<T>(a: T, b: T) -> T { b }
def empty<T>() -> [T] { [] }

let xs = [1, 2, 3];
let m = { "a": 10 };
let s = 0;
for x in xs { s = s + id(x); }
println(f"{s} {id(xs.length)} {id(m["a"]!)} {id(math.sqrt(4.0))} {id([1, 2].map(n => n * 2)[0])} {id(true ? 7 : 8)}");
println(f"{mapVal(3, x => x > 0)} {applyRev(x => x > 0, 3)} {pipe(3, x => x + 1, y => y > 0)}");
let b: Box<long> = { item: 4 };
println(f"{unbox(b)} {unbox({ item: 9 })}");
println(f"{get_port({ host: "a" })} {get_port({ host: "a", port: 443 })}");
let ys: [long] = empty();
println(f"{pick(1, 2.5)} {ys.length}");
