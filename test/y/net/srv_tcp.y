import net;
import io;

let args = argv();
let port = (args[1] to long)!;
let limit = if (len(args) > 2) { (args[2] to long)! } else { 2 };
let requests = 0;

def handler(peer: net.Socket) -> bool {
    requests += 1;
    if (requests >= limit) { return false; };
    if let io.Err _ = io.read_exact(net.reader(peer), 4) { return false; };
    io.succeeded(io.write_all(net.writer(peer), bytes("tcp-ok")))
};

if let some(err) = net.serve(port, handler) {
    println(err.operation, ": ", err.code);
    exit(1);
};
exit(if (requests == limit) { 0 } else { 1 });
