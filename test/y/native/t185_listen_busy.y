// A bind failure is a value, including in both convenience loops. A port
// chosen by the OS keeps this test independent of other running servers.
import net;
import io;
import http_server;

let invalid = net.serve(0, def (c: net.Socket) -> bool { false }, -1);
print(invalid!.code == io.INVALID);
let first: net.Connected = net.listen(0);
let port: io.Count = net.local_port(first.value);
let again: io.Err = net.listen(port.value);
print(again.error.operation, " ", again.error.code);
let tcp = net.serve(port.value, def (c: net.Socket) -> bool { false });
let http = http_server.serve(port.value, def (req: str) -> str { http_server.response(200, "hi") });
print(tcp!.operation, " ", tcp!.code);
print(http!.operation, " ", http!.code);
print(net.close(first.value) == none);
let opened: net.Connected = net.listen(port.value);
print(net.close(opened.value) == none);
