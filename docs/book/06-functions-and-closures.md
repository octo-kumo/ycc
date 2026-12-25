# Functions & Closures

Functions are declared with `def`. Anonymous functions can use `def(...)` or the shorter arrow syntax `(...) => ...`.

## Parameters, defaults, and methods

Parameters can carry default values, and methods attach a receiver before the function name:

```y,runnable
type Vec2 = { x: long, y: long };

def (v: Vec2) scale(factor: long = 2) -> Vec2 {
    { x: v.x * factor, y: v.y * factor }
};

let p: Vec2 = { x: 3, y: 4 };
println(p.scale());
println(p.scale(5));
```

## Closures

Function literals capture bindings already in scope. Captured bindings are shared, so writes inside the closure are visible outside:

```y,runnable
def make_counter() -> () -> long {
    let n = 0;
    def() -> long {
        n += 1;
        n
    }
};

let next = make_counter();
println(next(), next(), next());
```

## Generics

Type parameters in `<T>` specialize at each call site:

```y,runnable
type Box<T> = { item: T };
def wrap<T>(x: T) -> Box<T> { { item: x } };

let b = wrap<str>("hello");
println(b.item);
```
