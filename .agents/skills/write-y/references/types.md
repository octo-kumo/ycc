# Types and functions

## Bind only what needs a name

```y
def fact(n) { n < 2 ? 1 : n * self(n - 1) }
def counter(start = 0) {
    let n = start;
    () => ++n
}
let next = counter(start: 3);
println(fact(next())) // 24
```

- `def f(x: long, scale = 2, cap?: long) { ... }` allows `f(3, cap: 10)`. Positional first, then names in any order, evaluated left to right. Optional parameters last. `cap?: long` may be omitted (none) or given a long (wrapped). `cap: long?` requires an argument. The same distinction applies to record fields.
- Write function types as `(long, long) -> bool`, or with promises before `->` (or `{`): `deterministic` (`D`), `noalloc` (`N`), `pure` (`P`), `compute` (`C`), `total` (`T`). A promised function fits where a less-promised function type is expected, not the reverse. The compiler infers all five promises for every function; the editor shows compact subsumed inlay badges (`CPT`, `C`, `PT`, `CP`, `D`, etc.) and expands them on hover. Call indirectly by position. Closures share captured bindings already in scope. Each `for i in 0..n` iteration has its own i. Tail `self` reuses the frame unless cleanup is pending.
- The tail sets the inferred return type. Match early returns to it. Conditional arms with incompatible types yield void. Use `-> T` for forward calls, ambiguous recursion or to give literals context. `return;` exits a void function. Use `{ x++; }` for an effect, `{ x++ }` to return the old value. Assignments are statements but a final `x = v` yields v.
- Top-level generics specialize per type. `type Box<T> = { item: T };` and `def box<T>(x: T) -> Box<T> { { item: x } }`. Infer `box(3)`, specify `box<str>` as a value or `box<[long]>([])` for missing hints. Each T must agree.

## Overloads and record extension

```y
type Entity = { id: long }
type Named = { name: str } extends Entity;
type Tracked = { active: bool } extends Entity;
type User = {} extends Named, Tracked;
def label<T: Named>(x: T) { x.name }
def label(x: long) { "ID " + (x as str) }
let user: User = { id: 7, name: "Ada", active: true };
println(label(user));
println(label(7))
```

- `User` inherits one `id`. Matching fields merge, including through a diamond. Their types and optionality must agree. Parent cycles are errors. Methods still use the declared receiver.
- The whole expression `{ city: str } extends Named, Tracked` is a type. Use it directly in a parameter or annotation. End an alias with `;` after the final parent. Parenthesize the expression before another bare named type in a list.
- `T: Named` accepts any record with the required fields and preserves the actual type. A plain `x: Named` requires the exact shape. Constraints also work on generic aliases. Use `Integer` for integer types including bigint, `Number` to include floats, and `Ordered` for numbers and strings.
- Repeat `def` with different parameters, including methods declared on the same receiver. Y checks argument names, arity and types, then prefers fewer implicit conversions, fewer defaults, then concrete over generic. Ties are errors. A return type alone cannot select a call. Use `self` to recurse on the current implementation.
- Use an exact function type to select a reference, e.g. `let lower: (float, float) -> float = min;`. A typed callback parameter can supply the signature. For `def identity<T>(x: T) { x }`, `numbers.map(identity)` infers T from the element type. A callback passed where `-> void` is wanted may end in any value; it is dropped, so no trailing `;` is needed. Arrays are shared, so pass a `[() -> T]` as `[() -> void]` by copying it: `fs[:]`. `+=` and `+` also convert the appended functions. A reducer gets its accumulator type from the seed. Use explicit type arguments if the inputs leave any generic parameter unknown.

## Choose a shape

```y
type Point = { x: long, y: long, label?: str }
def (p: Point) move(dx = 1) { p.x += dx; }
let p: Point = { x: 2, y: 3 };
p.move()
move(p, dx: 2)
let shift = move
shift(p, 3)
let q = { ...p, y: 4 };
println(q.label ?? "point", " ", (q.x, q.y))
```

- Records require exact fields, order irrelevant. `{x, y}` abbreviates `{x: x, y: y}`. A lone `{x}` is a block. Spread is shallow, last value wins. `(long, str)` is a tuple with `t.0`, `t.1`. Ordinary records, tuples and maps compare by identity. Heap arrays and options compare contents using element equality.
- Methods need a named receiver at module scope. Annotate a literal's binding or factory return for lookup. A direct alias shares methods, an equal shape alone doesn't. Import an extension module directly. Fields and builtins take precedence. Recurse via `self(p, dx)`.
- A method also supplies a receiver-first function. With `import std.img;`, use `im.fill(c)`, `img.fill(im, c)` or pass `img.fill`. A selective import can rename the function while the dot spelling stays the same. Function values take every parameter by position. An explicit free binding wins for the bare name. Methods on several types can overload it.
- Define operators for declared records, unions, enums and distinct types: `def (a: Vec) + (b: Vec) { ... }`, `def (a: Vec) * (k: float) -> Vec { ... }`, prefix `def -(a: Vec) { ... }`. Allowed: `+ - * / % & | ^ << >> >>> <` and prefix `- ~`. `+=` follows from `+`, and `>`, `<=`, `>=` from `<`. `==` always compares values. An operator beside its type needs no import of its own; one from another module needs that module imported whole.
- Use `xs: readonly [Point]` for borrowed data. Nested aliases stay read-only through the view. Other owners can still mutate. For incompatible IDs use `distinct type Id = long;`, `Id(7)`, `id as long`.
- Use `type Shape = Circle | Rect;` for distinct shapes. Shared fields of equal type are accessible directly. `match s { Circle c => c.r, Rect {w, h} => max(w, h) }` covers both. `if s is Circle { s.r }` tests one and narrows `s`. `s is A | B` tests several. Record members retain identity when matched or cast. Rebinding the union leaves old aliases unchanged.
- A test narrows a variable, not a field or lookup: store `node.left` in a local first. It holds in the guarded branch, right of `&&`/`||`, in `?:` arms, in a `while` body, in a `match x` arm, and after an `if` that always returns, breaks or continues: `if !(s is Circle) { return 0 } s.r`. Assigning the variable ends it. One that a closure writes, or whose address is taken, never narrows, and a function narrows an outer variable only if nothing writes it. A declared union accepts the narrowed variable as it is.
- Use enums when fields coincide or a case has none. Fields after the name belong to every case and read without a test. Literal defaults may be left out of a constructor. Cover every case or end with `_ => ...`. Specific literal/field patterns go first. `==` compares cases without fields, and an enum of only those can be a map key. A case without required fields can be a default: `def paint(c = Color.Red)`.
- `v.name()` → the case's name, `text to Color` → `Color?`, `Color.names` → `[str]`, `Color.cases` → `[Color]` (no case may need fields). JSON writes `"Low"` for a case without fields, else `{"Close": {"id": 7, ...}}`, and reading fills in defaults.
- Patterns nest. In an arm or `is`, cases go without the enum's name: `Bin {op: "+", l: Num {n}, r} => ...`. `A | B` tries both, `p if cond => ...` adds a condition (such an arm covers nothing), `(0, s)` matches a tuple, `some(p)`/`none` an option. **A lone lower-case name binds**, a constant's name compares, `(limit)` compares with a variable. The compiler names what is missing and rejects arms that can't be reached.
- `let (a, b) = pair;` and `let {x, y: {z}} = r;` take a value apart. `let some(v) = find(k) else { return };` keeps `v` for the rest of the block; the `else` must return, break, continue or exit. `if let P = e { } else if let Q = e { }` chains.

```y
enum Level { Low, High }
enum Event(id: long, level: str = "info") { Open, Close { reason: str } }
def describe(e: Event) {
    match e {
        Open => f"open {e.id}",
        Close { reason: "" } => f"close {e.id}",
        Close { reason } => f"close {e.id}: {reason}"
    }
}
let id = 7
println(describe(Event.Close { id, reason: "done" }), " ", Level.names)
def level(text: str) {
    let some(l) = text to Level else { return "unknown" }
    l == Level.High ? "loud" : l.name()
}
println(level("High"), " ", level("Low"), " ", level("Mid"))
```

## Value records and computed properties

```y
type Size = value { w: long, h: long }
type Box = { actual: Size }
def (b: Box) get size() -> Size { b.actual }
def (b: Box) set size(s: Size) -> void { b.actual = s }
def (s: Size) get area() -> long { s.w * s.h }
let initial: Size = { w: 4, h: 5 }
let box: Box = { actual: initial }
box.size.w += 2
assert initial.area == 20 && box.size.area == 30
```

- `value` works on native and web targets. Give literals a target type. Use nonempty, nonrecursive records of scalar integers, `bool`, `float`, `f32` or other values, at most 1024 bytes including alignment. No references, pointers, explicit padding or address-taking. `packed` describes a byte layout instead.
- Assignment, arguments, returns and element reads copy values. Equality compares fields recursively. `points[i].x++` updates the array element; a loop variable in `for p in points` is a copy. Return a changed value from a method rather than mutating its copied receiver.
- `println`, `as str`, interpolation and failed comparison assertions show a value's fields, including nested values, just like an ordinary record.
- Declare accessors with the record type, not in an extension. A getter needs `() -> T`, a setter `(v: T) -> void`. Omit either for one-way access. A value receiver allows getters only. Don't reuse a field or method name. Read `box.size`, not `box.size()`. Plain assignment calls the setter; a compound or nested value update evaluates the receiver once, reads once and writes the changed value back once. An ordinary temporary like `make_size().w` cannot be assigned.

## Absence, errors and cleanup

- `some(v)` for presence, `none` for absence. Match both with `match o { some(x) => x, none => 0 }`. `o?.field`, `o?.method()`, `o?.[i]` propagate none, flatten optional results. Repeat `?.` at each optional link. A present array still checks bounds. A test narrows a local option to its payload: `if x { x + 1 }`, `if !x { return }`, `if x == none { return ... }`.
- Built-in `Result<T, E>` is `Ok<T> | Err<E>` with `{value: T}` or `{error: E}`. Inside a result function, `try` yields success or returns early whenever the callee's error type is assignable to the enclosing function's error type (including widening into a union such as `io.Error | json.Error`). Use `try expr catch { E e => ... }` or `try { ... } catch { E1 e => ..., E2 e => ... }` to handle or map errors inline while running pending cleanups. Write `(try load()).field`.
- `fail e` returns an error immediately. An escaping `try` or `fail` infers `Result<T, E>` in an unannotated function: plain success returns/tails give T, falling through gives void, and unhandled error types form a union in first-seen order. Write the contract for recursive failures, nested Results or no success path. In an explicit Result function, plain successes and explicit wrapped returns both work.
- `let n = try parse() catch e => 0` recovers locally. `read().fold(x => x, e => 0)` calls only the matching handler; `save().fold(() => "ok", e => e.message)` handles void success. Keep typed multi-arm catches for distinct errors. `fail(x)` is still an ordinary call; `fail -1` fails, `fail - 1` subtracts.
- Pure in-memory types may declare `def new T(...)` constructors called as `new T(...)` (and generic receiver methods `def (x: T<U>) m(...)`). Collection hooks enable `len(x)`, `k in x`, and `for v in x`. Fallible or I/O constructors stay plain module verbs returning `Result<T, Error>`. Void-returning fallible ops return `Result<void, Error>`; `try` them as statements. `Ok<void>` has no `value` field. Options are for absence, not propagation.

```y
def port(s: str) -> Result<u16, str> {
    if let some(n) = s to u16 { return { value: n } }
    { error: "invalid port" }
}
def address(s: str) -> Result<str, str> {
    let n = try port(s);
    { value: f"localhost:{n}" }
}
match address("8080") {
    Ok<str> {value} => println(value),
    Err<str> {error} => eprint(error + "\n")
}
```

- `defer f(x);` captures callee and arguments now, including references. `defer { f(x) }` reads x later. Both run last-in-first-out on block exit, including return, failed try and loop jumps. Traps and `exit` skip cleanup. Call `exit(main())` outside the function owning resources.

## Numeric choices

- `long` wraps, division truncates toward zero, `%` follows dividend, `mod(i, n)` follows divisor. `0xff`, `0o755`, `0b11`, `42n` (bigint), `1.5e3`, `2.0f` (`f32`). `[f32]` stores tightly packed 4-byte IEEE-754 floats; unsuffixed float literals adapt to `f32` in context and `f32` widens implicitly to `float` (`f32 + float -> float`). `sqrtf(x)` computes single-precision square root. A decimal literal from 2^63 to 2^64-1 is `u64`; wider than 64 bits is an error. `i8/u8` through `i64/u64`, `byte` = `u8`. Narrow arithmetic promotes to long, compound stores wrap. `>>` sign-fills even u64, `>>>` zero-fills. Use builtins `abs`, `min`, `max`, `clamp(x, lo, hi)`.
- Implicit numeric conversions are lossless. `300 as byte` → 44, `300 to byte` → none. Use `n as float` to accept rounding, `n to float` for exactness. Text parses the whole trimmed decimal, no suffixes, radix or exponent. `v as str` formats. For unions `v to T` probes, `v as T` asserts (except formatting to str). Register exact custom checks with module-level `convert S to T = parse;` for a function `(S) -> T?`.
