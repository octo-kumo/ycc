---
name: write-y
description: Write, review, debug or test Y (.y) programs and y.toml projects with ycc. Use for idiomatic Y syntax, type inference, closures, error handling, lifetimes and standard library APIs.
disable-model-invocation: true
---

# Write Y

Read only the reference you need. Packed `ycc` includes std. Each Y block runs independently.

- [Types and functions](references/types.md) — ordinary and value records, computed properties, extensions, overloads, generic constraints, methods, match, enums, conversions, Result inference, fail, catch, fold, defer
- [Sequences and text](references/sequences.md) — arrays, fixed-shape views, maps, sets, strings, formatting, utf8, regex
- [Data and algorithms](references/data.md) — json, sort, collections, algo, math, random, bigint, struct, zlib
- [CLI and I/O](references/io.md) — args, env, path, fs, io, process, test
- [Networking](references/network.md) — url, http, net, tls, crypto
- [Graphics and sound](references/media.md) — ui, spatial, scene, shader, assets, viewport, window, input, gfx, game, anim, physics, img, draw, tui, audio
- [Projects and systems](references/systems.md) — modules, builds, targets, web, regions, promises, threads, `std.par`, array views, `std.gpu` WorkItem, `gpu_raster` stages, `cabi` shared libraries, `std.ffi`, pointers, MMIO, meta

## Start small

For a project: `ycc init hello`, enter `hello`, then `ycc check`, `ycc fmt`, `ycc run` or `ycc build -s` (size breakdown). `ycc config` edits build settings in `y.toml` and presentation preferences separately in the user's config directory. See [Projects and systems](references/systems.md).

Top-level statements run in order, no main required. Try `ycc run words.y -- one two one` → `one 2` then `two 1`.
Use `--build-plan` to inspect cache hits and per-function reuse after edits. `--no-cache` builds from scratch without updating the cache (see [Projects and systems](references/systems.md)).
Set several [build targets and architectures](references/systems.md) with `ycc config` or arrays in `y.toml`. [Test reports](references/io.md) use terminal colors; use `ycc test --json` for automation.
In a compiler checkout, `make compare MATCH=hello` measures a cold compile and generated program separately. See [Projects and systems](references/systems.md) for comparison modes.

```y
let counts: {str => long} = {};
for w in argv()[1:] { counts[w] = (counts[w] ?? 0) + 1 }
for w, n in counts { println(w, " ", n) }
```

- `let` is mutable. `const` blocks writes through that name. **Omit inferable types** except useful contracts. Annotate ambiguous `[]`, `none`, empty maps, method receivers and forward returns. Named functions infer parameters from literal defaults, body literals or literal arguments. Standalone arrows may need `(x: long) => x + 1`.
- Prefer `x => x + 1`, `(x, i) => x + i`, `() => { n++; n }` for closures. Prefer tail expressions (`def twice(x) { x * 2 }`), early `return` for guards, `self(...)` for recursion.
- A newline separates a complete statement from a new one. Use `;` on the same line unless the previous statement ends in a closing brace. Write `return;` for a bare return before an expression. **A trailing `;` inside discards the value**, even after an assignment or conditional. Keep one before a new `(`, `[` or `-` that could continue the expression. Never before `else`.
- Use `ok ? a : b` or `if ok { a } else { b }` for values. Conditions, `!`, `&&` and `||` take any value that can be empty: `0`, `0.0`, NaN, `""` and `none` are false, `some(...)` is always true. Arrays, maps, records and unions are errors, so test `xs.length`. `&&`, `||`, `??` short-circuit. `name || "anon"` gives the first non-empty value of one type, `name && other` the first empty one or the last, `opt || value` the payload or the value, and `opt || opt2 || value` chains. Operands of unrelated types give bool. `x is T` tests a union's member and narrows `x`. With a declared type, `if`/`match`/`?:` arms each convert to it. Loop with `while ok { ... }`, `for i in 0..len(xs) { ... }` (exclusive end), `for x in xs { ... }` (elements, string bytes or map keys), `for i, x in xs`, `for k, v in m`. Avoid resizing during traversal. `break i`/`continue i` target an outer range or collection loop.
- `long` (signed 64), `float` (binary64), `f32` (binary32, `2.0f` or contextual `2.0`), `bool`, `str`, `byte`, `[T]`, `T?`. Prefer `text to long` → `long?`, `if let some(n) = opt { ... }`, `opt ?? fallback`. Reserve `!` for proven presence. Use `as` for deliberate casts or formatting.
- Define receiver-first operations once with `def (im: Image) fill(color: long) { ... }`. Call `im.fill(color)` or `fill(im, color)`. Pass `fill` as a callback that takes the image first.
- Repeat `def` with distinct parameter types for overloads. Use `type User = { id: long } extends Named, Tracked;` to combine record fields. Use `T: Named` when a generic needs those fields and should accept extra ones. A callback such as `numbers.map(identity)` can infer generic arguments from the element type.
- Arrays, ordinary records and maps alias. `xs += x` mutates, `xs + x` copies. `{name: "Y"}` is a record, `{"name": "Y"}` a map. Map reads `m[k]` yield options.
- On native and web targets, `type Point = value { x: float, y: float }` copies and compares fields. A computed `get`/`set` pair supports `node.position.x += 1` with write-back; `let p = node.position` takes a value copy. Use `std.spatial` and `std.scene` for 3D, `std.viewport` to combine cameras and UI. See [graphics](references/media.md) for backend limits.
- For normal absence use `T?`. For failure use `Result<T, E>`, including `Result<void, E>`. `try f()` propagates a Result, `fail e` exits with an error, `try f() catch e => fallback` handles it. Use `xs.view([h, w])` for a checked, aliasing N-D view.
- `print(a, b)` concatenates values on stdout. `eprint(a, b)` uses stderr. `println` and `eprintln` append one LF, even with zero arguments. `readline()` → `str?`, `argv()[0]` is the program. Put each `import std.fs;` on its own line, then call `fs.read_text(...)`. Use `//`, `/* ... */`, `/** hover docs */`. Avoid reserved `y_` names. A program may name its own function after a builtin (`clamp`, `len`): modules it imports keep the builtin unless they import that function.

## Handbook (optional)

In a compiler checkout, `docs/book/SUMMARY.md` orders the lessons and `docs/book/12-targets-and-stdlib.md` links every public module. `make book-check` verifies tagged examples. `make book-web` builds a searchable site and a single offline HTML book with a matching compiler. Its Examples view includes the linked project sources as well as standalone lessons. These are optional; a packed `ycc` is enough to use this skill and its references.

## Verify

Use `assert condition` or `assert condition, "message"` for a fail-fast runtime check. No import or parentheses required. Put `test { ... }` or `test name { ... }` beside code, or write assertions directly in `test/example.y`. Use `ycc test --list`, `ycc test --filter name` or `ycc test --coverage`. Add `--progress=rolling` for scrolling history or `--progress=simple` for a spinner. Nested tests share their parent's setup; a failed child runs its defers and leaves later siblings runnable. See [Tests](references/io.md#tests) for progress preferences, test helpers and Linux worker memory limits.

In a **compiler checkout**, use `make ynew` for the development compiler and `./ynew run path/to/tool.y -- args` for local tools. Refresh the tracked C seed with `make bootstrap-update` after compiler or generator changes. Run `make release-check` before pushing; it checks the pending tree and packages releases without publishing them. These steps are not needed for ordinary Y projects.

For hosted Linux or Windows builds, `ycc --harden app.y -o app` opts into standard hardening. `--harden=strict` also rejects raw access and meta and traps signed overflow. See [systems](references/systems.md#native-hardening) for feature choices and project defaults.

Use `./ycc` for a local binary. Use `ycc fmt --check app.y` for a read-only formatting check, `ycc fmt app.y` to rewrite, and `ycc lsp` for editor support on Linux, including workspace search, rename, semantic highlighting, inlay hints and code actions. `ycc check app.y` then `ycc run app.y -- args` or `ycc app.y -o app`. Try empty, invalid and normal input. Inspect `typeof(x)`, `ycc --dump=types app.y` or `--dump=lifetime`. The compiler reclaims temporary data across loop and helper calls when it can prove the last use, and links a garbage collector only into a program where some repeated allocation stays unproved. Nothing has to be passed for that. `--gc=never` makes such an allocation an error instead: use it, consistently for check and run, when a program must have no collector, and then reuse buffers or scope scratch work in `region { ... }`.
