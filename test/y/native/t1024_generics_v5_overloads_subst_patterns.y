import std.math;
def id<T>(x: T) -> T { x };

// v4bug_001: named and default arguments on generic def
def pick<T>(a: float, b: T) -> T { b };
def pickd<T>(b: T, a: float = 1.5) -> T { b };
println(id(pick(b: 4 as i32, a: 1.5)), " ", id(pickd(5 as i32)));

// v4bug_002: generic overloads selected by arity
def wrap<T>(x: T) -> T { x };
def wrap<T>(a: float, x: T) -> T { x };
println(id(wrap(1.5, 7 as i32)));

// v4bug_003: concrete converting overload does not beat generic overload
def ov(x: float) -> float { x + 0.5 };
def ov<T>(x: T) -> T { x };
println(id(ov(4)), " ", id(ov(4.5)));

// v4bug_004: composite generic return types substituted without colliding with `type T = float`
type T = float;
def opt_of<T>(x: T) -> T? { some(x) };
def arr_of<T>(x: T) -> [T] { [x] };
def rec_of<T>(x: T) -> { item: T } { { item: x } };
println(unwrap(id(opt_of(4))), " ", id(arr_of(5))[0], " ", id(rec_of(6)).item);

// v4bug_008 & v4bug_009: let RHS and if-let scrutinee/else/post scope not shadowed
let m0 = id(math.max(1, 3));
let om_none: long? = none;
if let some(math) = id(some(math.max(2, 6))) {
    println(m0, " ", math);
} else {
    println(id(math.max(1, 2)));
};
if let some(math) = om_none {
    println(math);
} else {
    println(id(math.max(2, 5)));
};
println(id(math.max(4, 9)));

// v4bug_010 & v4bug_011: pattern-bound `if let some(math)` unwraps & shadows outer `let math`
let math = { max: (a: long, b: long) => (a + b) as float };
let om: { max: (long, long) -> long }? = some({ max: (a: long, b: long) => a + b });
if let some(math) = om {
    println(id(math.max(1, 3)));
};

// v4bug_012: destructuring block locals in K.block
let bx = id({ let (_, b) = (1, 2.5); b });
let by = id({ let { a } = { a: 3.5 }; a });
println(bx, " ", by);
