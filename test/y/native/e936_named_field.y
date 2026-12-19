// expect-error: named arguments require a declaration with parameter names
let box = { apply: def (x: long) -> long { x + 1 } };
print(box.apply(x: 2));
