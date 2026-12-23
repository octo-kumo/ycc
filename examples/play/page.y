// std/web is the page around the program: its console, JavaScript, the network.
import std.json;
import std.web;

if !web.available() { println("Only in a page."); exit(1) }

println("platform  ", web.platform())
println("language  ", web.eval("navigator.language") ?? "unknown")
println("screen    ", web.eval("screen.width + ' x ' + screen.height") ?? "unknown")
web.log("this line went to the page's console");

// GitHub's API allows requests from any page.
let body = web.fetch("https://api.github.com/repos/octo-kumo/ycc/releases/latest");
if body == none { println("GitHub did not answer."); exit(1) }
if let json.Document doc = json.parse(from_bytes(body!)) {
    if let some(release) = json.as_obj(doc.value) {
        println("latest ycc ", json.as_str(release["tag_name"] ?? json.nul()) ?? "unknown")
    }
}
