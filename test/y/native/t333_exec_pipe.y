import process;
import io;


def report(command: process.Command, input: [byte], limit: long = 1048576) -> void {
    match process.capture(command, input, limit) {
        { value: out } => {
            println(out.status.code, "/", out.status.signal, " [", from_bytes(out.stdout), "] [", from_bytes(out.stderr), "]");
        },
        { error: err } => {
            println(err.operation, " ", err.code, " reaped=", err.status != none);
        }
    };
};

report(process.shell("read x; echo R:$x; printf problem >&2; exit 3"), bytes("line\n"));
report(process.shell(""), []);
report(process.shell("exit 127"), []);
report(process.shell("kill -TERM $$"), []);
report(process.command("/no-such-y-command", []), []);
report(process.command("printf", ["<%s>", "a b", "", "$HOME; echo not-a-command"]), []);
report(process.command("printf", ["x\x00y"]), []);
report(process.shell("printf abc"), [], 3);
report(process.shell("printf abc"), [], 2);

// A stream borrowed before close cannot write through a recycled descriptor.
match process.start(process.shell("read x; echo got:$x")) {
    { value: child } => {
        let writer = child.stdin;
        println((if let { value: _v } = (io.write_all(writer, bytes("hi\n"))) { some(_v) } else { none })!);
        child.close_input();
        println("[", from_bytes((if let { value: _v } = (io.read_all(child.stdout)) { some(_v) } else { none })!), "]");
        println((if let { value: _ } = process.close(child) { true } else { false }), " ", (if let { value: _ } = process.close(child) { true } else { false }));
        println(writer.write(bytes("x"), 0, 1) == io.CLOSED);
    },
    { error: err } => println(err.operation)
};

// Each stream exceeds pipe capacity. The child fills both outputs before
// reading any input; a write-then-read or serial stdout/stderr loop hangs.
let data = bytes("x".repeat(1048576));
let flood = process.shell("head -c 524288 /dev/zero; head -c 524288 /dev/zero >&2; cat");
match process.capture(flood, data) {
    { value: out } => {
        println(out.status.code, " ", len(out.stdout), " ", len(out.stderr), " ", out.stdout[len(out.stdout) - 1] == 'x');
    },
    { error: err } => println(err.operation)
};
// Only write after the child confirms it closed fd 0, so this is EPIPE
// rather than a race with a successful write into an empty socket buffer.
match process.start(process.shell("exec 0<&-; printf ready")) {
    { value: child } => {
        let ready = (if let { value: _v } = (io.read_exact(child.stdout, 5)) { some(_v) } else { none })!;
        match process.communicate(child, ready) {
            { error: err } => println(err.operation, " ", err.code, " reaped=", err.status != none),
            { value: _ } => println("write succeeded")
        };
    },
    { error: err } => println(err.operation)
};
