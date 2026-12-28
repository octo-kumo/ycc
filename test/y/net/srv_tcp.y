import net;
import io;

let args = argv();
let port = (args[1] to long)!;
let limit = if (len(args) > 2) { (args[2] to long)! } else { 2 };
let requests = 0;

def handler(peer: net.Socket) -> bool {
    requests += 1;
    if (requests >= limit) { return false; };
    if let { error: _ } = peer.reader().read_exact(4) { return false; };
    match peer.writer().write_all(bytes("tcp-ok")) {
        { value: _ } => true,
        { error: _ } => false
    }
};

if let { error: err } = net.serve(port, handler) {
    println(err.operation, ": ", err.code);
    exit(1);
};
exit(if (requests == limit) { 0 } else { 1 });
