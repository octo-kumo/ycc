type Box<T> = { value: T }
def boxed<T>(x: T) -> Box<T> { { value: x } }
type Wrapped<T> = Box<{ n: T }>;
type Maybe<T> = { value: T }?;
let wrapped: Wrapped<long> = boxed<{ n: long }>({ n: 42 });
let opt: Maybe<str> = some({ value: "present" });
println(wrapped.value.n);
println(opt!.value);

// A template between two statements must not disappear and turn the
// following array into an index of the preceding if-expression.
if (opt != none) { println("before"); }
def identity<T>(x: T) -> T { x };
[identity<long>(7), 8].foreach(x => println(x));
