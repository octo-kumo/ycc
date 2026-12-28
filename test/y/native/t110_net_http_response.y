import net;
import io;
import http;

def handler(req: str) -> str {
    if (index_of(req, "/gone") >= 0) {
        http.response(404, "gone")
    } else {
        http.response(200, "served")
    }
};

let r200 = http.response(200, "ok");
let r404 = http.response(404, "gone");
let r500 = http.response(500, "oops");
let r418 = http.response(418, "teapot");
println(r200 == "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok");
println(r404 == "HTTP/1.1 404 Not Found\r\nContent-Length: 4\r\nConnection: close\r\n\r\ngone");
println(r500 == "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 4\r\nConnection: close\r\n\r\noops");
println(r418 == "HTTP/1.1 418 Status\r\nContent-Length: 6\r\nConnection: close\r\n\r\nteapot");


let listener = (if let { value: _v } = (net.listen(0, 1)) { some(_v) } else { none })!;
let port = (if let { value: _v } = (net.local_port(listener)) { some(_v) } else { none })!;
let client = (if let { value: _v } = (net.connect("127.0.0.1", port)) { some(_v) } else { none })!;
let server = (if let { value: _v } = (net.accept(listener)) { some(_v) } else { none })!;
println((if let { value: _v } = (io.write_all(net.writer(client), bytes("GET /gone HTTP/1.1\r\nHost: local\r\n\r\n"))) { some(_v) } else { none })!);
println(http.handle(server, handler) is Ok<void>);
println(net.close(server) is Ok<void>);
let response = (if let { value: _v } = (io.read_all(net.reader(client), 1024)) { some(_v) } else { none })!;
println(from_bytes(response) == r404);
println(net.close(client) is Ok<void>);
println(net.close(listener) is Ok<void>);
