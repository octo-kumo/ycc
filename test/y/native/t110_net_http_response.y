import net;
import io;
import http_server;

def handler(req: str) -> str {
    if (index_of(req, "/gone") >= 0) {
        http_server.response(404, "gone")
    } else {
        http_server.response(200, "served")
    }
};

let r200 = http_server.response(200, "ok");
let r404 = http_server.response(404, "gone");
let r500 = http_server.response(500, "oops");
let r418 = http_server.response(418, "teapot");
println(r200 == "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok");
println(r404 == "HTTP/1.1 404 Not Found\r\nContent-Length: 4\r\nConnection: close\r\n\r\ngone");
println(r500 == "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 4\r\nConnection: close\r\n\r\noops");
println(r418 == "HTTP/1.1 418 Status\r\nContent-Length: 6\r\nConnection: close\r\n\r\nteapot");

let listener = net.listen(0, 1) as net.Connected;
let port = net.local_port(listener.value) as io.Count;
let client = net.connect("127.0.0.1", port.value) as net.Connected;
let server = net.accept(listener.value) as net.Connected;
println(io.count_option(io.write_all(net.writer(client.value), bytes("GET /gone HTTP/1.1\r\nHost: local\r\n\r\n")))!);
println(http_server.handle(server.value, handler) == none);
println(net.close(server.value) == none);
let response = io.read_all(net.reader(client.value), 1024) as io.Bytes;
println(from_bytes(response.value) == r404);
println(net.close(client.value) == none);
println(net.close(listener.value) == none);
