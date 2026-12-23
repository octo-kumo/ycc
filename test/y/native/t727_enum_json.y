// An enum in JSON: a case without fields is its name, another an object that
// names it. Defaults fill in what is left out; a bad value is reported by path.
import json;
enum Color { Red, Green, Blue }
enum Tok(line: long = 1) { Eof, Id { name: str }, Num { v: long = 7, c: Color = Color.Green }, Neg { v: long = -3, s: str = "a\"b", ch: byte = 'x', ok: bool = true } }
type Car = { name: str, color: Color, alt: Color?, all: [Color] };
let c: Car = { name: "a", color: Color.Red, alt: some(Color.Blue), all: [Color.Green, Color.Red] };
let text = json.stringify(c);
println(text);
def dec(s: str) {
    match json.parse(s) { { value } => match json.decode<Car>(value) { { value: v } => println(v), { error } => println(error.path, ": expected ", error.expected) }, _ => println("syntax") }
}
dec(text);
dec("{\"name\":\"a\",\"color\":\"Pink\",\"all\":[]}");
dec("{\"name\":\"a\",\"color\":\"Red\",\"all\":[\"Blue\", 3]}");
dec("{\"name\":\"a\",\"color\":\"Blue\",\"all\":[]}");
let ts: [Tok] = [Tok.Eof { line: 3 }, Tok.Id { name: "x", line: 2 }, Tok.Num {}, Tok.Neg {}];
let tj = json.stringify(ts);
println(tj);
def dect(s: str) {
    match json.parse(s) { { value } => match json.decode<[Tok]>(value) { { value: v } => println(v), { error } => println(error.path, ": expected ", error.expected) }, _ => println("syntax") }
}
dect(tj);
dect("[\"Num\", \"Neg\", {\"Id\": {\"name\": \"q\"}}, {\"Num\": {\"v\": 1, \"c\": \"Blue\"}}]");
dect("[\"Id\"]");
dect("[{\"Id\": {\"name\": 3}}]");
dect("[{\"Id\": {\"name\": \"3\"}, \"Num\": {}}]");
dect("[{\"Id\": 3}]");
let m: {Color => long} = { };
m[Color.Red] = 1; m[Color.Blue] = 2;
println(json.stringify(m));
match json.decode<{Color => long}>(json.encode(m)) { { value } => println(value), { error } => println(error) };
match json.decode<{Color => long}>(unwrap(jv("{\"Red\":3,\"Pink\":4}"))) { { value } => println(value), { error } => println(error) };

println(json.stringify(Color.Red), json.stringify(Tok.Eof), json.stringify(some(Color.Green)));
def jv(s: str) -> json.Val? { match json.parse(s) { { value } => some(value), _ => none } }
