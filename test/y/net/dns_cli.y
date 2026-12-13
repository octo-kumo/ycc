// The loopback server exercises a CNAME, a truncated UDP answer retried
// over TCP, NXDOMAIN and a malformed packet, separately from invalid input.
import net;
import io;

let port = tolong(argv()[1])!;
foreach (name in ["two.test", "trunc.test", "missing.test", "garbage.test", "x".pad_left(64, "x") + ".test"]) {
    match net.resolve_with(name, "127.0.0.1", port) {
        io.Strings ok => print(ok.value),
        io.Err err => print("error ", err.error.code)
    };
};
let literal: io.Strings = net.resolve("10.0.0.1");
let local: io.Strings = net.resolve("localhost");
print(literal.value, " ", local.value);
