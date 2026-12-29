// File and external codec failures must stop fixture generation.
import std.fs;
import yt from "../../src/tools/ytest/yt.y";

export { read_must, write_must, tool };

def read_must(path: str) -> Result<[byte], str> {
    match fs.read(path) {
        { value: b } => { value: b },
        { error: e } => { error: f"cannot read {path}: {e.operation} ({e.code})" }
    }
}

def write_must(path: str, data: [byte]) -> Result<long, str> {
    match fs.write(path, data) {
        { value: n } => n,
        { error: e } => { error: f"cannot write {path}: {e.operation} ({e.code})" }
    }
}

def tool(args: [str]) -> Result<yt.Res, str> {
    let c = yt.cmd(args);
    c.timeout = 120;
    let r = yt.run(c);
    if r.timed_out { fail "timed out: " + join(args, " "); }
    if r.code != 0 {
        let detail = if r.err.trim() != "" { yt.first_line(r.err) }
        else if r.out.trim() != "" { yt.first_line(r.out) } else { f"exit {r.code}" };
        fail "command failed: " + join(args, " ") + ": " + detail;
    }
    { value: r }
}
