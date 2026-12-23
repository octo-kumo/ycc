// End-to-end over a real socket: fork a client, serve one HTTP request in
// the parent. Output order is deterministic — the child prints after
// receiving the response, the parent after wait4 reaps the child.
import net;
import io;
import http;

def hello(req: str) -> str {
    http.response(200, "hello")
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


let srv = (if let { value: _v } = (net.listen(0, 1)) { some(_v) } else { none })!;
println(srv.handle >= 0);
let port = (if let { value: _v } = (net.local_port(srv)) { some(_v) } else { none })!;
println(port > 0);

let pid = fork {
    let c = (if let { value: _v } = (net.connect("127.0.0.1", port)) { some(_v) } else { none })!;
    io.write_all(net.writer(c), bytes("GET / HTTP/1.1\r\nHost: t\r\n\r\n"));
    let r = io.read_all(net.reader(c), 256);
    net.close(c);
    match r {
        { value: v } => println("client got: " + from_bytes(v[:15])),
        { error: err } => println("client error: ", err.code)
    };
    0
};
let conn = (if let { value: _v } = (net.accept(srv)) { some(_v) } else { none })!;
http.handle(conn, hello);
net.close(conn);
wait_pid(pid);
net.close(srv);
println("server done");
exit(0);
