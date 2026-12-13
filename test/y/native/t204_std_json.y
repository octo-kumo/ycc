// Dynamic JSON values: document roots, conversions, mutation and wire format.
import json;
import test from "../../../src/y/std/test.y";

const DOC = "{\"id\":7,\"name\":\"ada\",\"ok\":true,\"nothing\":null,"
          + "\"tags\":[\"x\",\"y\"],\"ratio\":1.50,\"sub\":{\"deep\":1}}";
const PRETTY = "{\n  \"id\": 7,\n  \"name\": \"ada\",\n  \"ok\": true,"
             + "\n  \"nothing\": null,\n  \"tags\": [\n    \"x\",\n    \"y\"\n  ],"
             + "\n  \"ratio\": 1.50,\n  \"sub\": {\n    \"deep\": 1\n  }\n}";

def parsed(s: str) -> json.Val {
    if let json.Document doc = json.parse(s) { return doc.value; };
    eputs("could not parse " + s + "\n");
    exit(1);
    json.nul()
};

def rejected(s: str) -> bool {
    if let json.Failure f = json.parse(s) {
        return f.error.start >= 0 && f.error.end >= f.error.start && f.error.end <= len(s);
    };
    false
};

def invalid(v: json.Val) -> bool {
    if let json.Failure f = json.checked_stringify(v) { return f.error.message != ""; };
    false
};

def main() -> long {
    test.group("Every root and child is a value");
    let v = parsed(DOC);
    test.ck_str("compact object", json.stringify(v), DOC);
    test.ck_str("array root", json.stringify(parsed(" [ true , null ] ")), "[true,null]");
    test.ck_str("string root", json.as_str(parsed("\"ada\""))!, "ada");
    test.ck("boolean root", !json.as_bool(parsed("false"))!, "");
    test.ck("null root", json.is_null(parsed("null")), "");
    test.ck_str("number root", json.stringify(parsed("1.50e+3")), "1.50e+3");
    test.ck_eq("get_long", json.get_long(v, "id", -1), 7);
    test.ck_str("get_str", json.get_str(v, "name", "?"), "ada");
    test.ck_eq("get_long on null", json.get_long(v, "nothing", -1), -1);
    test.ck_eq("get_long on an absent key", json.get_long(v, "absent", -1), -1);
    test.ck_eq("get_long on the wrong shape", json.get_long(v, "name", -1), -1);
    test.ck_eq("get_long on a fraction", json.get_long(v, "ratio", -1), -1);
    test.ck_eq("get_arr", len(json.get_arr(v, "tags")!), 2);
    test.ck("get_arr on an absent key", json.get_arr(v, "absent") == none, "");
    let id = json.field(v, "id")!;
    let name = json.field(v, "name")!;
    let tags = json.field(v, "tags")!;
    test.ck_eq("integer", json.as_long(id)!, 7);
    test.ck_str("string", json.as_str(name)!, "ada");
    test.ck("boolean", json.as_bool(json.field(v, "ok")!)!, "");
    test.ck_eq("array", len(json.as_arr(tags)!), 2);
    test.ck_eq("object", len(json.as_obj(json.field(v, "sub")!)!), 1);
    test.ck("present null", json.is_null(json.field(v, "nothing")!), "");
    test.ck("missing key", json.field(v, "absent") == none, "");
    test.ck("non-object", json.field(id, "id") == none, "");
    test.ck("wrong shape", json.as_long(name) == none && json.as_float(name) == none
        && json.as_str(id) == none && json.as_arr(id) == none && json.as_obj(id) == none
        && json.as_bool(id) == none && !json.is_null(name), "");
    test.ck_str("insertion order", tostring(keys(json.as_obj(v)!)), "[id, name, ok, nothing, tags, ratio, sub]");
    test.ck("bad indexes", json.index(tags, -1) == none && json.index(tags, 2) == none
        && json.index(json.array(json.arr()), 0) == none && json.index(id, 0) == none, "");
    test.ck_str("element", json.as_str(json.index(tags, 1)!)!, "y");

    test.group("Numbers are never truncated, wrapped or coerced");
    foreach (s in ["3.9", "-3.9", "1e10", "1.50", "9223372036854775808", "-9223372036854775809"]) {
        test.ck("not a long: " + s, json.as_long(parsed(s)) == none, "");
    };
    test.ck_eq("long maximum", json.as_long(parsed("9223372036854775807"))!, 9223372036854775807);
    test.ck_eq("long minimum", json.as_long(parsed("-9223372036854775808"))!, -9223372036854775807 - 1);
    foreach (s in ["+1", "01", "-01", "1.", ".5", "1e+", "--1", "NaN", "inf", "1x"]) {
        let n = json.numtext(s);
        test.ck("invalid number: " + s, rejected(s) && json.as_long(n) == none
            && json.as_float(n) == none && invalid(n), "");
    };
    test.ck("unparsed whitespace is not a number", json.as_long(json.numtext(" 1")) == none
        && json.as_float(json.numtext("1 ")) == none, "");
    test.ck("exponent", json.as_float(parsed("-1.25E+3"))! == -1250.0, "");
    test.ck("negative exponent", json.as_float(parsed("12e-2"))! == 0.12, "");
    test.ck("large exponent on zero", json.as_float(parsed("0e9999999999999999999999"))! == 0.0, "");
    test.ck("overflow", json.as_float(parsed("1e309")) == none
        && json.as_float(parsed("1.7976931348623159e308")) == none, "");
    test.ck("underflow", json.as_float(parsed("1e-9999999999999999999999")) == none
        && json.as_float(parsed("2e-324")) == none, "");
    test.ck("round halfway to even", json.as_float(parsed("9007199254740993"))! == 9007199254740992.0
        && json.as_float(parsed("9007199254740995"))! == 9007199254740996.0, "");
    test.ck("long mantissa with cancelling exponent",
        json.as_float(parsed("1" + "0".repeat(1200) + "e-1200"))! == 1.0, "");
    foreach (x in [1.5, -1.25, 0.1, 0.000000001, 1.0000000000000002, 1.7976931348623157e308, 5e-324]) {
        let wire = json.stringify(json.real(x));
        test.ck("float round trip", json.as_float(parsed(wire))! == x, "");
    };
    test.ck_str("ordinary decimals", json.stringify(json.array([json.real(0.1), json.real(3.14)])), "[0.1,3.14]");
    test.ck_str("nonfinite numbers are not JSON tokens", json.stringify(json.real(1.0 / 0.0)), "null");
    test.ck("checked nonfinite", invalid(json.real(0.0 / 0.0)), "");

    test.group("Syntax, escapes and ranges");
    test.ck("trailing data", rejected("{} {}") && rejected("{} x") && rejected("{\"a\":1} junk"), "");
    test.ck("empty input", rejected("") && rejected("   \n "), "");
    if let json.Failure f = json.parse("{\"a\": }") {
        test.ck("unexpected token", f.error.start == 6 && f.error.end == 7 && f.error.message == "unexpected '}'", "");
    };
    if let json.Failure f = json.parse("{\"a\": 1} extra") {
        test.ck("first trailing byte", f.error.start == 9 && f.error.end == 10 && f.error.message == "trailing 'e'", "");
    };
    if let json.Failure f = json.parse(" ") {
        test.ck("empty range", f.error.start == 1 && f.error.end == 1 && f.error.message == "empty document", "");
    };
    test.ck_eq("empty object", len(json.as_obj(parsed("{}"))!), 0);
    let dup = parsed("{\"a\": 1, \"b\": 2, \"a\": 3}");
    test.ck_eq("last value wins", json.get_long(dup, "a", -1), 3);
    test.ck_str("first key position", tostring(keys(json.as_obj(dup)!)), "[a, b]");
    let map = json.as_obj(dup)!;
    map["b"] = json.array([json.str("s"), json.boolean(false), json.nul(), json.num(-4)]);
    test.ck_str("mutate and re-encode", json.stringify(dup), "{\"a\":3,\"b\":[\"s\",false,null,-4]}");
    test.ck_str("escape quote and backslash", json.escape("a\"b\\c"), "a\\\"b\\\\c");
    test.ck_str("control escapes", json.escape("\n\t\x00\x1f"), "\\n\\t\\u0000\\u001f");
    test.ck_str("unicode escapes", json.as_str(parsed("\"\\u0041\\u00e9\\u20ac\\ud83d\\ude00\""))!,
        "Aé€\xf0\x9f\x98\x80");
    test.ck("bad escapes", rejected("\"\\uD800\"") && rejected("\"\\uDC00\"")
        && rejected("\"\\uD800\\u0041\"") && rejected("\"\\u00x0\"") && rejected("\"\\q\""), "");
    test.ck("malformed UTF-8", rejected("\"\xed\xa0\x80\"") && invalid(json.str(chr(255))), "");
    test.ck_str("invalid UTF-8 replacement", json.stringify(json.str(chr(255))), "\"\\ufffd\"");

    test.group("Depth, formatting and comparison");
    let deep = "[".repeat(200) + "0" + "]".repeat(200);
    test.ck("nesting boundary", json.stringify(parsed(deep)) == deep, "");
    if let json.Failure f = json.parse("[" + deep + "]") {
        test.ck("nesting range", f.error.start == 200 && f.error.end == 201
            && f.error.message == "nesting limit exceeded", "");
    };
    let cycle = json.arr();
    let root = json.array(cycle);
    cycle += root;
    test.ck("cyclic values rejected", invalid(root), "");
    test.ck("bounded printer returns valid JSON", !rejected(json.stringify(root)), "");
    test.ck_str("pretty", json.pretty(v, 2, false), PRETTY);
    let members = json.obj();
    members["b"] = json.num(1);
    members["a"] = json.num(2);
    let unsorted = json.object(members);
    test.ck_str("sorted", json.pretty(unsorted, 0, true), "{\n\"a\": 2,\n\"b\": 1\n}");
    if let json.Text t = json.checked_stringify(unsorted) {
        test.ck_str("sorting did not mutate the object", t.value, "{\"b\":1,\"a\":2}");
    };
    test.ck("numbers compare as text", !json.same(parsed("1.5"), parsed("1.50")), "");
    test.ck("member order ignored", json.same(unsorted, parsed("{\"a\":2,\"b\":1}")), "");
    test.ck("absent does not equal null", !json.same(parsed("{\"x\":null}"), parsed("{\"y\":null}")), "");
    test.ck_eq("node count includes containers", json.node_count(v), 11);
    test.ck_eq("document depth", json.max_depth(v), 3);
    test.ck_eq("scalar depth", json.max_depth(json.num(1)), 1);
    test.report()
};

exit(main());
