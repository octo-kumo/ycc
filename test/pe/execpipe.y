import process;
import io;

def run_shell(script: str) -> void {
    match process.run(process.shell(script)) {
        process.Exited done => println(done.value.code),
        io.Err err => println(err.error.operation)
    };
};

def capture(cmd: process.Command, data: str) -> void {
    match process.capture(cmd, bytes(data)) {
        process.Captured ok => println("[", from_bytes(ok.value.stdout).replace("\r", ""), "] ", ok.value.status.code),
        process.CaptureFailed err => println(err.error.operation)
    };
};
print("before\n");
run_shell("echo hello from exec >nul");
run_shell("exit 3");
run_shell("ver >nul");
run_shell("definitely-not-a-real-command-xyz 2>nul");
print("after\n");
capture(process.shell("echo hello"), "");
capture(process.command("sort.exe", []), "pear\r\napple\r\nfig\r\n");
match process.start(process.command("sort.exe", [])) {
    process.Started ok => {
        let child = ok.value;
        println(io.count_option(io.write_all(child.stdin, bytes("b\r\na\r\n")))!);
        child.close_input();
        println("[", from_bytes(io.bytes_option(io.read_all(child.stdout))!).replace("\r", ""), "]");
        println(process.succeeded(process.close(child)));
    },
    io.Err err => println(err.error.operation)
};
capture(process.shell("exit 513"), "");
