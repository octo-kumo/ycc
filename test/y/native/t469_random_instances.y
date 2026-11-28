import random;

random.seed(42);
let a = random.seeded(42);
let b = random.seeded(42);
print(random.next_in(a) == random.next());
print(random.next_in(a) == random.next());
print(random.next_in(b) != random.next_in(a));
print(random.next_in(b) == random.next_in(random.seeded(42)));

let c = random.seeded(42);
let d = random.seeded(42);
print(random.below_in(c, 1000) == random.below_in(d, 1000));
print(random.range_in(c, 8, 11) == random.range_in(d, 8, 11));
