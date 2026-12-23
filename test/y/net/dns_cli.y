// The loopback server exercises a CNAME, a truncated UDP answer retried
// over TCP, NXDOMAIN and a malformed packet, separately from invalid input.
import net;
import io;

let port = (argv()[1] to long)!;
foreach (name in ["two.test", "trunc.test", "missing.test", "garbage.test", "x".pad_left(64, "x") + ".test"]) {
    match net.resolve_with(name, "127.0.0.1", port) {
        { value: ok } => println(ok),
        { error: err } => println("error ", err.code)
    };
};
let literal = (net.resolve("10.0.0.1") as { value: [str] }).value;
let local = (net.resolve("localhost") as { value: [str] }).value;
println(literal, " ", local);
