# std.net — Connect sockets

A socket carries bytes. It does not know whether they represent lines, records or messages. Both endpoints must agree about the boundary between messages. Use [std.http](std-http.md) instead when the protocol is HTTP.

## Recognize an address

```y,runnable
import std.net;
println(net.is_quad("127.0.0.1"))
println(net.is_quad("localhost"))
```

```output
true
false
```

The first text is a dotted IPv4 address. The second is a name. A syntax check does not contact a server. `resolve` asks for addresses and returns a result because name resolution can fail.

## Resolve a numeric address offline

```y,runnable
import std.net;
match net.resolve("127.0.0.1") {
    { value: addresses } => {
        for address in addresses { println(address) }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
127.0.0.1
```

A numeric address is the simplest case: no DNS query is needed. The result is still a list with one string. Do not assume a fixed length for a host name. `resolve_with` selects a particular DNS server and port instead of using the normal resolver path.

## Connect to your own service

This local client expects a test service you control on port 9000 that sends a two-byte greeting. It is compiled, not run, by the book checks.

```y,check
import std.net;
import std.io;
def greeting() -> Result<[byte], io.Error> {
    let socket = try net.connect("127.0.0.1", 9000, timeout: 3)
    defer socket.close()
    socket.reader().read_exact(2)
}
match greeting() {
    { value: data } => println(from_bytes(data)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

A successful connect owns a socket. The reader borrows it. `read_exact` handles partial transfers but still fails if the peer closes before sending two bytes. A write can also be short; use `socket.writer().write_all(data)` for a complete buffer.

## Wait for readiness

`set_timeout` takes seconds; `wait_readable` takes milliseconds. The latter returns a result containing a Boolean. A timeout is a successful false, not the same as a failed socket operation. Readiness does not guarantee a complete message or even a nonempty read.

## Accept one connection

The following is the matching server. Run only in an isolated local test environment: `listen` binds on all interfaces, not just the loopback address. Start the server first and the client in a second terminal.

```y,check
import std.net;
import std.io;
def serve_once() -> Result<long, io.Error> {
    let listener = try net.listen(9000)
    defer listener.close()
    let peer = try listener.accept()
    defer peer.close()
    peer.writer().write_all(b"OK")
}
match serve_once() {
    { value: n } => println(n, " bytes"),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

The listener and the accepted socket are separate resources. The client should print `OK`. For sequential service, `net.serve` lends one peer at a time and stops when its callback returns false. For a local Unix socket use `connect_unix` with the endpoint path.

## Let the system choose a port

Two copies of the same example cannot usually bind the same address and port. A listener can ask for an available port by specifying zero. As before, use an isolated test environment: this is still a real listener on all interfaces.

```y,check
import std.net;
match net.listen(0) {
    { value: listener } => {
        defer listener.close()
        match listener.local_port() {
            { value: port } => println("listening on ", port),
            { error: e } => eprintln(e.operation, ": ", e.code)
        }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

The printed port need not be the same on a second run. This program exits without accepting a client. Closing the listener releases the port. To use this technique in the greeting server, print the port **before** calling `accept` and pass that number to the client while the listener is still open.

## Lend a socket to one callback

Use a **different** port for this exercise. Like `listen`, `serve` binds on all interfaces. Run the two programs only on an isolated test network. Start this one first. It sends a single byte so that the result of one low-level transfer is easy to interpret.

```y,check
import std.net;
let failed = net.serve(9001, peer => {
    let sent = peer.write(b"!", 0, 1)
    if sent != 1 { eprintln("send: ", sent) }
    false
}, timeout: 3)
if let { error: e } = failed { eprintln(e.operation, ": ", e.code) }
```

The callback borrows `peer`. `serve` closes it after the callback returns. Here `false` means **stop serving normally**, not “the write failed”. The callback reports any write problem itself. With larger buffers you would need to handle short writes.

## Wait for the first byte

Run this in a second terminal while the preceding server is waiting.

```y,check
import std.net;
import std.io;
def receive() -> Result<void, io.Error> {
    let socket = try net.connect("127.0.0.1", 9001)
    defer socket.close()
    try socket.set_timeout(3)
    let ready = try socket.wait_readable(1000)
    if !ready {
        println("timeout")
        return;
    }
    let buf = io.buffer(1)
    let n = socket.read(buf, 0, 1)
    if n < 0 { fail io.error("receive", n) }
    if n == 0 { println("closed") } else { println(from_bytes(buf)) }
}
if let { error: e } = receive() { eprintln(e.operation, ": ", e.code) }
```

Expect `!`. The one-second wait and the three-second socket timeout are **different limits**. To observe a clean end instead, run the pair on an unused port with a server callback that simply returns `false`. A close can make the socket ready; the read distinguishes it from data.

## Change the transport without changing the read

A local Unix-domain service uses a filesystem name instead of an IP address and port. This client expects a service you control at `greeting.sock` in the current directory. Like the first server above, it must send two bytes.

```y,check
import std.net;
import std.io;
def local_greeting() -> Result<[byte], io.Error> {
    let socket = try net.connect_unix("greeting.sock")
    defer socket.close()
    try socket.set_timeout(3)
    socket.reader().read_exact(2)
}
match local_greeting() {
    { value: data } => println(from_bytes(data)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

A regular file with that name is not a socket. Without a listening service, expect a connection error. The stream and cleanup code do not need to know how the connection was made.

## Reject a resolver address before making a query

```y,runnable
import std.net;
import std.io;
if let { error: e } = net.resolve_with("example.test", "localhost", 53) {
    println(e.operation)
    println(e.code == io.INVALID)
}
```

```output
DNS server
true
```

The second argument must itself be a numeric IPv4 address. This call stops before sending any query. It tests the **configuration**, not whether `example.test` has an address. For ordinary name lookups use `resolve`.

## Find the transport boundary

[The X11 client](../../examples/x11/xwire.y) can use a local Unix socket or a network connection. Compare the two connection calls and find where their results first have the same type. The code after that point can exchange bytes without choosing a transport again.
