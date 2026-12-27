# std.json — Read and write JSON

Treat parsing and decoding as separate questions. Is this valid JSON text? Does the resulting document describe the kind of value your program needs? A file can pass the first test and fail the second.

## Parse bounded input

```y,runnable
import std.json;
match json.parse("{\"name\":\"Ada\"}", 4096) {
    { value: doc } => println(doc.get_str("name", "anonymous")),
    { error: e } => println(e.start, ":", e.end, " ", e.message)
}
```

```output
Ada
```

The limit is in bytes. Remove the final closing brace **inside** the string. Instead of the name you will see a syntax error with a byte interval. The end offset is excluded. A default passed to `get_str` does not hide a parse error.

## Construct a document

```y,runnable
import std.json;
let count = 2
let doc = json{name: "Ada", visits: (count + 1)}
println(json.stringify(doc))
```

```output
{"name":"Ada","visits":3}
```

The adjacent `json{` introduces a JSON object rather than a Y record. Parentheses mark an embedded Y expression. Use `json[1, "two", null]` for a heterogeneous JSON array. The resulting type is `json.Val`, a union of the JSON kinds.

## Tell null from absence

```y,runnable
import std.json;
let doc = json{note: null}
if let some(v) = doc.field("note") {
    println(v.is_null())
}
println(doc.field("title") == none)
```

```output
true
true
```

Both tests are true for different reasons. The key `note` exists and its value is JSON null. The key `title` does not exist. Dot access, a dynamic key and an array subscript also produce options on dynamic JSON values.

## Check a value's kind

```y,runnable
import std.json;
let items = json[5, "5"]
for i in 0..2 {
    if let some(v) = items.index(i) {
        println(v.as_long() ?? -1)
    }
}
```

```output
5
-1
```

Only the first item is a number. The second is text, not a request to convert text to an integer. `as_bool`, `as_str`, `as_arr` and `as_obj` similarly let you check before use. Choose `get_long` or `get_str` when a missing or unsuitable field really should select the same default.

## Choose when to default

```y,runnable
import std.json;
let doc = json{copies: 0, pages: "3"}
println(doc.get_long("copies", 1))
println(doc.get_long("pages", 1))
println(doc.get_long("sides", 1))
```

```output
0
1
1
```

A present integer wins even if it is zero. Both a string and a missing key select the fallback. This is a policy decision. If a user mistyped a page count, silently using one might be worse than reporting the wrong type.

## Read an array field

```y,runnable
import std.json;
let doc = json{cities: ["Oslo", "Lima"]}
if let some(cities) = doc.get_arr("cities") {
    for city in cities {
        if let some(name) = city.as_str() { println(name) }
    }
}
```

```output
Oslo
Lima
```

Checking the container says nothing yet about the kind of each element. Add the number 7 to the array and see what this loop does. It skips non-strings. When a malformed element must reject the whole input, use a typed decoder rather than silently skipping it.

## Visit keys you did not know in advance

```y,runnable
import std.json;
let doc = json{draft: false, color: true, title: "Sample"}
if let some(fields) = doc.as_obj() {
    for key, value in fields {
        if let some(flag) = value.as_bool() {
            println(key, "=", flag)
        }
    }
}
```

```output
draft=false
color=true
```

The outer check requires an object. The inner check selects Boolean values. It keeps `false` because the option is present. The title is skipped because the value is a string. With an array at the root the outer check would fail, even for an array of Booleans.

## Interpret a number

```y,runnable
import std.json;
let distance = json.numtext("1.5e2")
println(distance.as_long())
println(distance.as_float())
```

```output
none
150.000000
```

The spelling includes an exponent. Although the mathematical value is an integer, `as_long` accepts an integer spelling only. `as_float` accepts the exponent. A JSON number holds the spelling so a round trip need not change the digits. For a value already held in Y use `json.num` for a long and `json.real` for a float. Do not pass arbitrary text to `numtext` and assume it has been checked.

## Build an object with dynamic keys

```y,runnable
import std.json;
let members = json.obj()
for name in ["red", "green"] {
    members[name] = json.boolean(true)
}
println(json.stringify(json.object(members)))
```

```output
{"red":true,"green":true}
```

The result preserves insertion order. `obj` creates a mutable map of JSON values; `object` wraps it as one JSON value. For an array the corresponding pair is `arr` and `array`. Construct strings with `json.str` and an explicit null with `json.nul`. Let the serializer handle escaping rather than pasting the keys into source text.

## Build a row with a missing measurement

```y,runnable
import std.json;
let cells = json.arr()
cells += json.num(7)
cells += json.nul()
cells += json.real(1.25)
let row = json.array(cells)
println(json.stringify(row))
```

```output
[7,null,1.25]
```

The missing reading occupies a position. Omitting it entirely would move the last measurement into the wrong column. The array holds JSON values, so each addition explicitly chooses a JSON kind.

## Inspect the root of a row

```y,runnable
import std.json;
let row = json[7, null, 1.25]
if let some(cells) = row.as_arr() {
    println(cells.length)
    println(cells[1].is_null())
}
```

```output
3
true
```

Use `as_arr` on the value itself. Use `get_arr` to look up a field first. The fixed input above has three cells. For an input from elsewhere, confirm the required number of columns before indexing.

## Escape a string

Here the Y string contains a real newline. Compare escaping those contents with writing a complete JSON string value.

```y,runnable
import std.json;
let title = "one\ntwo"
println(json.escape(title))
println(json.stringify(json.str(title)))
```

```output
one\ntwo
"one\ntwo"
```

In both lines a backslash and a letter `n` stand for the newline. Only the second line has surrounding quotes. Use `stringify` for a complete value. Do not pass an already escaped string to it: that would encode the backslash itself as data.

## Decode a schema with std.json.decode

```y,runnable
import std.json;
type User = { name: str, active?: bool }
let doc = json{name: "Ada"}
match json.decode<User>(doc) {
    { value: u } => println(u.name),
    { error: e } => println(e.path, " expected ", e.expected)
}
```

```output
Ada
```

Replace the string with `17`. The document is still valid, but the error identifies the path and the expected type. Missing optional fields become `none`. Extra keys are ignored. Validate any stricter policy explicitly.

## Encode a typed value with std.json.encode

```y,runnable
import std.json;
type User = { name: str, active: bool }
let user: User = { name: "Ada", active: true }
let doc = json.encode(user)
println(json.pretty(doc, 2, true))
```

```output
{
  "active": true,
  "name": "Ada"
}
```

The indentation is two spaces and the final flag requests sorted keys. `json.encode` creates a tree, not a string. Use `json.stringify(user)` when you need compact text directly. Options encode as their payload or null.

The compiler supplies `json.encode<T>(value)` and `json.decode<T>(doc)` in addition to the module declarations below. Decoding returns `Result<T, json.DecodeError>`. Supported shapes include nested records, enums, arrays and maps with string or fieldless enum keys. An enum without payload encodes its case name; a payload case uses an object keyed by that name.

## Compare documents, not formatting

```y,runnable
import std.json;
let a = json{x: 1, y: 2}
let b = json{y: 2, x: 1}
println(json.same(a, b))
```

```output
true
```

Use `same` for tree comparison rather than object identity or whitespace in serialized text. Object key order does not matter here. Number spelling does: `1` and `1.0` are different number texts.

## Reject malformed output

```y,runnable
import std.json;
let bad = json.numtext("01")
if let { error: e } = json.checked_stringify(bad) {
    println(e.message)
}
```

```output
invalid JSON number
```

The number constructor preserved the two digits, but a leading zero here violates JSON's number grammar. The checked writer reports an error instead of substituting a new value. Ordinary `stringify` can replace invalid numbers with null. Use the checked writer when that would lose information.

## Measure a tree

```y,runnable
import std.json;
let doc = json{values: [1, 2]}
println(json.node_count(doc))
println(json.max_depth(doc))
```

```output
4
3
```

There are four nodes: the object, the array and the two numbers. The longest path contains three nodes. A key names an edge, not an extra string node. These measurements inspect a tree you already have; use the byte limit on `parse` to bound the input before building one.

## Choose between a schema and a dynamic tree

Try the [settings file workshop](workshop-settings.md) to handle file, parse and decode errors separately. Compare [the configuration reader](../../examples/toolkit-cli/read_config.y), which decodes a known record type, with [the page example](../../examples/play/page.y), which inspects a field in a much larger document. Identify the field each actually needs. Then ask what a missing field should mean in each program. The page program makes an external request; you can read the code without running it.
