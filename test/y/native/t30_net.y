// End-to-end over a real socket: fork a client, serve one HTTP request in
// the parent. Output order is deterministic — the child prints after
// receiving the response, the parent after wait4 reaps the child.
import net;
import io;
import http_server;

def hello(req: str) -> str {
    http_server.response(200, "hello")
};

// is_quad: the IPv4 literal syntax understood by resolve.
println(net.is_quad("127.0.0.1"));
println(net.is_quad("0.0.0.0"));
println(net.is_quad("255.255.255.255"));
println(net.is_quad("1.2.3"));         // too few parts
println(net.is_quad("1.2.3.4.5"));     // too many
println(net.is_quad("1.2.3.256"));     // out of range
println(net.is_quad("1.2.3.4a"));      // not decimal
println(net.is_quad("1.2..4"));        // an empty part
println(net.is_quad("1.2.3.4000"));    // a four-digit part
println(net.is_quad("::1"));           // not a dotted quad
println(net.is_quad(""));
println(net.is_quad("localhost"));

let srv = net.listen(0, 1) as net.Connected;
println(srv.value.handle >= 0);
let port = net.local_port(srv.value) as io.Count;
println(port.value > 0);

let pid = fork {
    let c = net.connect("127.0.0.1", port.value) as net.Connected;
    io.write_all(net.writer(c.value), bytes("GET / HTTP/1.1\r\nHost: t\r\n\r\n"));
    let r = io.read_all(net.reader(c.value), 256);
    net.close(c.value);
    match r {
        io.Bytes ok => println("client got: " + from_bytes(ok.value[:15])),
        io.Err err => println("client error: ", err.error.code)
    };
    0
};
let conn = net.accept(srv.value) as net.Connected;
http_server.handle(conn.value, hello);
net.close(conn.value);
wait_pid(pid);
net.close(srv.value);
println("server done");
exit(0);
