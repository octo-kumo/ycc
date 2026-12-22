import net;
import io;
import ipc;

// Port and path validation must not silently wrap, truncate or reach DNS.
let invalid = net.connect("127.0.0.1", 65536) as io.Err;
let bad_path = ipc.connect("x".pad_left(108, "x")) as io.Err;
println(invalid.error.code, " ", bad_path.error.code);
let busy = net.listen(0) as net.Connected;
let port = net.local_port(busy.value) as io.Count;
let duplicate = net.listen(port.value) as io.Err;
println(port.value > 0, " ", duplicate.error.code);
net.close(busy.value);
let stale = net.accept(busy.value) as io.Err;
let bad_port = net.local_port(busy.value) as io.Err;
println(stale.error.code, " ", bad_port.error.code);

// Keep a socket bound but never listening for a deterministic refusal.
let refuser: net.Socket = { handle: os_call("y_os_socket", 2, 1, 0) };
let addr: [byte; 16] = [0; 16];
addr[0] = 2;
println(os_call("y_os_bind", refuser.handle, &addr[0], 16));
let refused_port = net.local_port(refuser) as io.Count;
let refused = net.connect("127.0.0.1", refused_port.value) as io.Err;
println(refused.error.operation, " ", refused.error.code);
let baseline = net.listen(0) as net.Connected;
let available = baseline.value.handle;
net.close(baseline.value);
let all_refused = true;
for i in 0..2000 {
    match net.connect("127.0.0.1", refused_port.value) {
        net.Connected ok => { all_refused = false; net.close(ok.value); },
        io.Err err => { if (err.error.code != -111) { all_refused = false; }; }
    };
};
let listener = net.listen(0) as net.Connected;
println(all_refused, " ", listener.value.handle == available);
net.close(refuser);

let local = net.local_port(listener.value) as io.Count;
let client = net.connect("127.0.0.1", local.value) as net.Connected;
let server = net.accept(listener.value) as net.Connected;
let src = net.reader(client.value);
let dst = net.writer(client.value);
let buf: [byte] = [0; 20];
println(src.read(buf, 0, 0), " ", src.read(buf, 0, -2), " ", dst.write(buf, 19, 2));
let sent = io.write_all(dst, bytes("from client")) as io.Count;
let received = io.read_exact(net.reader(server.value), sent.value) as io.Bytes;
println(from_bytes(received.value));
let payload = bytes("x".pad_left(5000, "x"));
let reply = io.write_all(net.writer(server.value), payload) as io.Count;
let whole = io.read_exact(src, reply.value) as io.Bytes;
println(len(whole.value), " ", whole.value == payload);
println(net.close(server.value) == none);
// Zero at EOF, a distinct truncation for exact reads, and no recycled fd
// through a borrowed adapter after a local close.
let ended = src.read(buf, 1, 1);
let truncated = io.read_exact(src, 1) as io.Err;
println(ended, " ", truncated.error.code == io.TRUNCATED);
net.close(client.value);
let other = net.listen(0) as net.Connected;
println(src.read(buf, 0, 8), " ", dst.write(buf, 1, 1), " ", net.close(client.value) == none);
println(io.succeeded(net.local_port(other.value)));
net.close(other.value);
net.close(listener.value);
