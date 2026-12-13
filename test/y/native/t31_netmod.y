// Response formatting and IPv4 literal recognition do not open a socket.
import http_server;
import net;

let r = http_server.response(200, "hello");
print(len(r));
print(r[:15]);
print(r[len(r) - 5:]);
let r404 = http_server.response(404, "x");
print(r404[:22]);
print(net.is_quad("127.0.0.1"));
print(net.is_quad("127.0.0.256"));
exit(0);
