# Summary

## Part I — First programs
- [Getting Started](01-getting-started.md)
- [Values, Names and Expressions](02-values-and-types.md)
- [Numbers and Conversions](numbers.md)
- [Strings and Bytes](text.md)
- [Formatting for People](formatting.md)
- [Control Flow & Expressions](03-control-flow.md)
- [Practice: Print a Ticket Total](practice-tickets.md)

## Part II — Data and functions
- [Arrays & Slices](04-arrays-and-slices.md)
- [Working with an Array](array-methods.md)
- [Records and Tuples](05-records-and-maps.md)
- [Maps](maps-and-sets.md)
- [Sets](sets.md)
- [Identity, Equality and Copies](identity.md)
- [Functions and Calls](06-functions-and-closures.md)
- [Closures and Array Pipelines](closures.md)
- [Methods, Overloads and Operators](methods.md)
- [Generic Functions and Types](generics.md)
- [Practice: Build a Reading List](practice-reading-list.md)

## Part III — Handling alternatives
- [Options and Absence](07-options-unions-and-errors.md)
- [Unions and Type Tests](unions.md)
- [Enums and Cases](enums.md)
- [Patterns and Guards](patterns.md)
- [Results and Cleanup](results.md)
- [Practice: Validate a Score Sheet](practice-scores.md)

## Part IV — Projects and systems
- [Modules and Packages](08-modules-and-packages.md)
- [Working with ycc](tools.md)
- [Read and Repair a Diagnostic](diagnostics.md)
- [Memory, Lifetimes & Regions](09-memory-and-lifetimes.md)
- [Function Promises](promises.md)
- [Threads and Coordination](10-concurrency-and-pointers.md)
- [Flags and Bit Operations](bitwise.md)
- [Layout and Pointers](layout.md)
- [Compile-Time Generation](11-metaprogramming-and-compiler.md)
- [Choosing a Target](targets.md)
- [Run a Program in a Page](web-pages.md)

## Part V — Standard library
- [Standard Library Directory](12-targets-and-stdlib.md)

## Command lines and I/O
- [std.args — Parse a command line](std-args.md)
- [std.env — Read the process environment](std-env.md)
- [std.path — Work with path names](std-path.md)
- [std.fs — Open files and directories](std-fs.md)
- [std.io — Move bytes through streams](std-io.md)
- [std.fs — Keep a Local Notebook](fs-workspace.md)
- [std.process — Run a child process](std-process.md)
- [std.ffi — Call and publish native functions](std-ffi.md)
- [std.test — Test a program](std-test.md)

## Text and data formats
- [std.utf8 — Decode Unicode text](std-utf8.md)
- [std.regex — Match byte patterns](std-regex.md)
- [std.json — Read and write JSON](std-json.md)
- [std.struct — Encode binary data](std-struct.md)
- [std.zlib — Compress and inflate](std-zlib.md)

## Numbers and algorithms
- [std.math — Choose numeric operations](std-math.md)
- [std.math — Distances and Directions](math-directions.md)
- [std.bigint — Exchange large integers](std-bigint.md)
- [std.random — Generate repeatable data](std-random.md)
- [std.sort — Order a sequence](std-sort.md)
- [std.collections — Choose a collection](std-collections.md)
- [std.algo — Search sequences and graphs](std-algo.md)

## Network programs
- [std.url — Take apart a URL](std-url.md)
- [std.net — Connect sockets](std-net.md)
- [std.http — Build HTTP requests](std-http.md)
- [std.http — Send a Request Body](http-bodies.md)
- [std.crypto — Work with digests and bytes](std-crypto.md)
- [std.x509 — Read certificates](std-x509.md)
- [std.tls — Connect over TLS](std-tls.md)

## Color, media and interfaces
- [std.color — Represent a color](std-color.md)
- [std.img — Store and encode pixels](std-img.md)
- [std.draw — Draw on an image](std-draw.md)
- [std.draw — Draw a Lighthouse](draw-picture.md)
- [std.tui — Paint a terminal](std-tui.md)
- [std.tui — Inspect Terminal Output](tui-output.md)
- [std.tui — Move a Marker with the Keyboard](tui-keys.md)
- [std.ui — Build a window](std-ui.md)
- [std.ui — Size and Arrange Elements](ui-layout.md)
- [std.ui — Input, Events and Feedback](ui-events.md)
- [std.ui — Present Data and Charts](ui-data.md)
- [std.window — Drive an event loop](std-window.md)
- [std.input — Bind controls to actions](std-input.md)
- [std.gfx — Draw indexed triangles](std-gfx.md)
- [std.spatial — Transform points and directions](std-spatial.md)
- [std.scene — Place objects and use a camera](std-scene.md)
- [std.shader — Shade a surface or sky](std-shader.md)
- [std.assets — Load a static model](std-assets.md)
- [std.viewport — Put a camera in a UI](std-viewport.md)
- [std.game — Run fixed simulation steps](std-game.md)
- [std.anim — Animate a value](std-anim.md)
- [std.physics — Find neighbors and move a crowd](std-physics.md)
- [std.audio — Work with sound samples](std-audio.md)
- [std.web — Talk to the page](std-web.md)

## Types and parallel work
- [std.reflect — Inspect a type](std-reflect.md)
- [std.sync — Coordinate workers](std-sync.md)
- [std.par — Split CPU work](std-par.md)
- [std.gpu — Dispatch a compute kernel](std-gpu.md)

## Projects with the standard library
- [Workshop: Count Lines from a Pipe](workshop-tally.md)
- [Workshop: Read a Settings File](workshop-settings.md)
- [Workshop: Draw a Color Key](workshop-pixels.md)
- [Reading the Example Projects](example-projects.md)

## Part VI — Inside the compiler
- [From Source Text to a Typed Program](compiler-front-end.md)
- [Checked Facts, Escape and Lifetime Analysis](compiler-analysis.md)
- [From Checked Expressions to Machine Code](compiler-backend.md)
- [Compiler Lab: Read Ten Small Programs](compiler-lab.md)
- [Runtime and Startup](compiler-runtime.md)
- [Lowering to WebAssembly](compiler-web.md)
- [Bootstrapping and Verifying ycc](compiler-bootstrap.md)
