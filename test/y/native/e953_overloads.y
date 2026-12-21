// expect-error: ambiguous overload of 'choose'
// expect-error: overloaded function 'choose' needs a function type
// expect-error: no matching overload of 'choose'
// expect-error: no overload of 'choose' matches
// expect-error: overloads of 'same' need distinct parameter types
def choose(x: u64) { 1 }
def choose(x: float) { 2 }
choose(1);
let f = choose;
choose("hi");
let g: (str) -> long = choose;
def same(x: str) -> long { 1 }
def same(x: str) -> bool { false }
