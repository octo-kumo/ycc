import json;
import tools from "./namespace_shadow_helper.y";
def local(json: { name: str }) -> str {
    let tools = { label: json.name };
    tools.label = "local";
    tools.label + " " + json.name
};
println(local({ name: "record" }));
println(tools.imported_label());
if let json.Document doc = json.parse("42") { println(json.as_long(doc.value)!); };
let json = { name: "global" };
json.name = "changed";
println(json.name);
