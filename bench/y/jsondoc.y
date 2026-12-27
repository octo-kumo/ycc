// bench/y/jsondoc.y — the json module end to end: build a document, print it,
// parse it back, and walk the result (strings, arrays, maps, the union Val).
import json;
def doc(n: long) -> json.Val {
    let o = json.obj();
    let items = json.arr();
    for i in 0..n {
        let e = json.obj();
        e["id"] = json.num(i);
        e["name"] = json.str("item" + i as str);
        e["ok"] = json.boolean(i % 2 == 0);
        items += json.object(e);
    };
    o["items"] = json.array(items);
    json.object(o)
};
def run() -> long {
    let text = json.stringify(doc(8000));
    match json.parse(text) {
        { value: back } => { return len(text) + json.node_count(back) },
        { error: _ } => exit(1)
    }
    0
};
println(run());
