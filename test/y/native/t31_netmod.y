// Response formatting and IPv4 literal recognition do not open a socket.
import http_server;
import net;

let r = http_server.response(200, "hello");
println(len(r));
println(r[:15]);
println(r[len(r) - 5:]);
let r404 = http_server.response(404, "x");
println(r404[:22]);
println(net.is_quad("127.0.0.1"));
println(net.is_quad("127.0.0.256"));
exit(0);
