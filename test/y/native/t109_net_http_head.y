import io;
import net;
import http_server;

let listener: net.Connected = net.listen(0, 1);
let port: io.Count = net.local_port(listener.value);
let client: net.Connected = net.connect("127.0.0.1", port.value);
let server: net.Connected = net.accept(listener.value);
let dst = net.writer(client.value);
let src = net.reader(server.value);
let first = "GET /piece HTTP/1.1\r\nHost: loopback\r\n";
let second = "\r\nBODY";
print(io.count_option(io.write_all(dst, bytes(first)))!);
print(io.count_option(io.write_all(dst, bytes(second)))!);
let result: http_server.Received = http_server.read_head(src);
let request = result.value;
print(request.head == first + "\r\n");
let tail: io.Bytes = io.read_exact(src, 4 - len(request.remainder));
print(from_bytes(request.remainder + tail.value));
// CRLF CRLF straddles the 4096-byte receive buffer at the exact limit.
let split = "GET / HTTP/1.0\r\nX: ".pad_right(4094, "a") + "\r\n\r\n";
io.write_all(dst, bytes(split));
let boundary: http_server.Received = http_server.read_head(src, len(split));
print(boundary.value.head == split);
// Stop at the caller's limit, then distinguish EOF before the blank line.
io.write_all(dst, bytes("12345678\r\n"));
net.close(client.value);
let too_big: io.Err = http_server.read_head(src, 8);
let incomplete: io.Err = http_server.read_head(src);
print(too_big.error.code == io.LIMIT, " ", incomplete.error.code == io.TRUNCATED);
net.close(server.value);
net.close(listener.value);
