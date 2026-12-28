// A bind failure is a value, including in both convenience loops. A port
// chosen by the OS keeps this test independent of other running servers.
import net;
import io;
import http;


let invalid = net.serve(0, def (c: net.Socket) -> bool { false }, -1);
println(invalid.fold(() => false, e => e.code == io.INVALID));
let first = (if let { value: _v } = (net.listen(0)) { some(_v) } else { none })!;
let port = (if let { value: _v } = (net.local_port(first)) { some(_v) } else { none })!;
let again = (if let { error: _e } = (net.listen(port)) { some(_e) } else { none })!;
println(again.operation, " ", again.code);
let tcp = net.serve(port, def (c: net.Socket) -> bool { false });
let http = http.serve(port, def (req: str) -> str { http.response(200, "hi") });
if let {error: e} = tcp { println(e.operation, " ", e.code); }
if let {error: e} = http { println(e.operation, " ", e.code); }
println(net.close(first) is Ok<void>);
let opened = (if let { value: _v } = (net.listen(port)) { some(_v) } else { none })!;
println(net.close(opened) is Ok<void>);
