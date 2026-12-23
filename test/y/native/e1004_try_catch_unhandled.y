// expect-error: 'try' cannot propagate { msg: str } into catch handler expecting { code: long }
type IoErr = { code: long };
type JsonErr = { msg: str };

def bad_json() -> Result<long, JsonErr> {
    { error: { msg: "bad" } }
}

try {
    let _ = try bad_json();
} catch {
    IoErr e => println(e.code),
};
