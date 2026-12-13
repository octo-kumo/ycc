import process;
import io;

// Inherited output interleaves with the parent's writes in program order.
def run_shell(script: str) -> void {
    region {
        match process.run(process.shell(script)) {
            process.Exited done => print(done.value.code),
            io.Err err => print(err.error.operation)
        };
    }
};
run_shell("echo hello from exec");
run_shell("exit 3");
run_shell("true");
run_shell("false");
let word = "world";
run_shell("echo hello " + word);
puts("before\n");
run_shell("echo middle");
puts("after\n");
run_shell("definitely-not-a-real-command-xyz 2>/dev/null");
