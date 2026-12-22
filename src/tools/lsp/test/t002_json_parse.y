// json.y -- the parser: every accepted form, every rejection, and the round
// trip. Parse each root through the same result type.

import json;

def value(s: str) -> json.Val {
    if let json.Document doc = json.parse(s) { return doc.value; };
    exit(1);
    json.nul()
};

def accepts(s: str) -> bool {
    if let json.Document { value: _ } = json.parse(s) { return true; };
    false
};

let src = "{\"a\": 1, \"b\": [1, 2, {\"c\": true}], \"d\": null, \"e\": \"s\", \"f\": false}";
let doc = value(src);
println(accepts(src));
println(json.stringify(doc));
println(keys(json.as_obj(doc)!));
println(json.stringify(json.field(doc, "a")!));
println(json.stringify(json.field(doc, "b")!));
println(is_some(json.field(doc, "zz")));

foreach (s in ["[1, 2]", "1", "\"s\"", "true", "null"]) {
    println(json.as_obj(value(s)) != none);
};
println(json.stringify(value("[1, 2]")));
println(json.stringify(value("null")));
println(json.stringify(value("\"x\"")));

// ── numbers: the literal text is kept, so all of these round trip ─────────
let nums = ["0", "-0", "1", "-1", "12345", "1.5", "-1.5", "0.0", "1e10",
            "1E10", "1e+10", "1e-10", "3.14159", "9007199254740993"];
foreach (n in nums) {
    println(n + " -> " + json.stringify(value(n)));
}

// rejected number forms: leading zero, bare dot, trailing dot, no digits
let bad_nums = ["01", "-01", ".5", "1.", "1e", "1e+", "+1", "1.2.3", "--1", "1 2"];
foreach (n in bad_nums) {
    println(n + " -> " + accepts(n) as str);
}

// ── strings ──────────────────────────────────────────────────────────────
foreach (s in ["\"a\\\"b\"", "\"a\\\\b\"", "\"a\\/b\"", "\"\\b\\f\\n\\r\\t\"",
               "\"\\u0041\"", "\"\\u00e9\"", "\"\\u20ac\"", "\"\\ud83d\\ude00\"", "\"\\u0000\""]) {
    println(json.stringify(value(s)));
};

// rejected strings: a lone surrogate either way, a short escape, a raw newline
let bad_strs = ["\"\\ud83d\"", "\"\\ude00\"", "\"\\ud83dx\"", "\"\\u00\"",
                "\"\\q\"", "\"\\uZZZZ\"", "\"a\nb\"", "\"unterminated"];
foreach (t in bad_strs) {
    println(t + " -> " + accepts(t) as str);
}

// ── document shape ───────────────────────────────────────────────────────
let bad_docs = ["", "   ", "{", "}", "[", "]", "{\"a\"}", "{\"a\":}",
                "{\"a\": 1,}", "{a: 1}", "[1,]", "[1 2]", "{}{}", "nul",
                "tru", "{\"a\": 1} extra", "[1, 2] junk", "+"];
foreach (t in bad_docs) {
    println("\"" + t + "\" -> " + accepts(t) as str);
}

// ── errors carry a message and an offset ─────────────────────────────────
foreach (s in ["{\"a\": }", "{\"a\": 1} tail", "", "{\"k\": [1, \"two\"]}"]) {
    match json.parse(s) {
        json.Failure f => { println(f.error.message); println(f.error.start, ":", f.error.end); },
        json.Document d => println(json.stringify(d.value))
    };
};

// ── round trip: parse then stringify is the identity on canonical input ───
let canon = "{\"a\":1,\"b\":[1,2],\"c\":{\"d\":null},\"e\":\"x\",\"f\":true,\"g\":1.5}";
println(json.stringify(value(canon)));
let rt = json.stringify(value(json.stringify(value(canon))));
println(rt);
println(rt == canon);

// ── the depth bound ──────────────────────────────────────────────────────
// parse is recursive, so a document nested past the bound is refused rather
// than run off the stack.
let deep = "";
let k = 0;
while (k < 260) { deep += "["; k = k + 1; }
k = 0;
while (k < 260) { deep += "]"; k = k + 1; }
println(accepts(deep));
let ok_deep = "";
k = 0;
while (k < 100) { ok_deep += "["; k = k + 1; }
k = 0;
while (k < 100) { ok_deep += "]"; k = k + 1; }
println(accepts(ok_deep));

// ── duplicate keys: last one wins, first position kept ───────────────────
let dup = value("{\"a\": 1, \"b\": 2, \"a\": 3}");
println(json.stringify(dup));
println(keys(json.as_obj(dup)!));