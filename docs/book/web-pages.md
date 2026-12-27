# Run a Program in a Page

The [target overview](targets.md) showed how to make a page. Now give the program an input. There are three different places it might come from: the page address, a file included at build time, or a request made while the program runs. Try them separately. These examples need a page of their own, not the Handbook's editor.

## Serve a small program

Start in an empty directory. Save this program as `welcome.y`. As in a command-line program, argument zero is not one of the user's inputs.

```y,web
for name in argv()[1:] {
    println("hello, ", name)
}
```

```sh
ycc --target=web -o welcome welcome.y
python3 -m http.server --bind 127.0.0.1 --directory welcome 8000
```

Keep the server running while you use the page. Open `http://127.0.0.1:8000/`. There is no greeting yet. No names were supplied, so the loop made zero visits. Look in the server's terminal: it served both the page and the WebAssembly module. Leave that terminal available to stop the server with Ctrl+C.

## Supply one argument

Append `?arg=Ada` to the page address and load it again. This time you should see `hello, Ada`. The page puts each `arg` value into the program's argument list. Try two of them:

```text
http://127.0.0.1:8000/?arg=Ada&arg=Jo%20Lee
```

```console
hello, Ada
hello, Jo Lee
```

The encoded space `%20` belongs to the second name. It does not start a third argument. A query field such as `theme=dark` does not add an argument either. Read that kind of setting with `web.param` instead, as in [std.web](std-web.md).

## Fix the input at build time

Stop the server. Keep `welcome.y` unchanged. This time supply one name in the build command and turn off the page's extra arguments.

```sh
ycc --target=web --web=args=Sam --web=url_args=false -o fixed welcome.y
python3 -m http.server --bind 127.0.0.1 --directory fixed 8000
```

Reload the address with both names. Only `hello, Sam` should appear. You changed the host configuration, not the Y loop. If you want the program to wait for the visitor, add `--web=start=click` and rebuild. A Start button should now appear. Stop the server before starting the next one.

## Bundle an input file

Save this second program as `card.y`. Put the single line `Welcome to the garden` in `greeting.txt` beside it.

```y,web
import std.fs;
match fs.read_text("greeting.txt", 256) {
    { value: text } => print(text),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```sh
ycc --target=web --web=files=greeting.txt -o card card.y
python3 -m http.server --bind 127.0.0.1 --directory card 8000
```

Visit the root address without a query string. You should see the contents of the file. Alongside `index.html` and `card.wasm` the compiler wrote `files.bin`. The browser host loads the bundle into a virtual filesystem. The working directory there is `/app`. So the relative read asks for `/app/greeting.txt`, not a path on the visitor's computer.

Edit the source copy of `greeting.txt` and reload without rebuilding. The result stays the same. Rebuild, then reload. Only now should the text change. Compare this with [embedding a constant](08-modules-and-packages.md): the file here is opened through `std.fs` in the running program. It can still cause a read error.

## Fetch instead of bundling

Use the `web.fetch` example from [std.web](std-web.md) when the server should supply a resource **at run time**. Put `message.txt` alongside the generated `index.html`. A request for `message.txt` is a request relative to the page URL. It is not a read from `/app`. Inspect the browser's developer console for `web.log` and the network panel for the request.

Try the same change as above: edit the served text file without rebuilding the Y program. Reload with the browser cache disabled. Now the change can be visible on the very next request.

## Save a repeatable build

Stop the server. Back in the directory containing `card.y` and `greeting.txt`, create `y.toml`. Only the card is part of this build.

```toml
[package]
name = "cards"

[bin]
card = "card.y"

[web]
title = "Garden"
console = "show"
persist = "none"
files = ["greeting.txt"]
```

```sh
ycc build --target=web
```

Serve `build/web/card`. The title is now Garden. The console setting makes the output panel visible. The files setting is the manifest form of the command-line option. The persistence setting keeps this example independent of previous runs.

For an application that saves work, choose `persist = "home"` and a stable `id`. The page host uses browser storage for files in `/home/web` when available. A new program ID or browser origin can have a different store. Do not rely on changes in `/app` being saved when the page closes.

## Hand over a single file

```sh
ycc build --target=web --web=single=true
```

Open `build/web/card.html` directly in a suitable browser. The module, host and file bundle are in that one document. You no longer need a running server for the garden card. A single HTML file does **not** make a program using `web.fetch` independent of its server.

## Diagnose a blank page

- Check whether a Start button is waiting. With automatic start, a program can finish without producing any output.
- If a module or file is missing, check the path served by the HTTP server. Copy the whole generated directory, not only `index.html`.
- For a text program, set `console = "show"`. A window normally uses the page for its canvas. `canvas = "fit"` and `canvas = "fixed"` choose how it occupies that space. `zoom` and `smooth` control presentation rather than the number of arguments or file contents.
- For a repeatable console test, add `?ytest=1`. On completion the page title starts with `YDONE status=` and includes standard output encoded in Base64. Test mode skips the manual Start button. Test the button separately.
- To understand why a module needs this host, see [Lowering to WebAssembly](compiler-web.md).
