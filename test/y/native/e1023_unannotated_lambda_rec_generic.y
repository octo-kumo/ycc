// expect-error: missing type argument
def id<T>(x: T) -> T { x }
let r = { f: x => x + 1 };
println(id(r));
