// expect-error: cannot propagate
type IoErr = { code: long };
type JsonErr = { msg: str };

def bad_json() -> Result<long, JsonErr> {
    { error: { msg: "bad" } }
}

def f() -> Result<long, IoErr> {
    let n = try bad_json();
    { value: n }
}
