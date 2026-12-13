// bench/y/jsondoc.y — the json module end to end: build a document, print it,
// parse it back, and walk the result (strings, arrays, maps, the union Val).
import json;
def doc(n: long) -> json.Val {
    let o = json.obj();
    let items = json.arr();
    for i in 0..n {
        let e = json.obj();
        e["id"] = json.num(i);
        e["name"] = json.str("item" + tostring(i));
        e["ok"] = json.boolean(i % 2 == 0);
        items += json.object(e);
    };
    o["items"] = json.array(items);
    json.object(o)
};
def run() -> long {
    let text = json.stringify(doc(8000));
    if let json.Document back = json.parse(text) { return len(text) + json.node_count(back.value); };
    exit(1);
    0
};
print(run());
