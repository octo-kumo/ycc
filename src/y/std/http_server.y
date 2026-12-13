// std/http_server.y — blocking, one-request-per-connection HTTP/1.1 serving.
// For persistent connections and request bodies use read_head and keep its
// remainder before reading from the same stream again.
import io;
import net;

export { RequestHead, Received, HeadResult, response, read_head, handle, serve };

type RequestHead = { head: str, remainder: [byte] };
type Received = { value: RequestHead };
type HeadResult = Received | io.Err;

/** Build a complete response with Content-Length and Connection: close. */
def response(status: long, body: str) -> str {
    let text = if (status == 200) { "OK" } else if (status == 404) { "Not Found" }
        else if (status == 500) { "Internal Server Error" } else { "Status" };
    "HTTP/1.1 " + tostring(status) + " " + text + "\r\nContent-Length: " + tostring(len(body))
        + "\r\nConnection: close\r\n\r\n" + body
};

/** Read through CRLF CRLF, preserving any body bytes received with the head.
 An incomplete or oversized head is an error, never a request. */
def read_head(src: io.Reader, max_bytes: long = 65536) -> HeadResult {
    if (max_bytes < 0) { return io.error("request head", io.INVALID); };
    let chunk: [byte] = [0; 4096];
    let data: [byte] = [];
    let at = 0;
    while (len(data) < max_bytes) {
        let want = max_bytes - len(data);
        if (want > len(chunk)) { want = len(chunk); };
        let n = src.read(chunk, 0, want);
        if (n == -4) { continue; };
        if (n < 0) { return io.error("request head", n); };
        if (n == 0) { return io.error("request head", io.TRUNCATED); };
        if (n > want) { return io.error("request head", io.INVALID); };
        if (n == len(chunk)) { data += chunk; } else { data += chunk[0:n]; };
        while (at + 4 <= len(data)) {
            if (data[at] == 13 && data[at + 1] == 10 && data[at + 2] == 13 && data[at + 3] == 10) {
                at += 4;
                let ok: Received = { value: { head: from_bytes(data[0:at]), remainder: data[at:] } };
                return ok;
            };
            at += 1;
        };
    };
    io.error("request head", io.LIMIT)
};

/** Borrow one socket. Pass the complete head to handler and send its full
 response. This head-only handler does not process a request body. */
def handle(peer: net.Socket, handler: (str) -> str) -> io.Error? {
    let req = read_head(net.reader(peer));
    if let io.Err err = req { return some(err.error); };
    let ok: Received = req;
    let reply = bytes(handler(ok.value.head));
    if let io.Err err = io.write_all(net.writer(peer), reply) { return some(err.error); };
    none
};

/** Serve until max_requests (zero for unlimited) or an error. For custom
 per-peer error handling, call handle inside a net.serve callback instead. */
def serve(port: long, handler: (str) -> str, max_requests: long = 0) -> io.Error? {
    if (max_requests < 0) { return some({ operation: "HTTP request limit", code: io.INVALID }); };
    let count = 0;
    let failed: io.Error? = none;
    let listen_error = net.serve(port, def (peer: net.Socket) -> bool {
        failed = handle(peer, handler);
        count += 1;
        failed == none && (max_requests == 0 || count < max_requests)
    });
    if (failed != none) { failed } else { listen_error }
};
