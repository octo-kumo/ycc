# std.http — Build HTTP requests

An HTTP exchange can succeed as a transport operation and still return status 404. Check the result first, then the status, then decide how to consume the body. Use [std.web](std-web.md) for requests made through the browser host.

## Construct a response offline

```y,runnable
import std.http;
let reply = http.response(200, "hello")
println(reply.lines()[0])
```

```output
HTTP/1.1 200 OK
```

A response begins with a status line. This helper produces a complete response, not just the body. Inspect the other lines to see the separation between the headers and the text.

## Keep bytes after the request head

Use an in-memory reader so that the head and the first body bytes arrive together. No server is involved.

```y,runnable
import std.http;
import std.io;
let wire = b"POST / HTTP/1.0\r\nContent-Length: 2\r\n\r\nOK"
let pos = 0
let src: io.Reader = {
    read: (buf, offset, count) => {
        let n = min(count, wire.length - pos)
        for i in 0..n { buf[offset + i] = wire[pos + i] }
        pos += n
        n
    }
}
match http.read_head(src) {
    { value: req } => println(from_bytes(req.remainder)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
OK
```

The reader supplies the whole message. The parser stops at the blank line. If you discarded `remainder` and immediately read another two bytes, the stream would already be at the end. Try replacing `count` in the call to `min` with `min(count, 1)`. The head now ends on a read boundary; the two bytes are still waiting in the reader.

## Leave the body off a HEAD reply

A client can ask just for the headers. For this request we want the **same** length we would advertise for a GET, but no body. Building a response from the empty string would announce the wrong length. Instead, remove the body after forming the reply.

```y,runnable
import std.http;
let body = "hello"
let reply = http.response(200, body)
let headers = reply[:reply.length - body.length]
println(headers.lines()[1])
println(headers.ends_with("\r\n\r\n"))
```

```output
Content-Length: 5
true
```

The last four bytes are the end of the last header and an empty line. There is no `hello` after that. Change the body text and check the reported byte count.

## Serve three requests

Use an isolated development environment and an unused port. This example listens on **all interfaces**. Save it as `server.y` and start it in one terminal with `ycc run server.y`. In a second terminal run the next three clients, once each, against the same server. This avoids having to rebind the port after every request.

```y,check
import std.http;
if let { error: e } = http.serve(8080, head => {
    let body = "hello"
    let reply = http.response(200, body)
    if head.starts_with("HEAD ") {
        reply[:reply.length - body.length]
    } else {
        reply
    }
}, max_requests: 3) {
    eprintln(e.operation, ": ", e.code)
}
```

The handler receives the request head and returns a complete reply. This small example handles GET and HEAD for the same fixed resource. It has no routing. If you see a `bind` error, the port may still be in use. Pick another unused port and change it in the server **and** its clients.

The handler does not read a request body. For a body-bearing request, `http.read_head` returns a `RequestHead` with `head` and `remainder`. Consume bytes in `remainder` before reading more: the read that completed the headers may already have taken some body bytes.

## Fetch bounded text

Save the first client as `get.y`. Run `ycc run get.y` while the server waits in the other terminal.

```y,check
import std.http;
import std.io;
def fetch(target_url: str) -> Result<str, io.Error> {
    let res = try http.get(target_url, { timeout: 5, redirects: 0 })
    if res.status != 200 {
        res.discard()
        return { error: { operation: "HTTP status", code: res.status } }
    }
    res.text(4096)
}
match fetch("http://127.0.0.1:8080/") {
    { value: text } => println(text),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

A successful call should print `hello`. The example chooses the status as the primary error if the server did not return 200. `discard` closes an unwanted body. `text` and `read` consume the remaining body and close it, even on a limit error. Do not read the same response twice.

## Inspect headers without downloading a body

Leave the same server running. Save the second client as `head.y` and run `ycc run head.y`. This time we only need the size.

```y,check
import std.http;
match http.head("http://127.0.0.1:8080/") {
    { value: res } => {
        println(res.headers["content-length"] ?? "unspecified")
        if let { error: e } = res.discard() { eprintln(e.code) }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

The result is `5`, not `hello`. Response header names are lowercase. `size` is optional: not every response announces a length. Even when present, impose your own limit when reading. `url` records the resulting URL after any followed redirects.

## Share settings

Save the third client as `session.y` and run `ycc run session.y`. This one asks for the status, not the body.

```y,check
import std.http;
def inspect() -> void {
    let session = http.session({ base: "http://127.0.0.1:8080" })
    defer session.close()
    match session.get("/") {
        { value: res } => {
            println(res.status)
            if let { error: e } = res.discard() { eprintln(e.code) }
        },
        { error: e } => eprintln(e.code)
    }
}
inspect()
```

The client should print `200`. After this third exchange the server should return to the shell. Another client would now need another server.

A session can hold common headers, timeouts and a base address across requests. Complete each exchange before expecting a connection to be reused. For requests with a text body, `post`, `put` and `patch` take the body after the target. `delete` sends a DELETE request to the target. The general `request` accepts the method explicitly. Use verified HTTPS for remote traffic.

## Handle a socket you already own

If your program already accepted a socket, do not start another listener to handle it. `http.handle(peer, handler)` reads a request head from that socket, calls your handler and writes the reply. The caller still owns the socket. For example, here is how to choose the port and handle one request. Use the same isolation as for `serve`.

```y,check
import std.http;
import std.io;
import std.net;
def one_request() -> Result<void, io.Error> {
    let listener = try net.listen(0)
    defer listener.close()
    let port = try listener.local_port()
    println("listening on ", port)
    let peer = try listener.accept()
    defer peer.close()
    http.handle(peer, head => http.response(200, "hello"))
}
if let { error: e } = one_request() { eprintln(e.operation, ": ", e.code) }
```

Replace `8080` in `get.y` with the reported port. Expect the same `hello`. Use `read_head` directly instead of `handle` if you also need to read a body.

Next, [send a request body](http-bodies.md). Start by reassembling two bytes in memory, then see what changes for a request with a body and one without.

## Check the body and the status independently

In [the HTTP example](../../examples/httpsrv/httpsrv.y), find `http.get(url)` and read just that match. The caller checks for a response, reads a bounded body and compares the actual byte count with the announced length. Which of those checks would a test of `status == 200` alone miss?
