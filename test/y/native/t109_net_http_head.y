import io;
import net;
import http;


let listener = (if let { value: _v } = (net.listen(0, 1)) { some(_v) } else { none })!;
let port = (if let { value: _v } = (net.local_port(listener)) { some(_v) } else { none })!;
let client = (if let { value: _v } = (net.connect("127.0.0.1", port)) { some(_v) } else { none })!;
let server = (if let { value: _v } = (net.accept(listener)) { some(_v) } else { none })!;
let dst = net.writer(client);
let src = net.reader(server);
let first = "GET /piece HTTP/1.1\r\nHost: loopback\r\n";
let second = "\r\nBODY";
println((if let { value: _v } = (io.write_all(dst, bytes(first))) { some(_v) } else { none })!);
println((if let { value: _v } = (io.write_all(dst, bytes(second))) { some(_v) } else { none })!);
let request = (if let { value: _v } = (http.read_head(src)) { some(_v) } else { none })!;
println(request.head == first + "\r\n");
let tail = (if let { value: _v } = (io.read_exact(src, 4 - len(request.remainder))) { some(_v) } else { none })!;
println(from_bytes(request.remainder + tail));
// CRLF CRLF straddles the 4096-byte receive buffer at the exact limit.
let split = "GET / HTTP/1.0\r\nX: ".pad_right(4094, "a") + "\r\n\r\n";
io.write_all(dst, bytes(split));
let boundary = (if let { value: _v } = (http.read_head(src, len(split))) { some(_v) } else { none })!;
println(boundary.head == split);
// Stop at the caller's limit, then distinguish EOF before the blank line.
io.write_all(dst, bytes("12345678\r\n"));
net.close(client);
let too_big = (if let { error: _e } = (http.read_head(src, 8)) { some(_e) } else { none })!;
let incomplete = (if let { error: _e } = (http.read_head(src)) { some(_e) } else { none })!;
println(too_big.code == io.LIMIT, " ", incomplete.code == io.TRUNCATED);
net.close(server);
net.close(listener);
