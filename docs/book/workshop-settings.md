# Workshop: Read a Settings File

A print shop keeps the number of copies for a job in a small JSON file. The operator enters `2` and expects two copies. A misspelled filename, a missing brace and a number in quotes should give **different explanations**. None should silently select a default.

Start with text you can see. Stay in memory until you can tell a syntax problem from a shape problem. Only then add the file.

## Recognize a complete document

```y,runnable
import std.json;
let text = "{\"copies\":2}"
match json.parse(text, 512) {
    { value: doc } => println(json.stringify(doc)),
    { error: e } => println("syntax at byte ", e.start)
}
```

```output
{"copies":2}
```

The outer quotes and backslashes belong to the Y literal. The JSON text contains neither those outer quotes nor the backslashes. The limit of 512 is a byte budget for this small document.

Replace the text with just `"{"`. Input ends after the opening brace. Expect `syntax at byte 1`: the first byte is numbered zero. No document is passed on.

## Ask for the field you need

Leave text parsing out for a moment. Use a [JSON literal](std-json.md) so there is no doubt that the document is well formed.

```y,runnable
import std.json;
type Settings = { copies: long }
let doc = json{copies: 2}
match json.decode<Settings>(doc) {
    { value: s } => println(s.copies),
    { error: e } => println(e.path, " needs ", e.expected)
}
```

```output
2
```

`Settings` is the type the rest of the program wants. After the decoder succeeds, `s.copies` is an ordinary `long`. There is no field lookup to repeat.

## Read a path in an error

Change only the representation of the number.

```y,runnable
import std.json;
type Settings = { copies: long }
let doc = json{copies: "2"}
match json.decode<Settings>(doc) {
    { value: s } => println(s.copies),
    { error: e } => println(e.path, " needs ", e.expected)
}
```

```output
$.copies needs long
```

`$` stands for the root document. The dot and the name point to one field. The quotation marks are not a syntax mistake: this is valid JSON containing a string. The decoder was asked for an integer. Removing the quotes changes **the type of the value**, not the name of the field.

## Share a return type

Our caller needs to distinguish both failures. Which field would you use to report a byte position? Which field would identify the part of a document? They belong to **different** error types.

```y,runnable
import std.json;
type Settings = { copies: long }
type Problem = json.Error | json.DecodeError

def parse_settings(text: str) -> Result<Settings, Problem> {
    let doc = try json.parse(text, 512)
    let settings = try json.decode<Settings>(doc)
    { value: settings }
}

if let { value: s } = parse_settings("{\"copies\":2}") {
    println(s.copies)
}
```

```output
2
```

Read the function from top to bottom with each input. For `{`, the **first** `try` returns an error. For the quoted number, the first succeeds and the **second** returns an error. Only the correct input reaches the last line.

Why not end the function with just `json.decode<Settings>(doc)`? Its error type is only `json.DecodeError`. The whole result is not the result type promised here. `try` can forward that individual error as a member of `Problem`. On success we put the settings into our own result.

## Report the reason at the boundary

Keep the parser and replace the success-only check with a caller that handles both cases. Predict the three lines before running it.

```y,runnable
import std.json;
type Settings = { copies: long }
type Problem = json.Error | json.DecodeError
def parse_settings(text: str) -> Result<Settings, Problem> {
    let doc = try json.parse(text, 512)
    let settings = try json.decode<Settings>(doc)
    { value: settings }
}
def explain(e: Problem) -> str {
    match e {
        json.Error err => f"syntax at byte {err.start}",
        json.DecodeError err => f"{err.path} needs {err.expected}"
    }
}
for text in ["{\"copies\":2}", "{", "{\"copies\":\"2\"}"] {
    match parse_settings(text) {
        { value: s } => println(s.copies),
        { error: e } => println(explain(e))
    }
}
```

```output
2
syntax at byte 1
$.copies needs long
```

The inner match in `explain` tells you exactly which fields are available. Notice what the parser **does not** decide: which stream to print on, what language the message should use, or whether to give the operator a second chance.

## Put the good input on disk

Move to a fresh scratch directory. Save this setup program as `sample.y` and run it once. It **replaces** `settings.json` if the file already exists.

```y,native
import std.fs;
let text = "{\"copies\":2}\n"
match fs.write_text("settings.json", text) {
    { value: n } => println(n, " bytes"),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
13 bytes
```

Twelve bytes describe the document; the last byte ends the line. Inspect `settings.json` in a text editor. The file holds plain JSON, not a quoted Y literal. From now on keep the file and change only the reader.

## Add the file boundary

Save this last program as `load.y` in the same directory. Run `ycc run load.y`. The settings reader now returns one of **three** errors. The file operation enforces the byte limit before the parser sees the text.

```y,native
import std.fs;
import std.io;
import std.json;
type Settings = { copies: long }
type Problem = io.Error | json.Error | json.DecodeError
def load(file: str) -> Result<Settings, Problem> {
    let text = try fs.read_text(file, 512)
    let doc = try json.parse(text)
    let settings = try json.decode<Settings>(doc)
    { value: settings }
}
def explain(e: Problem) -> str {
    match e {
        io.Error err => f"{err.operation} failed",
        json.Error err => f"syntax at byte {err.start}",
        json.DecodeError err => f"{err.path} needs {err.expected}"
    }
}
match load("settings.json") {
    { value: s } => println("copies: ", s.copies),
    { error: e } => println(explain(e))
}
```

```output
copies: 2
```

Only the first line inside `load` is about the filesystem. The parser does not need to know the filename. Only one new arm was needed in `explain`. An application can add the filename when printing the diagnostic and use standard error; this small test keeps all three messages on the same stream.

## Check each failure independently

Change **only one input at a time**. Do not run `sample.y` again between an edit and the test: it would overwrite the evidence.

For the first test, temporarily rename `settings.json`. Restore its name before the other tests. In each of those, replace its contents with the text shown, without a trailing newline.

| Input | Expected line | Last step |
|---|---|---|
| Missing file | `open failed` | Read |
| `{` | `syntax at byte 1` | Parse |
| `{"copies":"2"}` | `$.copies needs long` | Decode |
| `{"copies":0}` | `copies: 0` | Success |

The last row is not a mistake in the decoder. Zero **is** an integer. The print shop may require a positive number. Write that rule as a separate test of the decoded settings, as in the [score sheet](practice-scores.md). Test zero and one side by side.

For a complete command, compare [the toolkit configuration reader](../../examples/toolkit-cli/read_config.y). Find where it supplies a path, how it distinguishes the size limit and where the final exit status is chosen.
