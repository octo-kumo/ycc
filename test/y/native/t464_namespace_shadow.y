import json;
import tools from "./namespace_shadow_helper.y";
def local(json: { name: str }) -> str {
    let tools = { label: json.name };
    tools.label = "local";
    tools.label + " " + json.name
};
print(local({ name: "record" }));
print(tools.imported_label());
print(json.as_long(json.parse_val("42")!)!);
let json = { name: "global" };
json.name = "changed";
print(json.name);
