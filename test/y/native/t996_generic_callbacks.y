def identity<T>(x: T) { x }
def second<T>(x: T, i: long) { i == 1 }
def add<T: Number>(a: T, b: T) -> T { a + b }
def choose<T>(x: T) { x }
def choose(x: long) { x + 10 }
def apply(n: long, f: (long) -> long) { f(n) }
def copy<T>(xs: [T]) { xs.map(identity) }

let numbers = [1, 2, 3];
println(numbers.map(identity));
println(numbers.map(identity<long>));
println(numbers.filter(second).map(identity));
println(numbers.map(x => x + 1).reduce(add, 0));
println([1.5, 2.5].reduce(add, 0.0));
println(["a", "b"].map(identity));
println([true; 2].map(identity));
println(numbers.map(choose), " ", ["s"].map(choose));
println(copy(numbers), " ", apply(42, identity))
