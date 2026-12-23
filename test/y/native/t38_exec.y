import process;
import io;

// Inherited output interleaves with the parent's writes in program order.
def run_shell(script: str) -> void {
    region {
        match process.run(process.shell(script)) {
            { value: done } => println(done.code),
            { error: err } => println(err.operation)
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
