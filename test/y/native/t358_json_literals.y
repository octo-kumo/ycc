// All literals are values, at the root and in a nested position.
import json;

def main() -> long {
    let req: json.Val = json{
        "jsonrpc": "2.0",
        "id": 1,
        "method": "textDocument/hover",
        "params": { "textDocument": { "uri": "file:///a.y" }, "position": { "line": 3, "character": 9 } }
    };
    print(json.stringify(req));

    let arr = json[1, true, null, 2.5, { "x": "y" }, [1, 2, 3], json{}];
    let text = json.stringify(arr);
    print(text);
    if let json.Document doc = json.parse(text) { print(json.stringify(doc.value)); };
    print(json.as_str(json.field(req, "method")!)!);
    print(json.stringify(json[json{}, json[], {"a": [null]}]));
    0
};

exit(main());
