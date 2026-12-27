# Modules and Packages

Move a calculation into its own file when two callers need it, or when it has a useful boundary. You do not need a project manifest just to import a second file.

## Import a standard module

```y,runnable
import std.path;
println(path.basename("notes/today.txt"))
```

```output
today.txt
```

The module is `std.path` and the local name is `path`. Put each import on its own line. The `std.` prefix bypasses a local `path.y`. An unqualified import looks for a package, a sibling file, configured source roots and then the standard library.

## Choose a local name

```y,runnable
import std.path as files;
println(files.stem("report.txt"))
```

```output
report
```

An alias changes the prefix in this file only. This is useful when two modules have the same final name.

## Import just one function

```y,runnable
import { gcd as common } from std.math;
println(common(12, 18))
```

```output
6
```

The function is now available as `common`. A selective import does not put every other export into scope. For a large API, a module prefix often makes code easier to follow.

## Publish a boundary

Make an empty directory named `postage`. Save this first file as `rates.y`. We will reuse it through the rest of the chapter.

```y,project file="rates.y"
export { price };

def per_page() { 2 }
def price(pages: long) -> long {
    pages * per_page()
}
```

`price` is public. `per_page` is an implementation detail. Without an export list the default is to export all declarations; prefer an explicit list in reusable code. Multiple lists combine.

## Use a sibling

Save this second file as `main.y` in the same directory. In that directory, run `ycc run main.y`.

```y,project file="main.y"
import rates;
println(rates.price(3))
```

```output
6
```

The module is initialized once before use. Try calling `rates.per_page()` from the second file. Checking the file should fail: the helper is not exported. Restore the call to `price`.

## Select by relative path

Save a third file as `selected.y` beside the others. Run `ycc run selected.y`. The calculation is the same. This time the import specifies the exact file.

```y,project file="selected.y"
import { price } from "./rates.y";
println(price(3))
```

```output
6
```

Paths are relative to the importing file. Prefer ordinary qualified imports for most code. The legacy whole-file form `import rates from "./rates.y";` can bring names into a shared file namespace. Avoid it when unrelated helpers might collide.

## Embed a small resource

What if you need the **text** of a file rather than its functions? Save this program as `show.y` beside `rates.y`. It reads the same source file as data. You do not have to create another input.

Compile the program with `ycc show.y -o show`. Run `./show`.

```y,project file="show.y"
embed SOURCE from "rates.y";
println(SOURCE.lines()[0])
```

```output
export { price };
```

The executable contains the text of `rates.y`. Insert a comment above its first line and run `./show` again. The output stays the same. Rebuild `show` and now it prints the comment. Remove the comment before continuing.

A typical use is `embed HELP from "help.txt";` with a help file beside the program. Read a file at run time instead when users must be able to change it.

## Name a build

Place this `y.toml` beside the earlier `main.y`. A bin maps an output name to its entry file. A program does not also have to publish a library.

```toml
[package]
name = "postage"

[bin]
postage = "main.y"
```

```sh
ycc build
./build/postage
```

Run from the directory with the manifest. The program still prints 6. Use `ycc build postage` from the parent directory. Add another key to `[bin]` for another program using the same package.

## Turn the helper into a dependency

For a separate library, move `rates.y` into a sibling directory named `rates` and give that directory its own `y.toml`:

```toml
[package]
name = "rates"
lib = "rates.y"
```

Append the following table to **postage's** manifest. Keep `import rates;` and `rates.price(3)` in `main.y`. The two experiments that explicitly name `rates.y` no longer have their file next door. Move `selected.y` and `show.y` out of the project before building it. Build the project rather than invoking a file in isolation.

```toml
[dependencies]
rates = { path = "../rates" }
```

The dependency name matches the package. Importers see its exports and cannot write its package globals. For project-local source trees, configure `src = ["src"]` in `[package]` instead of creating a second package merely for a subdirectory.

## Pin a remote dependency

A Git dependency uses a repository and revision rather than a path. The following shows the shape only; replace the example URL with the real library source. Use one entry for `rates`, not both.

```toml
[dependencies]
rates = { git = "https://example.com/rates.git", rev = "v1" }
```

Resolve dependencies on a connected machine, review `y.lock` and keep it with the project. `--locked` rejects missing or mismatched Git pins. `--offline` disallows fetching; it does not by itself choose a revision. `ycc vendor` prepares local copies for an offline build.

```sh
ycc build
ycc vendor
ycc build --locked --offline
```

## Investigate a rebuild

Run `ycc build --build-plan` twice without changing the sources. Look for the resolved files and cache decisions. Now change the implementation of `price` and build again. A cached package object depends on more than the file name: build options, imported interfaces and generic templates can change its meaning. Cached diagnostics may be replayed.

Use `gc` and `harden` under `[package]` for project defaults. Use `[defines]` for [generator inputs](11-metaprogramming-and-compiler.md). Match those settings when checking a single file outside the project.
