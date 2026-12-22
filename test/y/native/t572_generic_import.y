import generic_shelf;

type Box<T> = { local: T };
def box<T>(x: T) -> Box<T> { { local: x } };
let outside: generic_shelf.Box<str> = generic_shelf.box<str>("outside");
println(outside.payload);
println(box<long>(7).local);
match generic_shelf.first<Box<long>>([box<long>(13)]) {
    Ok<generic_shelf.Box<Box<long>>> item => println(item.value.payload.local),
    Err<str> e => println(e.error)
};
