import process;
import io;

// Inherited output interleaves with the parent's writes in program order.
def run_shell(script: str) -> void {
    region {
        match process.run(process.shell(script)) {
            process.Exited done => println(done.value.code),
            io.Err err => println(err.error.operation)
        };
    }
};
run_shell("echo hello from exec");
run_shell("exit 3");
run_shell("true");
run_shell("false");
let word = "world";
run_shell("echo hello " + word);
print("before\n");
run_shell("echo middle");
print("after\n");
run_shell("definitely-not-a-real-command-xyz 2>/dev/null");
