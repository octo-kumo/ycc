// expect-error: missing type argument
import std.math;
def id<T>(x: T) -> T { x }
println(id(math.max(1, "x")));
