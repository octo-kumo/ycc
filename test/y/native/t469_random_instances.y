import random;

let reference = random.seeded(42);
let a = random.seeded(42);
let b = random.seeded(42);
print(random.next(a) == random.next(reference));
print(random.next(a) == random.next(reference));
print(random.next(b) != random.next(a));
print(random.next(b) == random.next(random.seeded(42)));

let c = random.seeded(42);
let d = random.seeded(42);
print(random.below(c, 1000) == random.below(d, 1000));
print(random.range(c, 8, 11) == random.range(d, 8, 11));
