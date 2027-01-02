# std.web — Talk to the page

An application running in a page has a JavaScript host. `std.web` is the bridge to the surrounding page, not a socket library. Code can import it on other targets too. Follow [Run a Program in a Page](web-pages.md) for a local server, URL arguments and a complete web build.

## Detect the host

```y,runnable
import std.web;
if web.available() {
    println(web.platform())
} else {
    println("no web host")
}
```

A local native run takes the second branch. Check capabilities before relying on them. A web target can run under Bun as well as in a page; `web.platform()` returns `"bun"` or `"browser"` respectively. A web host does not necessarily imply a visible window.

## Read a page parameter

```y,runnable
import std.web;
let theme = web.param("theme") ?? "light"
println(theme)
```

Build a site as described in [Choosing a target](targets.md) and open its URL with `?theme=dark`. A missing parameter selects the default. A present empty string is a separate value. The embedded book sandbox has its own host, not necessarily the enclosing page's URL.

## Request a page resource

Build this example for the web. Serve a local `message.txt` alongside the generated site and inspect the host log.

```y,web
import std.web;
if let some(body) = web.fetch("message.txt") {
    web.log(from_bytes(body))
} else {
    web.log("message unavailable")
}
```

The result is optional bytes. An empty file is different from a missing result. Choose a decoder appropriate to the content. A page request depends on browser access rules, unlike a direct filesystem read in a desktop process.

## Ask the page to open a link

Use `web.open_url(url)` in response to a user's action, not on every frame. It returns a Boolean. If the browser refuses to open a tab or the operation is missing, the result is false. Keep the destination visible so the reader can choose what to do next. A true result is not a report of the destination page's HTTP status.

## Keep files

Files under `$HOME` live in the browser's storage and outlast the tab; anything written elsewhere is gone when it closes. A write returns before the browser has stored it. Wait with `web.persist()` before telling the user that their work is saved:

```y,check
import std.web;
import std.env;
import std.fs;
def save(text: str) -> bool {
    let some(home) = env.get("HOME") else { return false }
    fs.write_text(home + "/notes.txt", text) is Ok<long> && web.persist()
}
```

False means the work lasts only as long as the page: the browser blocks storage, or the disk is full. A failed write is tried again with the next one. Off the web `persist` is always false, so ask only when `target.os == "web"`.

`web.download(name, data)` hands bytes to the browser as a file for the user to keep.

## Look up a string-valued operation

```y,runnable
import std.web;
let handle = web.sym("web.platform")
if handle == 0 {
    println("no platform operation")
} else {
    println(web.call_str(handle, []) ?? "no answer")
}
```

This spells out the two steps behind `web.platform()`. There is no operation to call when the handle is zero. Otherwise the empty list supplies no application arguments and `call_str` manages the output buffer. A host can implement a custom operation using the same convention.

## Expose a host operation

For a custom host, `sym` looks up an operation by name. Zero means unavailable. `call` takes a handle and integer arguments; `call_str` handles the string-result convention. Prefer the named helpers when one already exists. Keep any JavaScript passed to `eval` under application control, not derived from page parameters.

## Read the page example

[The page program](../../examples/play/page.y) first checks for a web host. Find the call that writes to the browser log rather than standard output. For an offline exercise, replace the external request with a local resource as above, and use fixed JSON when testing the field lookup.
