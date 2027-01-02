// W8/S10: std/web under the Bun host. platform is "bun"; param is none;
// eval runs the script in the host; fetch reads a file:// URL and a path
// relative to the working directory; log goes to the program's stdout. The
// native fixture t462_web_stub.y is the other half: off the web every one of
// these answers "not available".
import web;
import env;
import io;

def onoff(b: bool) -> str { if (b) { "true" } else { "false" } };

print("available " + onoff(web.available()) + "\n");
print("platform " + web.platform() + "\n");
print("sym " + onoff(web.sym("web.platform") > 0) + "\n");
print("nosym " + web.sym("no.such.function") as str + "\n");
print("call0 " + web.call(0, []) as str + "\n");

// The public retry API, then one raw call with its own (buf, cap).
let cs = web.call_str(web.sym("web.platform"), []);
print("call_str " + (if (cs == none) { "none" } else { cs! }) + "\n");
let buf: [byte] = [];
let i = 0;
while (i < 16) { buf += 0; i = i + 1; };
let n = web.call(web.sym("web.platform"), [ptr_addr(&buf[0]), 16]);
print("call " + (if (n < 0) { "none" } else { from_bytes(buf[0:n]) }) + "\n");

let p = web.param("name");
print("param " + (if (p == none) { "none" } else { p! }) + "\n");
let e = web.eval("1 + 1");
print("eval " + (if (e == none) { "none" } else { e! }) + "\n");
let eb = web.eval("return 'a' + 'b'");
print("evalbody " + (if (eb == none) { "none" } else { eb! }) + "\n");
let et = web.eval("throw new Error('no')");
print("evalthrow " + (if (et == none) { "none" } else { "some" }) + "\n");

web.log("log line");
let cwd = (if let { value: _v } = env.cwd() { some(_v) } else { none })!;
let f = web.fetch("file://" + cwd + "/test/web/w040_data.txt");
print("file " + (if (f == none) { "none" } else { from_bytes(f!) }));
let r = web.fetch("test/web/w040_data.txt");
print("relative " + (if (r == none) { "none" } else { from_bytes(r!) }));
let m = web.fetch("test/web/w040_missing.txt");
print("missing " + (if (m == none) { "none" } else { "some" }) + "\n");
print("open " + onoff(web.open_url("https://example.com/")) + "\n");
print("persist " + onoff(web.persist()) + "\n");
print("download " + onoff(web.download("a.txt", [65])) + "\n");
