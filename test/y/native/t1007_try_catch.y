type IoErr = { operation: str, code: long };
type JsonErr = { message: str, offset: long };
type RegexErr = { pattern: str, pos: long };

def read_cfg(ok: bool) -> Result<str, IoErr> {
    if (ok) { { value: "42" } }
    else { { error: { operation: "open", code: 2 } } }
}

def parse_cfg(s: str) -> Result<long, JsonErr> {
    if (s == "42") { { value: 42 } }
    else { { error: { message: "bad", offset: 3 } } }
}

def fail_regex() -> Result<long, RegexErr> {
    { error: { pattern: "x[", pos: 1 } }
}

def check_opt(ok: bool) -> IoErr? {
    if (ok) { none }
    else { some({ operation: "sync", code: 9 }) }
}

// Expression form: recover with value
let v1 = try parse_cfg("bad") catch {
    JsonErr e => {
        println(f"recover:{e.message}:{e.offset}");
        10
    },
};
println(f"v1:{v1}");

let v2 = try parse_cfg("42") catch {
    JsonErr _ => 10,
};
println(f"v2:{v2}");

// Expression form: early return
def early_ret(s: str) -> long {
    let n = try parse_cfg(s) catch {
        JsonErr e => {
            println(f"early:{e.offset}");
            return -1;
        },
    };
    n + 1
}
println(f"er:{early_ret("bad")}");
println(f"er_ok:{early_ret("42")}");

// Block form with multiple error types and defer cleanup
def run_block(mode: long) -> void {
    try {
        defer { println("defer:run"); };
        let s = try read_cfg(mode != 1);
        let text = if (mode == 2) { "xx" } else { s };
        let n = try parse_cfg(text);
        try check_opt(mode != 3);
        println(f"block:ok:{n}");
    } catch {
        IoErr e => println(f"block:io:{e.operation}:{e.code}"),
        JsonErr e => println(f"block:json:{e.message}:{e.offset}"),
    };
}
run_block(0);
run_block(1);
run_block(2);
run_block(3);

// Block form with wildcard arm
def run_wild() -> void {
    try {
        let _ = try read_cfg(true);
        let _ = try fail_regex();
    } catch {
        IoErr e => println(f"wild:io:{e.code}"),
        _ => println("wild:other"),
    };
}
run_wild();

// Expression form on Error?
try check_opt(false) catch {
    IoErr e => println(f"opt:{e.operation}:{e.code}"),
};
