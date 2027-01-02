# Standard Library Directory

The standard library travels with the compiler. You can use the packed modules from a single file without a package manager. Every public module below has a chapter with examples followed by its declarations. Start with the task you want to perform.

## Read a declaration

```y,runnable
import std.path;
println(path.extension("note.txt"))
```

```output
txt
```

Find `def extension(p: str) -> str` under [std.path](std-path.md). The chapter supplies the module prefix. The name before the colon is the argument name, the type after it is what you pass, and the arrow says what comes back. This call prints `txt` without the dot.

For `def (f: File) close() -> Result<void, io.Error>` the parenthesized part **before** the name is the receiver. Write `f.close()`. Types in the same module are shown without their module prefix. In your own file write `fs.File`, not just `File`, unless you imported the type selectively. Import `std.io` too if you name `io.Error`.

After a receiver, `get position()` and `set position(p: s.Vec3)` describe a property. Read `node.position` or assign `node.position = p`. A method named `get()` or `set(v)` with no intervening property name is still called with parentheses.

`def new Queue()` declares a constructor; call `new collections.Queue()`. A signature with `<T>` stands for a family of types. `ndef` denotes a native implementation. The API sections show declarations, not whole runnable programs. Source comments explain individual entries where available. Prefer constructors and methods to changing internal fields of a handle.

The web and PDF editions build the declaration lists from the library source. Some signatures retain a source alias (such as `ty` inside `std.gpu`) or fields whose types belong to the implementation. Use the public names in the chapter examples, not an import of an internal file. In the web edition, search for `std.fs` to open the guide or `std.fs.File.seek` to jump directly to one method. The Examples tab filters complete programs by title, chapter or source text.

## Follow the failure contract

- `T?` usually means “there might be no such item”.
- `Result<T, E>` gives a value or a reason for failure. Match it where you can decide what to do. Otherwise propagate it.
- `Result<void, E>` represents an action without a success payload. Use `try` as a statement or test `is Ok<void>`.
- Raw transfer callbacks use signed counts. Check for negative errors and partial progress before changing an offset.

Some chapters show local-only commands, real devices or external resources. Those listings explain the prerequisites. Browser Run examples use self-contained input. A service on the machine running the compiler is not automatically available to a program in a page.

## Command lines and I/O

- [std.args](std-args.md) — Parse a command line.
- [std.env](std-env.md) — Read the process environment.
- [std.path](std-path.md) — Work with path names.
- [std.fs](std-fs.md) — Open files and directories, then [keep a local notebook](fs-workspace.md).
- [std.io](std-io.md) — Move bytes through streams.
- [std.process](std-process.md) — Run a child process.
- [std.ffi](std-ffi.md) — Call and publish native functions.
- [std.test](std-test.md) — Test a program, its scopes and its mocks.

## Text and data formats

- [std.utf8](std-utf8.md) — Decode Unicode text.
- [std.regex](std-regex.md) — Match byte patterns.
- [std.json](std-json.md) — Read and write JSON.
- [std.struct](std-struct.md) — Encode binary data.
- [std.zlib](std-zlib.md) — Compress and inflate.

## Numbers and algorithms

- [std.math](std-math.md) — Choose numeric operations and compute [distances and directions](math-directions.md).
- [std.bigint](std-bigint.md) — Exchange large integers.
- [std.random](std-random.md) — Generate repeatable data.
- [std.sort](std-sort.md) — Order a sequence.
- [std.collections](std-collections.md) — Choose a collection.
- [std.algo](std-algo.md) — Search sequences and graphs.

## Network programs

- [std.url](std-url.md) — Take apart a URL.
- [std.net](std-net.md) — Connect sockets.
- [std.http](std-http.md) — Build HTTP requests and [send a request body](http-bodies.md).
- [std.crypto](std-crypto.md) — Work with digests and bytes.
- [std.x509](std-x509.md) — Read certificates.
- [std.tls](std-tls.md) — Connect over TLS.

## Color, media and interfaces

- [std.color](std-color.md) — Represent a color.
- [std.img](std-img.md) — Store and encode pixels.
- [std.draw](std-draw.md) — Draw on an image and [paint a lighthouse](draw-picture.md).
- [std.tui](std-tui.md) — Paint a terminal, [inspect output](tui-output.md) and [move a marker](tui-keys.md).
- [std.ui](std-ui.md) — Build a window or an offscreen surface, [arrange elements](ui-layout.md), [handle input](ui-events.md) and [present data](ui-data.md).
- [std.window](std-window.md) — Drive an event loop and handle raw input.
- [std.input](std-input.md) — Bind keys and buttons to named actions and sample directions.
- [std.gfx](std-gfx.md) — Draw indexed triangles into GPU textures.
- [std.spatial](std-spatial.md) — Transform points and directions.
- [std.scene](std-scene.md) — Place and pick objects, batch repeated shapes and render lit camera views.
- [std.shader](std-shader.md) — Write checked surface and sky functions in Y.
- [std.assets](std-assets.md) — Load and reuse static glTF and GLB models.
- [std.viewport](std-viewport.md) — Preview a scene, put a camera inside a UI or display a UI on a mesh.
- [std.game](std-game.md) — Advance a simulation in fixed steps independently of drawing.
- [std.anim](std-anim.md) — Sample timelines or step tweens and springs.
- [std.physics](std-physics.md) — Search a planar grid and resolve crowd contacts.
- [std.audio](std-audio.md) — Work with sound samples and mix spatial voices.
- [std.web](std-web.md) — Talk to the page.

## Types and parallel work

- [std.reflect](std-reflect.md) — Inspect a type.
- [std.sync](std-sync.md) — Coordinate workers.
- [std.par](std-par.md) — Split CPU work.
- [std.gpu](std-gpu.md) — Dispatch a compute kernel.

## Put the modules together

- [Count lines from a pipe](workshop-tally.md) combines normalization, testing, sorting and a command-line interface.
- [Read a settings file](workshop-settings.md) separates file, syntax and schema errors.
- [Draw a color key](workshop-pixels.md) goes from a pixel calculation to a PNG that you can inspect.
- [Read the example projects](example-projects.md) for complete applications, with source links and a suggested starting point in each.

## Find the right version

Search the web edition by module or qualified operation, for example `fs.read_text`. Overloads and methods can share a spelling; check the receiver type. The listings are extracted from the sources used to build the book, including generic companions. If your installed compiler differs, check `ycc --version`. In a checkout use `--std=source` to test edits before rebuilding a pack.

Operations such as `println`, `len` and `map` on arrays need no import. They belong to the language or its prelude. Runtime and kernel implementation units are described separately in [Runtime and startup](compiler-runtime.md).
