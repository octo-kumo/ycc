def identity<T>(x: T) { x }
def second<T>(x: T, i: long) { i == 1 }
def add<T: Number>(a: T, b: T) -> T { a + b }
def choose<T>(x: T) { x }
def choose(x: long) { x + 10 }
def apply(n: long, f: (long) -> long) { f(n) }
def copy<T>(xs: [T]) { xs.map(identity) }

let numbers = [1, 2, 3];
print(numbers.map(identity));
print(numbers.map(identity<long>));
print(numbers.filter(second).map(identity));
print(numbers.map(x => x + 1).reduce(add, 0));
print([1.5, 2.5].reduce(add, 0.0));
print(["a", "b"].map(identity));
print([true; 2].map(identity));
print(numbers.map(choose), " ", ["s"].map(choose));
print(copy(numbers), " ", apply(42, identity))
