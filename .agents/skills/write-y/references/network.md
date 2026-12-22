# Networking

Use `--gc=auto` for allocating callbacks. See [I/O](io.md) for io.Err, streams and byte limits.

## HTTP

```y
// --gc=auto
import std.http;
import std.io;
def fetch(url: str) -> io.TextResult {
    let res = try http.get(url, { timeout: 5, redirects: 2 });
    if res.status != 200 {
        res.close();
        return io.error("HTTP status", res.status)
    }
    http.text(res, 1048576)
}
if len(argv()) == 2 { println(fetch(argv()[1])) }
```

- `http.get(url,opts)`, `head`, `delete`, `post(url,body,opts)`, `put`, `patch`, `request(method,url,opts)` → http.Received | io.Err. Options optional, e.g. `{headers: {"accept": "application/json"}}`. Body is str. Keep TLS verification on. Supply PEM `anchors` for custom roots.
- Received.value has status, reason, lowercase headers map, size (long?), url, body (io.Reader), close. Check HTTP status separately. `http.text(res,limit)`/`read` consume **and close**, returning io.TextResult/BytesResult. If streaming or skipping, close explicitly. For reuse `let s = http.session({base: base});`, `defer s.close();`, `s.get("/items")`.
- `import std.url;` gives `url.parse(text)`, `url.resolve(base,ref)` → url.Parsed (.value has secure, host, port, path) | url.Err (.error is str). `url.format(u)` rebuilds.
- `import std.http_server as srv;` then `srv.serve(8080, head => srv.response(200,"ok"), max_requests: 1)` → io.Error?. Blocking, handler gets request headers and returns a complete response. For bodies use `srv.read_head(reader,limit)` → srv.Received | io.Err. Consume .value.remainder before reading more.

## Streams

- `net.connect(host,port,timeout: 5)` (IPv4, seconds), `net.listen(port)` (all interfaces), `net.accept(listener)`, `ipc.connect(path)` (local socket) → net.Connected | io.Err. Own .value, `defer net.close(s);`. `net.reader(s)`, `net.writer(s)` borrow. `net.wait_readable(s,ms)` → net.Ready (.value bool) | io.Err. `net.serve(port,handler)` loans each socket sequentially, false stops.
- `tls.connect(host,443)` → tls.Connected | io.Err. Use `tls.reader(c)`, `tls.writer(c)`, `tls.close(c)`. Certificates are checked against the system roots, including key usage and name constraints, not revocation. `crypto.hex(crypto.sha256(data))` takes bytes. `crypto.random_bytes(n)` → crypto.Bytes | crypto.Failure.
