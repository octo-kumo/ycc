// streams.y -- check the CLI's output streams and status independently.
//
// Run from the repository root:
//   ./ynew run --gc=auto test/cli/streams.y -- ./ynew
import fs;
import std.env;
import std.json;
import std.path;
import yt from "../../src/tools/ytest/yt.y";

def die(msg: str) -> void {
    eprintln(msg);
    yt.cleanup();
    exit(1);
};

def require(ok: bool, msg: str) {
    if (!ok) { die(msg); };
};

def normalize(p: str) -> str {
    let cwd = match env.cwd() { { value: c } => c, { error: _ } => "." };
    let full = if (p.starts_with("/")) { p } else { cwd + "/" + p };
    let parts: [str] = [];
    foreach (seg in full.split("/")) {
        if (seg == "" || seg == ".") { continue; };
        if (seg == "..") {
            if (parts.length > 0) { parts.remove(parts.length - 1); };
        } else {
            parts += seg;
        };
    };
    "/" + join(parts, "/")
};

def put(path: str, text: str) {
    if let { error: e } = fs.write_text(path, text) {
        die("cannot write " + path + ": " + e.operation + " " + e.code as str);
    };
};

def run_cmd(args: [str]) -> yt.Res {
    let c = yt.raw_cmd(args);
    c.timeout = 60;
    yt.run(c)
};

def diagnostic_message(raw: str) -> str {
    match json.parse(raw, 4096) {
        { value: doc } => {
            if let some(v) = doc.field("message") {
                if let some(s) = v.as_str() { return s; };
            };
            die("diagnostic JSON has no string message: " + raw);
            ""
        },
        { error: e } => { die("invalid diagnostic JSON: " + e.message + ": " + raw); "" }
    }
};

type Probe = { code: str, command: str, status: long, output: str, expected: str, extra: [str] };

let av = argv();
if (av.length < 2) {
    eprintln("usage: streams.y COMPILER");
    exit(2);
};
let compiler = av[1];
let root = path.dirname(path.dirname(normalize(av[0])));
let work = yt.tmp_dir("streams");
let src = work + "/probe.y";

// The spawn case pins --gc=never (the checked lifetime mode) so the CLI
// diagnostic streams are still exercised now that the default is --gc=auto.
let cases: [Probe] = [
    { code: "def f() { let unused = 1; }; f();", command: "check", status: 0, output: "", expected: "unused", extra: [] },
    { code: "let x: long = true;", command: "check", status: 1, output: "", expected: "expected long", extra: [] },
    { code: "def f() -> long { let t = spawn { 7 }; join t }; exit(f());", command: "check", status: 1, output: "", expected: "spawn", extra: ["--gc=never"] },
    { code: "let x: long? = none; println(x!);", command: "run", status: 1, output: "", expected: "unwrap of none", extra: [] },
    { code: "println(\"ok\");", command: "run", status: 0, output: "ok\n", expected: "", extra: [] },
];

let flag_sets: [[str]] = [[], ["--diagnostics=json"]];
for flags in flag_sets {
    for c in cases {
        if (flags.length > 0 && c.command == "run") { continue; };
        put(src, c.code);
        let result = run_cmd([compiler, c.command] + flags + c.extra + [src]);
        require(result.code == c.status && result.out == c.output,
            "command [" + join([compiler, c.command] + flags + c.extra + [src], " ") + "] exit "
            + result.code as str + " stdout '" + result.out + "', expected exit " + c.status as str
            + " stdout '" + c.output + "', stderr '" + result.err + "'");
        let message = result.err;
        if (flags.length > 0 && c.command == "check") {
            message = diagnostic_message(result.err);
        };
        require(message.contains(c.expected) && ((c.expected != "") == (message != "")),
            "command [" + join([compiler, c.command] + flags + c.extra + [src], " ")
            + "] stderr '" + result.err + "' (message '" + message + "') did not match '"
            + c.expected + "'");
    };
};

put(src, "print(\"ok \", 1)\nprintln(\"!\")\nprintln()\neprint(\"bad \", 2)\neprintln(\"!\")\neprintln()");
let stream_res = run_cmd([compiler, "run", src]);
require(stream_res.code == 0 && stream_res.out == "ok 1!\n\n" && stream_res.err == "bad 2!\n\n",
    "streams exit " + stream_res.code as str + " stdout '" + stream_res.out + "' stderr '"
    + stream_res.err + "'");

let fixture = root + "/y/native/t427_strict_heap.y";
for level in ["default", "extra", "heap", "all"] {
    let result = run_cmd([compiler, "check", "--gc=auto", "-W", level, fixture]);
    require(result.code == 0 && result.out == "",
        "-W " + level + " exit " + result.code as str + " stdout '" + result.out + "' stderr '"
        + result.err + "'");
    require(result.err.contains("warning: heap:") == (level == "heap" || level == "all"),
        "-W " + level + " heap warning presence wrong: '" + result.err + "'");
};

yt.cleanup();
