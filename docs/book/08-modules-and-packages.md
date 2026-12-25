# Modules & Packages

Every `.y` file can export a selected list of declarations and import other modules or standard-library units.

## `export` and `import`

A module lists its public symbols with `export { ... };`. Callers import standard units by name (`import fs;`) or local files by relative path:

```y
// math_util.y
export { double };
def double(x: long) -> long { x * 2 };
```

```y
// main.y
import math_util from "./math_util.y";
println(math_util.double(21));
```

## Building packages with `y.toml`

Place a `y.toml` at the root of a project to define libraries, binaries, and path or Git dependencies:

```toml
[package]
name = "demo"
lib = "src/lib.y"

[bin]
demo = "src/main.y"

[dependencies]
http = { git = "https://example.com/http.git", rev = "v1" }
```

Useful project commands:

- `ycc build` — compiles packages once and caches objects until inputs change.
- `ycc build --locked` — verifies Git dependencies match `y.lock`.
- `ycc vendor` — copies pinned dependencies into `vendor/` for offline builds (`--offline`).
- `ycc check FILE` — runs type, lifetime, and lint checks without emitting a binary.
- `ycc fmt FILE|DIR` — formats Y source files in place (`--check` in CI).
