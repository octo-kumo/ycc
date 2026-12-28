type IoErr = { operation: str, code: long };
type JsonErr = { message: str, offset: long };
type RegexErr = { pattern: str, pos: long };
type LoadErr = IoErr | JsonErr;
type AllErr = IoErr | JsonErr | RegexErr;

def read_cfg(ok: bool) -> Result<str, IoErr> {
    if (ok) { { value: "42" } }
    else { { error: { operation: "open", code: 2 } } }
}

def parse_cfg(s: str) -> Result<long, JsonErr> {
    if (s == "42") { { value: 42 } }
    else { { error: { message: "bad", offset: 3 } } }
}

def compile_pat(p: str) -> Result<str, RegexErr> {
    if (p == "ok") { { value: p } }
    else { { error: { pattern: p, pos: 1 } } }
}

def write_ok(ok: bool) -> Result<void, IoErr> {
    if !ok { fail { operation: "write", code: 5 } }
}

def load2(r_ok: bool, text: str) -> Result<long, LoadErr> {
    let raw = try read_cfg(r_ok);
    let src = if (text == "") { raw } else { text };
    let n = try parse_cfg(src);
    { value: n }
}

def load3(r_ok: bool, text: str, pat: str) -> Result<long, AllErr> {
    let raw = try read_cfg(r_ok);
    let src = if (text == "") { raw } else { text };
    let n = try parse_cfg(src);
    let _ = try compile_pat(pat);
    { value: n }
}

def save_all(w_ok: bool) -> Result<void, IoErr> {
    try write_ok(w_ok);
}

def save_in_result(w_ok: bool) -> Result<long, AllErr> {
    try write_ok(w_ok);
    { value: 99 }
}

def void_from_result(r_ok: bool) -> Result<void, IoErr> {
    let _ = try read_cfg(r_ok);
}

def wrap_res<T, E>(v: T) -> Result<T, E> {
    { value: v }
}

def describe2(r: Result<long, LoadErr>) -> str {
    match r {
        { value: v } => f"ok:{v}",
        { error: er } => match er {
            IoErr e => f"io:{e.operation}:{e.code}",
            JsonErr e => f"json:{e.message}:{e.offset}",
        },
    }
}

def describe3(r: Result<long, AllErr>) -> str {
    match r {
        { value: v } => f"ok:{v}",
        { error: er } => match er {
            IoErr e => f"io:{e.operation}:{e.code}",
            JsonErr e => f"json:{e.message}:{e.offset}",
            RegexErr e => f"re:{e.pattern}:{e.pos}",
        },
    }
}

println(describe2(load2(true, "")));
println(describe2(load2(false, "")));
println(describe2(load2(true, "xx")));
println(describe3(load3(true, "", "ok")));
println(describe3(load3(false, "", "ok")));
println(describe3(load3(true, "xx", "ok")));
println(describe3(load3(true, "", "bad")));
println(if (save_all(true) is Ok<void>) { "save:ok" } else { "save:err" });
println(match save_all(false) {
    { error: e } => f"save:{e.operation}:{e.code}",
    Ok<void> _ => "save:ok",
});
println(describe3(save_in_result(true)));
println(describe3(save_in_result(false)));
println(match void_from_result(false) {
    { error: e } => f"void:{e.operation}:{e.code}",
    Ok<void> _ => "void:ok",
});
let gr: Result<long, IoErr> = wrap_res<long, IoErr>(7);
println(match gr {
    { value: v } => f"gen:{v}",
    { error: _ } => "gen:err",
});
