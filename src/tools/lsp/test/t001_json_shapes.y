// json.y -- the value shapes, the constructors and the printer.
//
// The builder is a map, so it is indexed directly -- there is no set()
// in the way. Every union member has its own field name, which is what lets
// `if let` tell them apart (a record type is its set of fields, so
// `Num = {v: str}` and `Str = {v: str}` would be the same type).

import json;

let o = json.obj();
o["num"] = json.num(42);
o["neg"] = json.num(0 - 7);
o["frac"] = json.numtext("1.50");
o["exp"] = json.numtext("1e10");
o["big"] = json.numtext("9007199254740993");
o["str"] = json.str("hello");
o["true"] = json.boolean(true);
o["false"] = json.boolean(false);
o["null"] = json.nul();
o["empty_arr"] = json.array(json.arr());
let three = json.arr();
three += json.num(1);
three += json.str("two");
three += json.boolean(false);
o["arr"] = json.array(three);
o["empty_obj"] = json.object(json.obj());
println(json.stringify(json.object(o)));

// key order is insertion order, and survives
println(keys(o));

// reads: absent is none, present-and-empty is not
let hit = o["str"];
println(is_some(hit));
println(json.as_str(hit!));
println(is_some(o["nope"]));

// A float round-trips without truncation, and is not a long.
let f = o["frac"];
println(json.stringify(f!));
println(json.as_long(f!));
println(json.as_long(o["num"]!));

// typed accessors, and the wrong one is none rather than a trap
println(json.as_bool(o["true"]!));
println(json.as_bool(o["num"]!));
println(json.as_long(o["str"]!));
println(json.as_str(o["null"]!));
println(json.is_null(o["null"]!));
println(json.is_null(o["num"]!));

// The same constructor works at any depth.
let inner = json.obj();
inner["deep"] = json.numtext("2.5");
o["sub"] = json.object(inner);
println(json.stringify(json.object(o)));

// escapes: quote, backslash, and the whole C0 range
println(json.escape("q\"b\\s"));
println(json.escape("\t\n\r"));
let ctrl: [byte] = [];
ctrl += bytes(chr(1));
ctrl += bytes(chr(31));
ctrl += bytes(chr(127));
println(json.escape(from_bytes(ctrl)));

// Verify UTF-8 and escapes using the public parser and encoder.
foreach (s in ["\"\\u00e9\"", "\"\\u20ac\"", "\"\\u0041\""]) {
    if let json.Document doc = json.parse(s) { println(bytes(json.as_str(doc.value)!)); };
};

// Nested builders stay mutable.
let deep = json.obj();
let cur = deep;
let i = 0;
while (i < 5) {
    let nxt = json.obj();
    cur["n"] = json.object(nxt);
    cur = nxt;
    i = i + 1;
};
println(json.stringify(json.object(deep)));
println(json.stringify(json.array(json.arr())));

// index() boxes what an array read does not, and bounds-checks
let three2 = json.arr();
three2 += json.num(10);
three2 += json.num(20);
let av = json.array(three2);
println(is_some(json.index(av, 0)));
println(json.stringify(json.index(av, 1)!));
println(is_some(json.index(av, 2)));
println(is_some(json.index(av, 0 - 1)));