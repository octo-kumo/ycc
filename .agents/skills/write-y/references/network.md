# Networking

See [I/O](io.md) for `io.Error`, streams and byte limits.

## HTTP

```y
import std.http;
import std.io;
def fetch(url: str) -> Result<str, io.Error> {
    let res = try http.get(url, { timeout: 5, redirects: 2 });
    if res.status != 200 {
        res.close();
        return { error: { operation: "HTTP status", code: res.status } }
    }
    res.text(1048576)
}
if len(argv()) == 2 { println(fetch(argv()[1])) }
```

- `http.get(url,opts)`, `head`, `delete`, `post(url,body,opts)`, `put`, `patch`, `request(method,url,opts)` → `Result<http.Response, io.Error>`. Options optional, e.g. `{headers: {"accept": "application/json"}}`. Body is str. Keep TLS verification on. Supply PEM `anchors` for custom roots.
- `Response` has `status`, `reason`, lowercase `headers` map, `size` (`long?`), `url`, `body` (`io.Reader`). Methods: `res.text(limit)`, `res.read(limit)` consume **and close**, returning `Result<str | [byte], io.Error>`. Use `res.discard()` to close without reading (e.g. after inspecting a redirect when `redirects: 0`). For reuse `let s = http.session({base: base});`, `defer s.close();`, `s.get("/items")`.
- `http.get`, `tls.connect`, `net.connect` and `crypto` hashing work under `--gc=never` inside a `region`.
- `import std.url;` gives `url.parse(text)`, `base.resolve(ref)` → `Result<url.Url, url.Error>` (`secure`, `host`, `port`, `path`). `u.format()`, `u.authority()`, `u.origin()` rebuild.
- HTTP server helpers live in `std.http`: `http.serve(8080, head => http.response(200,"ok"), max_requests: 1)` → `Result<void, io.Error>`. Blocking, handler gets request headers and returns a complete response. For bodies use `http.read_head(reader,limit)` → `Result<http.RequestHead, io.Error>`. Consume `.remainder` before reading more.

## Streams

- `net.connect(host,port,timeout: 5)` (IPv4, seconds), `net.listen(port)` (all interfaces), `listener.accept()`, `net.connect_unix(path)` (local socket) → `Result<net.Socket, io.Error>`. `defer s.close();`. `s.reader()`, `s.writer()` borrow. `s.wait_readable(ms)` → `Result<bool, io.Error>`. `net.serve(port,handler)` loans each socket sequentially, false stops.
- `tls.connect(host,443)` → `Result<tls.Conn, io.Error>`. Methods: `c.reader()`, `c.writer()`, `c.close()`. Certificates are checked against the system roots (Linux PEM bundles or the Windows `ROOT` certificate store), including key usage and name constraints, not revocation. `struct.hex(crypto.sha256(data))` takes bytes. `crypto.hash_digest(h, data)` hashes with `h`'s algorithm without an indirect call. `crypto.random_bytes(n)` → `Result<[byte], crypto.Error>`.
