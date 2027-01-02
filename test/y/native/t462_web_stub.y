// W8/S10: std/web off the web. y_os_host_sym answers 0, so every function
// says "not available" -- false, "", 0 or none -- and no host call is made.
// (The Bun host does have web.*: w040_web_api is that side, and this fixture
// carries a .skip.web for the corpus run through it.)
import web;

print("available " + (if (web.available()) { "true" } else { "false" }) + "\n");
print("platform [" + web.platform() + "]\n");
print("sym " + web.sym("web.platform") as str + "\n");
print("call " + web.call(web.sym("web.platform"), [1, 2]) as str + "\n");
let s = web.call_str(web.sym("web.platform"), []);
print("call_str " + (if (s == none) { "none" } else { s! }) + "\n");
let e = web.eval("1 + 1");
print("eval " + (if (e == none) { "none" } else { e! }) + "\n");
let p = web.param("name");
print("param " + (if (p == none) { "none" } else { p! }) + "\n");
print("open " + (if (web.open_url("https://example.com/")) { "true" } else { "false" }) + "\n");
let f = web.fetch("file:///etc/hostname");
print("fetch " + (if (f == none) { "none" } else { "some" }) + "\n");
web.log("never printed");
print("log done\n");
print("persist " + (if (web.persist()) { "true" } else { "false" }) + "\n");
print("download " + (if (web.download("a.txt", [65])) { "true" } else { "false" }) + "\n");
