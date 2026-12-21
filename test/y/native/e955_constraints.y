// expect-error: does not satisfy constraint 'Named'
// expect-error: type bool does not satisfy constraint 'Ordered'
// expect-error: does not satisfy constraint 'Integer'
type Named = { name: str }
def name<T: Named>(x: T) { x.name }
def ordered<T: Ordered>(x: T) { x }
type Item<T: Integer> = { value: T }
print(name({ name: 123 }));
print(ordered<bool>(true));
let bad: Item<float> = { value: 1.5 };
