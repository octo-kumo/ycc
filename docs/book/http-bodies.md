# std.http — Send a Request Body

The [first server](std-http.md) needed only the request head. This time, send a small label in the body. Our local demonstration returns the method and the label it saw. It stores nothing. Even the request named `DELETE` changes no data.

We will practice the one part that is easy to get wrong: a read can cross the boundary between the head and the body. Then we will try one method at a time against a single server.

## Count the missing bytes

Suppose both ends agreed that the label occupies exactly two bytes. After reading the head, `http.read_head` might already have received zero, one or two bytes of the label.

```y,runnable
let prefixes = [b"", b"O", b"OK"]
for prefix in prefixes {
    println(2 - prefix.length)
}
```

```output
2
1
0
```

These are the numbers of bytes we must still read, not the sizes of the messages. Asking for two more bytes every time could block while the client waits for its answer.

## Reassemble the label

Here is the middle case without any networking. The first byte is already in the parser's remainder. The reader has only the last byte. We construct it from the same [stream interface](std-io.md) as a real socket.

```y,runnable
import std.io;
let prefix = b"O"
let unread = b"K"
let pos = 0
let src: io.Reader = {
    read: (buf, offset, count) => {
        if count == 0 || pos == unread.length { return 0 }
        buf[offset] = unread[pos]
        pos += 1
        1
    }
}
match src.read_exact(2 - prefix.length) {
    { value: rest } => println(from_bytes(prefix + rest)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
OK
```

Try `b""` as the unread part. The result must now be an error: a short label is not the same thing as a complete empty label. Next put both bytes in `prefix`. No additional read should be necessary.

## Serve the five test requests

Use two terminals on an **isolated test network**. Like the earlier listener, this one binds on all interfaces. Use an unused port and change it in every listing if necessary. Save the next program as `labels.y` and run `ycc run labels.y` once.

This test peer understands **only these five clients**, one request per connection. The three clients carrying labels send exactly two bytes. The other two send none. This fixed contract is not a parser for arbitrary HTTP bodies, chunked requests or pipelining.

```y,check
import std.http;
import std.io;
import std.net;
def reply(peer: net.Socket) -> Result<void, io.Error> {
    let src = peer.reader()
    let req = try http.read_head(src, 4096)
    let method = req.head.split(" ")[0]
    let has_label = method in ["POST", "PUT", "PATCH"]
    let size = if has_label { 2 } else { 0 }
    let prefix = req.remainder
    if prefix.length > size { fail io.error("label", io.LIMIT) }
    let rest = try src.read_exact(size - prefix.length)
    let body = method + ":" + from_bytes(prefix + rest)
    try peer.writer().write_all(bytes(http.response(200, body)));
}
let left = 5
let failed = net.serve(8081, peer => {
    if let { error: e } = reply(peer) { eprintln(e.operation, ": ", e.code) }
    left -= 1
    left > 0
}, timeout: 5)
if let { error: e } = failed { eprintln(e.operation, ": ", e.code) }
```

Read `reply` first. The size check goes **before** the subtraction. After that check the only new operation is turning the complete label into a reply. The outer callback counts connections. It returns false after the fifth. A client that fails after connecting still uses up one turn.

## Submit a label with POST

Run each client once in the second terminal. Keep the addresses pointed at the test server. Save this one as `post.y`.

```y,check
import std.http;
match http.post("http://127.0.0.1:8081/label", "OK") {
    { value: res } => {
        println(res.status)
        match res.read(64) {
            { value: data } => println(from_bytes(data)),
            { error: e } => eprintln(e.operation, ": ", e.code)
        }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```console
$ ycc run post.y
200
POST:OK
```

The request carried two bytes. The reply was longer: the server prefixed its method. `res.read(64)` consumes the response **as bytes** with an upper bound. We convert them only because this particular server sends text. A peer that does not send the promised body can produce an error after the status has already arrived.

## Request a replacement with PUT

```y,check
import std.http;
match http.put("http://127.0.0.1:8081/label", "AB") {
    { value: res } => println(res.text(64)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

Expect `{value: PUT:AB}`. This time we printed the entire result of `text` to see its shape. `PUT` typically supplies the replacement representation at a path chosen by the client. The demonstration just echoes it. Do not expect a later request to retrieve the label from this test peer.

## Describe a partial change with PATCH

```y,check
import std.http;
match http.patch("http://127.0.0.1:8081/label", "+A") {
    { value: res } => {
        match res.text(64) {
            { value: text } => println(text),
            { error: e } => eprintln(e.operation, ": ", e.code)
        }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

Expect `PATCH:+A`. The two characters are sample data, **not** a standard patch format. A real service must specify how to express a change. The helper chooses the method; it cannot infer that format from the field you want to change.

## Ignore an unwanted response body

```y,check
import std.http;
match http.delete("http://127.0.0.1:8081/label") {
    { value: res } => {
        println(res.status)
        if let { error: e } = res.discard() { eprintln(e.code) }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

This client sends no label. It should print `200` and close the answer without using its text. A real service can treat this method as a request to remove data. Keep this exercise on the no-storage test server above.

## Supply the method by name

```y,check
import std.http;
let target = "http://127.0.0.1:8081/label"
match http.request("OPTIONS", target, { timeout: 5, redirects: 0 }) {
    { value: res } => {
        match res.text(64) {
            { value: text } => println(text),
            { error: e } => eprintln(e.operation, ": ", e.code)
        }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

The last reply is `OPTIONS:`. The colon has no label after it. The first terminal should now be back at its prompt. This peer showed only which method it received; it did not implement service discovery.

**Try it offline.** In the reassembly program, split `OK` in all three possible places. Keep the combined length equal to two. Which line, if any, has to change in the call to `read_exact`?
