# Sequences and text

## Arrays

```y
def identity<T>(x: T) { x }
let xs: [long; 4] = [1, 2, 3, 4];
println(xs.map(identity)); // [1, 2, 3, 4]
let squares = xs.filter(x => x % 2 == 0).map(x => x * x);
println(squares.reduce((sum, x) => sum + x, 0)); // 20
println(squares.reduce(max, 0)) // 16
```

- `[T]` grows. `let xs: [str] = [];` supplies missing context. `[v; 8]` repeats a value, `[T; 8]` fixes length. `range(n)` allocates indices. Use `0..n` in loops.
- `len(a)` or `a.length`. Zero-based `a[i]` traps out of bounds. `a[lo:hi]` copies a clamped half-open range. `a[:]` shallow-copies even fixed arrays to growable arrays. `a[i:j] = b` needs an in-bounds span of exactly len(b).
- `a += x` pushes one, `a += xs` extends, `a *= x` prepends one. `rows += [1, 2]` adds one row to `[[long]]`. `a + b`, `a + x`, `x :: a` allocate. `a.push(x)`/`unshift(x)` give new length. `insert(i,x)`, `remove(i)` → element, `remove(i,n)` → removed slice. `peek()` reads the last item, `pop()` removes the last and `shift()` removes the first. All return `T?`, `none` when empty. `enq(x)` and `deq()` alias `push(x)` and `shift()`.
- `map`, `filter`, `foreach`, `all`, `some`, `find` take `x => ...` or `(x,i) => ...`. `filter` returns a new growable `[T]` even for a fixed `[T; N]` input. `find` → T?, `index(x)` → -1 on miss. `flat()` removes one level. `x in a` tests membership. The compiler can combine consecutive `filter` and `map` calls and a final `reduce` into one loop for simple scalar expressions. Indices count inputs to each stage. Callbacks with observable effects keep their original order.
- `a.sort(cmp)` mutates, `a.sorted(cmp)` copies. Negative puts first before second. For longs avoid overflow with `(x,y) => x < y ? -1 : x > y ? 1 : 0`. Both are stable. `a.fill(v)` overwrites every element and `a.fill(i => ...)` computes each from its index; use the second for elements that are arrays, maps or records, which `fill(v)` would share. Both return `a`. `push`, `pop` and `shift` are constant time, so an array works as a queue.

- `xs.view([h, w])` → `Result<View[T; 2], ShapeError>` for `[T]`. No import. Rank (1–1024) comes from the shape literal or a fixed `[long; N]`. Use nonnegative sizes, with one optional `-1` inferred from the element count. Error codes: 1 invalid dimension, 2 ambiguous zero product with -1, 3 overflow, 4 count mismatch.
- `grid[y][x]` aliases the flat array in row-major order. Iterate, use `.length`, reshape subviews, or sample rank-two views with `.at(y, x, pad)` and `.clamped(y, x)` (nonempty axes). Do not replace or append rows. A resize of the source preserves the shape, but accessing a missing element traps.
- Store the entire Result or extract its value or error. A narrowed case keeps its tag and shape when the Result is reassigned, but still shares the backing array. Do not return the case record itself or capture it.

## Maps

`let m: {str => long} = {};` or `let m = {"x": 1};`. Literal keys are quoted. For integer, bool or float keys start with a typed empty map. `k in m` tests presence, `m[k]` → V?, `m[k] = v` inserts or updates. `m.x` asserts string key x exists, `m.length` counts. `for k in m` visits insertion order. `keys(m)`, `values(m)` copy in that order.

`m.get(k)` → `V?`, `m.put(k,v)` → `void`, `m.has(k)` → `bool`, `m.remove(k)` → previous `V?`. `clear()` empties the shared map. `len()` counts entries and `is_empty()` tests for zero. Updating a key keeps its place; removing then reinserting puts it last.

## Sets

`let s: {str} = set{}` or `let s = set{"blue", "green"}`. Elements must be hashable. `x in s` and `s.has(x)` test membership. `s.add(x)` and `s.remove(x)` return true only on change. `s.clear()` also affects aliases. `for x in s` and `s.to_array()` use insertion order. Union `a | b`, intersection `a & b` and difference `a - b` give new sets. `a.subset(b)` tests inclusion. Equality compares membership.

## Text

- `"hi\n"` is immutable str, `'A'` and `65b` are bytes, `b"hi\x00"` is mutable [byte]. Use `\x00` for NUL. `s[i]` is a byte. Length, slices, offsets and widths count bytes. `s.bytes()` ↔ `from_bytes(b)`. `b as str` renders an array. `chr(n)` emits one byte, `ord(s)` gives first byte or -1.
- Build with local `s += part`, `s += byte` (character), `join(xs, ",")` (formats elements), `f"{{{n:04x}}} {x:.2f} {name:>8}"` (double braces escape). Float default is six decimals.
- Discard the result of `s += part` for amortized growth, including inside a discarded `if` arm. Checking `len(s)` or `s.length` keeps the buffer reusable. Saving a snapshot makes the next append copy.
- `s.trim()`, `trim_start()`, `trim_end()`, ASCII `lower()`/`upper()`, `lines()` (LF/CRLF), `split(sep)` (drops one trailing empty, empty input → []). `sub in s`, `starts_with(p)`, `ends_with(p)`, `count(p)`, `replace(p,r)`, `repeat(n)`, `pad_left(w,fill)`, `pad_right`, `center`. `index_of(sub,start)`/`last_index_of(sub,from)` accept optional byte offsets, miss → -1.
- Fixed-signature string methods also work as free functions or callbacks, e.g. `upper(s)` or `words.map(trim).map(lower)`. Supply the full argument list through a function value, including defaults. `join(xs, sep)` keeps the separator last.
- `import std.utf8;` for code points. `utf8.chr(cp)`, `codes(s)` → `[long]` with replacements, `codes_strict(s)` → `Result<[long], utf8.Error>`, `invalid_at(s)` → `long?`. `Builder` methods: `sb.push_byte(b)`, `sb.push_cp(cp)`, `sb.push_str(s)`, `sb.build()`. For display cells use `tui.cell_width(s)`.

## Byte regex

```y
import std.regex;
if let { value: re } = regex.compile("id=(\\d+)") {
    for m in re.find("id=42 id=7") { println(m.group(1)!) }
}
```

Compile once: `regex.compile(pat)` returns `Result<Re, regex.Error>` (`message`, `offset`). `regex.escape(s)` quotes literals. `re.match(s)` starts at 0, `re.search(s)` anywhere, `re.full(s)` whole, each → `Match?` with `text`/`start`/`end`. `m.group(i)`, `m.named(key)` → `str?`; `regex.start(m, i)`, `regex.end(m, i)` → `long?`. `re.split(s)`, `re.replace(s,"$1")`, `re.replace_with(s,m => m.text.upper())`.
