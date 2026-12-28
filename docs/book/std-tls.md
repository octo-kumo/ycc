# std.tls — Connect over TLS

Use TLS for a byte-stream protocol that needs a verified connection. For HTTP over TLS prefer [std.http](std-http.md); it also understands HTTP framing, redirects and body limits.

## Describe the connection

```y,runnable
import std.tls;
let opts: tls.Opts = { timeout: 5, alpn: "http/1.1" }
println(opts.alpn ?? "not specified")
```

```output
http/1.1
```

ALPN describes an application protocol offered during negotiation. Constructing options does not open a connection. The timeout is in seconds. Leave certificate verification enabled. If a deployment uses a private trust root, supply the appropriate PEM anchors.

## Connect and close

This local client takes the name of a TLS service you operate. It is compiled but not connected during the book checks. Run it with `ycc run inspect.y -- HOSTNAME`, substituting the service's actual DNS name.

```y,check
import std.tls;
def inspect(host: str) -> void {
    match tls.connect(host, 443, { timeout: 5 }) {
        { error: e } => eprintln(e.operation, ": ", e.code),
        { value: conn } => {
            println("negotiated: ", conn.alpn)
            if let { error: e } = conn.close() { eprintln(e.code) }
        }
    }
}
if argv().length == 2 { inspect(argv()[1]) }
```

Use the host name, not an entire URL. A verified connection owns the underlying socket. The negotiated protocol can be empty. A successful connection does not mean the peer will send a greeting immediately; that depends on the application protocol.

## Transfer application data

Use `conn.reader()` and `conn.writer()` like other [streams](std-io.md). Keep them inside the lifetime of the connection. A low-level read or write returns a byte count, not a complete protocol message. Inspect `tls.failure(conn)` for a recorded problem. Close the connection even if parsing the application data fails.

The client uses the system trust store by default. Check the host name, clock and trust configuration when verification fails. See [std.x509](std-x509.md) for the scope of the certificate checks.

## Exchange two bytes with a test service

Use a local TLS service you operate on `localhost:8443` that reads exactly `OK` and echoes those two bytes. It must present a certificate for `localhost`. Put the public trust anchor for that service in `roots.pem` in the working directory. This service speaks the two-byte exercise protocol, **not** HTTP.

```y,check
import std.fs;
import std.io;
import std.tls;
def echo() -> Result<[byte], io.Error> {
    let roots = try fs.read_text("roots.pem", 1048576)
    let conn = try tls.connect("localhost", 8443, {
        anchors: roots, timeout: 5
    })
    defer conn.close()
    try conn.writer().write_all(b"OK")
    conn.reader().read_exact(2)
}
match echo() {
    { value: reply } => println(reply == b"OK"),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

Start at the bottom of `echo`. The last two lines use exactly the same stream operations as [a plain socket](std-net.md). The caller owns the connection from the moment `connect` succeeds. A failed write returns early but still runs the deferred close. A complete round trip prints `true`.

Run this from a directory without `roots.pem` to test the first failure path. No connection is attempted. A missing file is different from supplying a readable bundle that cannot establish trust. Correct the configuration rather than switching verification off.
