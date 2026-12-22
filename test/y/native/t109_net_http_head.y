import io;
import net;
import http_server;

let listener = net.listen(0, 1) as net.Connected;
let port = net.local_port(listener.value) as io.Count;
let client = net.connect("127.0.0.1", port.value) as net.Connected;
let server = net.accept(listener.value) as net.Connected;
let dst = net.writer(client.value);
let src = net.reader(server.value);
let first = "GET /piece HTTP/1.1\r\nHost: loopback\r\n";
let second = "\r\nBODY";
println(io.count_option(io.write_all(dst, bytes(first)))!);
println(io.count_option(io.write_all(dst, bytes(second)))!);
let result = http_server.read_head(src) as http_server.Received;
let request = result.value;
println(request.head == first + "\r\n");
let tail = io.read_exact(src, 4 - len(request.remainder)) as io.Bytes;
println(from_bytes(request.remainder + tail.value));
// CRLF CRLF straddles the 4096-byte receive buffer at the exact limit.
let split = "GET / HTTP/1.0\r\nX: ".pad_right(4094, "a") + "\r\n\r\n";
io.write_all(dst, bytes(split));
let boundary = http_server.read_head(src, len(split)) as http_server.Received;
println(boundary.value.head == split);
// Stop at the caller's limit, then distinguish EOF before the blank line.
io.write_all(dst, bytes("12345678\r\n"));
net.close(client.value);
let too_big = http_server.read_head(src, 8) as io.Err;
let incomplete = http_server.read_head(src) as io.Err;
println(too_big.error.code == io.LIMIT, " ", incomplete.error.code == io.TRUNCATED);
net.close(server.value);
net.close(listener.value);
