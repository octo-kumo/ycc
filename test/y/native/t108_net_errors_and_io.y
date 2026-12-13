import net;
import io;
import ipc;

// Port and path validation must not silently wrap, truncate or reach DNS.
let invalid: io.Err = net.connect("127.0.0.1", 65536);
let bad_path: io.Err = ipc.connect("x".pad_left(108, "x"));
print(invalid.error.code, " ", bad_path.error.code);
let busy: net.Connected = net.listen(0);
let port: io.Count = net.local_port(busy.value);
let duplicate: io.Err = net.listen(port.value);
print(port.value > 0, " ", duplicate.error.code);
net.close(busy.value);
let stale: io.Err = net.accept(busy.value);
let bad_port: io.Err = net.local_port(busy.value);
print(stale.error.code, " ", bad_port.error.code);

// Keep a socket bound but never listening for a deterministic refusal.
let refuser: net.Socket = { handle: os_call("y_os_socket", 2, 1, 0) };
let addr: [byte; 16] = [0; 16];
addr[0] = 2;
print(os_call("y_os_bind", refuser.handle, &addr[0], 16));
let refused_port: io.Count = net.local_port(refuser);
let refused: io.Err = net.connect("127.0.0.1", refused_port.value);
print(refused.error.operation, " ", refused.error.code);
let baseline: net.Connected = net.listen(0);
let available = baseline.value.handle;
net.close(baseline.value);
let all_refused = true;
for i in 0..2000 {
    match net.connect("127.0.0.1", refused_port.value) {
        net.Connected ok => { all_refused = false; net.close(ok.value); },
        io.Err err => { if (err.error.code != -111) { all_refused = false; }; }
    };
};
let listener: net.Connected = net.listen(0);
print(all_refused, " ", listener.value.handle == available);
net.close(refuser);

let local: io.Count = net.local_port(listener.value);
let client: net.Connected = net.connect("127.0.0.1", local.value);
let server: net.Connected = net.accept(listener.value);
let src = net.reader(client.value);
let dst = net.writer(client.value);
let buf: [byte] = [0; 20];
print(src.read(buf, 0, 0), " ", src.read(buf, 0, -2), " ", dst.write(buf, 19, 2));
let sent: io.Count = io.write_all(dst, bytes("from client"));
let received: io.Bytes = io.read_exact(net.reader(server.value), sent.value);
print(from_bytes(received.value));
let payload = bytes("x".pad_left(5000, "x"));
let reply: io.Count = io.write_all(net.writer(server.value), payload);
let whole: io.Bytes = io.read_exact(src, reply.value);
print(len(whole.value), " ", whole.value == payload);
print(net.close(server.value) == none);
// Zero at EOF, a distinct truncation for exact reads, and no recycled fd
// through a borrowed adapter after a local close.
let ended = src.read(buf, 1, 1);
let truncated: io.Err = io.read_exact(src, 1);
print(ended, " ", truncated.error.code == io.TRUNCATED);
net.close(client.value);
let other: net.Connected = net.listen(0);
print(src.read(buf, 0, 8), " ", dst.write(buf, 1, 1), " ", net.close(client.value) == none);
print(io.succeeded(net.local_port(other.value)));
net.close(other.value);
net.close(listener.value);
