// expect-error: cannot call long (not a function)
type Counter = { value: long };
def (c: Counter) value() -> long { 0 };
let c: Counter = { value: 42 };
c.value();
