import std.process;
import std.io;

def run_shell(script: str) -> void {
    match process.shell(script).run() {
        { value: status } => println(status.code),
        { error } => println(error.operation)
    };
};

def report_capture(cmd: process.Command, data: [byte]) -> void {
    match cmd.capture(data, 1024) {
        { value: out } => println("[", from_bytes(out.stdout).replace("\r", ""), "] ", out.status.code),
        { error } => println(error.operation)
    };
};

println("before");
run_shell("echo hello from exec >nul");
run_shell("exit 3");
run_shell("ver >nul");
run_shell("definitely-not-a-real-command-xyz 2>nul");
println("after");
report_capture(process.shell("echo hello"), b"");
report_capture(process.command("sort.exe", []), b"pear\r\napple\r\nfig\r\n");
try {
    let child = try process.command("sort.exe", []).start();
    defer { println(process.succeeded(child.close())); };
    println(try child.stdin.write_all(b"b\r\na\r\n"));
    try child.close_input();
    let output = try child.stdout.read_all(1024);
    println("[", from_bytes(output).replace("\r", ""), "]");
} catch {
    io.Error err => { eprintln(err.operation, " ", err.code); exit(1); }
};
report_capture(process.shell("exit 513"), b"");
