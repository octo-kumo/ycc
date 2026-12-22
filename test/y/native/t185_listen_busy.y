// A bind failure is a value, including in both convenience loops. A port
// chosen by the OS keeps this test independent of other running servers.
import net;
import io;
import http_server;

let invalid = net.serve(0, def (c: net.Socket) -> bool { false }, -1);
println(invalid!.code == io.INVALID);
let first = net.listen(0) as net.Connected;
let port = net.local_port(first.value) as io.Count;
let again = net.listen(port.value) as io.Err;
println(again.error.operation, " ", again.error.code);
let tcp = net.serve(port.value, def (c: net.Socket) -> bool { false });
let http = http_server.serve(port.value, def (req: str) -> str { http_server.response(200, "hi") });
println(tcp!.operation, " ", tcp!.code);
println(http!.operation, " ", http!.code);
println(net.close(first.value) == none);
let opened = net.listen(port.value) as net.Connected;
println(net.close(opened.value) == none);
