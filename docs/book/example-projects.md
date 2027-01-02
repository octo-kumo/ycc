# Reading the Example Projects

The small programs in the lessons isolate one operation. The checkout's `examples/` directory shows how those operations fit together. You do not need to read a thousand-line application from the first line to the last. Find an entry point, choose one observable behavior and follow the data that produces it.

In the web and offline HTML editions, follow any source link below to read the complete file. Use the file selector to move to a sibling, then press Escape or Close to return here. To find all the files that use a particular module, choose **Examples**, select **Project sources** and search for a module such as `std.fs`. This also finds the shorter spelling `import fs;`. Check what an unqualified import resolves to in the project. Unlike the short lessons, project files can depend on one another, assets or a particular host. Read them in the book and use a checkout to build them.

Paths in this chapter start at the repository root. Use `./ycc check FILE` first. For an interactive example read the controls and exit instructions at the top of its file before starting it. For programs that write files, keep a separate working directory.

For smaller examples that isolate a single compiler pass, start with [the compiler lab](compiler-lab.md). Its ten Y files are also available in the source reader.

## Start with one file

- [examples/play/hello.y](../../examples/play/hello.y) prints a table of planets. Change a diameter. Which calculation changes the length of a bar? Which one chooses the largest planet?
- [examples/play/shapes.y](../../examples/play/shapes.y) gives different shapes a common interface. Trace one value through a [union](unions.md), a method and a match.
- [examples/play/guess.y](../../examples/play/guess.y) reads guesses. Look for the difference between an invalid line and an incorrect guess. Compare the random choice with [std.random](std-random.md).
- [examples/generic_queue.y](../../examples/generic_queue.y) uses the heap in [std.collections](std-collections.md). Follow a successful removal before reading the empty case.

Run the last one first. It needs no file, window or keyboard input.

```console
$ ./ycc run examples/generic_queue.y
urgent
background
queue is empty
```

The first two lines explain the ordering. The last line explains the contract. Change the priorities without changing the names and predict which part of the output should stay the same.

## Follow a file from open to close

Read [examples/toolkit-cli/count_bytes.y](../../examples/toolkit-cli/count_bytes.y). Find the allocation of the input buffer. The loop reuses it and adds the **actual** count, not the capacity, on every turn. Test with an input shorter than one buffer.

```sh
./ycc run examples/toolkit-cli/count_bytes.y -- VERSION
wc -c < VERSION
```

The numbers should agree. The newline in the file counts too. This program uses the module spelling of file operations. Compare it with the receiver spelling in [std.fs](std-fs.md).

Next open [examples/toolkit-cli/read_config.y](../../examples/toolkit-cli/read_config.y). Trace the difference between a file error, a JSON syntax error and a record that does not match the schema.

```sh
config=examples/toolkit-cli/data/config.json
./ycc run examples/toolkit-cli/read_config.y -- "$config"
```

For a larger command, start with [toolkit_cli.y](../../examples/toolkit-cli/toolkit_cli.y) in that same directory. Follow one option from [std.args](std-args.md) into [b64.y](../../examples/toolkit-cli/b64.y), [csvio.y](../../examples/toolkit-cli/csvio.y) or [jsonval.y](../../examples/toolkit-cli/jsonval.y). Then find the corresponding check in [selftest.y](../../examples/toolkit-cli/selftest.y). The manifest describes multiple binaries; `./ycc build examples/toolkit-cli` builds the project. Run its own tests before changing a transformation.

```sh
./ycc build examples/toolkit-cli
examples/toolkit-cli/build/toolkit selftest
```

Look for `RESULT: PASS`. To test your understanding, pick one of the small inputs in `selftest.y` and reproduce just that case using the command-line interface.

## Grow a window one behavior at a time

- [examples/ui/hello.y](../../examples/ui/hello.y): find the variable that survives the frame loop. Predict what moving it inside the loop would do.
- [examples/ui/todo.y](../../examples/ui/todo.y): follow the text input into a new task. Look at how the filtered view relates to the actual task array.
- [examples/ui/board.y](../../examples/ui/board.y): follow one card through a drag. Its position changes while its identity stays the same.
- [examples/ui/gallery.y](../../examples/ui/gallery.y): use this as a catalog. Search the file for one control from [std.ui](std-ui.md), then inspect the state just outside it.
- [examples/ui/pulse.y](../../examples/ui/pulse.y): trace a dashboard value into a chart. Separate layout, input and drawing before trying to change them.

For a single frame of the smallest program on Linux, run in a fresh working directory. Replace the two paths with absolute paths to your own checkout.

```sh
UI_SHOT=counter.png /path/to/ycc run /path/to/examples/ui/hello.y
```

This captures the initial appearance. It does not prove the button responds to input. The headless event tests in [std.ui](std-ui.md) show how to verify a click separately.

## Use a monitor inside a scene

[Evening study](../../examples/scene/main.y) uses [std.viewport](std-viewport.md) in both directions. Follow the button in [studio.y](../../examples/scene/studio.y) to the lamp, then stand up the book. The book hides the button but leaves the slider usable. Why should a drag that began on the slider continue when you move off the monitor?

On Linux with EGL/GLES 3, run `./ycc run examples/scene/main.y` on X11, or use `./ycc run examples/scene/main.y -- --capture study.png` for a single offscreen frame. The [room test](../../test/scene/room.y) sends window events and checks the light on the desk.

## Look below a widget

- [examples/play/poster.y](../../examples/play/poster.y) draws and saves an image. Find the transition from [drawing operations](std-draw.md) to encoded bytes.
- [examples/play/plasma.y](../../examples/play/plasma.y) updates pixels over time. Find which variables determine the color at a fixed location.
- [examples/paint/paint.y](../../examples/paint/paint.y) keeps a canvas across frames and supports editing and file output. Find the point where an operation becomes undoable. Read the project's README for the headless tool checks.
- [examples/x11/x11.y](../../examples/x11/x11.y) works directly with X11. Compare the responsibilities of [xwire.y](../../examples/x11/xwire.y), [gfx.y](../../examples/x11/gfx.y), [scene.y](../../examples/x11/scene.y) and [check.y](../../examples/x11/check.y) with what a higher-level window library handles for you.

## Separate simulation from presentation

- [examples/play/snake.y](../../examples/play/snake.y) is a small keyboard-driven [terminal](std-tui.md) program. Identify one state update that needs no terminal.
- [examples/life/life.y](../../examples/life/life.y) separates the grid rules ([sim.y](../../examples/life/sim.y)) from loading patterns ([rle.y](../../examples/life/rle.y)) and the interactive controls.
- [examples/cube/cube.y](../../examples/cube/cube.y) turns vertices into screen coordinates. Find the frame number used for orientation before following how a point reaches the screen.
- [examples/donut/donut.y](../../examples/donut/donut.y) separates geometry ([torus.y](../../examples/donut/torus.y)) and plain text output ([textout.y](../../examples/donut/textout.y)). Compare the geometry with the cube.
- [examples/mandelbrot/mandelbrot.y](../../examples/mandelbrot/mandelbrot.y) separates numerical work ([mandel.y](../../examples/mandelbrot/mandel.y)), rendering ([render.y](../../examples/mandelbrot/render.y)) and text output ([textout.y](../../examples/mandelbrot/textout.y)). Start with one pixel rather than the whole frame.
- [examples/raytracer/raytracer.y](../../examples/raytracer/raytracer.y) uses [scene.y](../../examples/raytracer/scene.y) to represent a scene, [sink.y](../../examples/raytracer/sink.y) to present the result and [check.y](../../examples/raytracer/check.y) to verify it. Try tracing one ray through the functions.

Several of the programs carry their own fixed-point helpers. Compare the `fx.y` files in [cube](../../examples/cube/fx.y), [donut](../../examples/donut/fx.y), [life](../../examples/life/fx.y), [mandelbrot](../../examples/mandelbrot/fx.y) and [raytracer](../../examples/raytracer/fx.y). Pick one calculation and identify the scale that lets an integer represent a fraction. These are local files, not another standard module.

Some terminal programs provide a finite, noninteractive mode. For instance, this prints one frame and stops:

```sh
./ycc run examples/cube/cube.y -- --frames 1 --no-tty
```

Compare this output with a second run before changing the program. Capturing a fixed frame makes two versions easier to compare than watching two running programs.

## Compare sequential and parallel work

Start with [examples/play/threads.y](../../examples/play/threads.y). It compares a sequential count with the sum of worker results. The times can change from run to run. The counts should agree.

Then look at [examples/perft/perft.y](../../examples/perft/perft.y). The board and move rules live in [chess.y](../../examples/perft/chess.y). The main file divides work among threads. [queue_test.y](../../examples/perft/queue_test.y) tests the work distribution separately. Read it to see why checking only the final total can make a scheduling error hard to locate.

## Follow other data paths

- [examples/editor/editor.y](../../examples/editor/editor.y) ties together buffer operations ([buf.y](../../examples/editor/buf.y)), input modes ([modes.y](../../examples/editor/modes.y)), presentation ([screen.y](../../examples/editor/screen.y)) and checks ([check.y](../../examples/editor/check.y)). Follow a single insertion from a key to a changed line.
- [examples/httpsrv/httpsrv.y](../../examples/httpsrv/httpsrv.y) has a server ([srv.y](../../examples/httpsrv/srv.y)), client ([httpc.y](../../examples/httpsrv/httpc.y)) and dashboard ([dash.y](../../examples/httpsrv/dash.y)). Read one exchange alongside [std.net](std-net.md) and [std.http](std-http.md). Running it requires local sockets.
- [examples/play/page.y](../../examples/play/page.y) needs a browser host and requests page data. Separate the host operations from [JSON](std-json.md) handling. See [std.web](std-web.md) before building a page.
- [examples/play/tune.y](../../examples/play/tune.y) uses [std.audio](std-audio.md) and [std.random](std-random.md). Look for the distinction between generating samples and handing them to an output device.
- [examples/bignum/bignum.y](../../examples/bignum/bignum.y) implements a calculator on a local integer library ([bn.y](../../examples/bignum/bn.y)). Its [check.y](../../examples/bignum/check.y) verifies arithmetic properties. Do not confuse the example's representation with the language's built-in [bigint](std-bigint.md).
- [examples/badapple/badapple.y](../../examples/badapple/badapple.y) embeds a data file and manages storage explicitly. Look at the first line. The compiler needs a file named `t80` next to the source **at build time**, not when the executable starts. That data is not distributed with the checkout or the book. Treat this as a reading example unless you already have it.
- [examples/ouroboros/relay.y](../../examples/ouroboros/relay.y) is a source-generation puzzle involving several languages. Compare its explicit construction of text with [compile-time generation](11-metaprogramming-and-compiler.md).

**An exercise with any of these programs.** Choose one externally visible result. Write down where its input comes from, the last function that changes it and the first operation that displays it. Then reproduce just the middle step in a small program with fixed input. That is often the shortest route to a useful test.
