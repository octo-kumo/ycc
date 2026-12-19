// expect-error: a method receiver must have a declared type name
def (n: long) twice() -> long { n * 2 };

type Item = { n: long };
// expect-error: 'self' names the function, not its receiver
def (self: Item) read() -> long { 0 };
// expect-error: parameter 'it' repeats the method receiver
def (it: Item) plus(it: long) -> long { 0 };
