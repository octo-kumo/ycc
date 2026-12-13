import generic_shelf;

type Box<T> = { local: T };
def box<T>(x: T) -> Box<T> { { local: x } };
let outside: generic_shelf.Box<str> = generic_shelf.box<str>("outside");
print(outside.payload);
print(box<long>(7).local);
match generic_shelf.first<Box<long>>([box<long>(13)]) {
    Ok<generic_shelf.Box<Box<long>>> item => print(item.value.payload.local),
    Err<str> e => print(e.error)
};
