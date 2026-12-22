// W8/S10 in the page: web.fetch of a sibling file, the query parameter,
// eval and open_url. The driver navigates with ?tag=tag-value and serves
// w113_data.txt beside the module; a 404 is none.
import web;

def onoff(b: bool) -> str { if (b) { "true" } else { "false" } };

print("platform " + web.platform() + "\n");
let p = web.param("tag");
print("param " + (if (p == none) { "none" } else { p! }) + "\n");
let e = web.eval("6 * 7");
print("eval " + (if (e == none) { "none" } else { e! }) + "\n");
let b = web.fetch("w113_data.txt");
print("fetch " + (if (b == none) { "none" } else { from_bytes(b!) }));
print("fetchlen " + (if (b == none) { "none" } else { b!.length as str }) + "\n");
let m = web.fetch("w113_missing.txt");
print("missing " + (if (m == none) { "none" } else { "some" }) + "\n");
print("open " + onoff(web.open_url("about:blank")) + "\n");
print("done\n");
