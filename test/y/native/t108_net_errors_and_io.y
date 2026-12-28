import net;
import io;


// Port and path validation must not silently wrap, truncate or reach DNS.
let invalid = (if let { error: _e } = (net.connect("127.0.0.1", 65536)) { some(_e) } else { none })!;
let bad_path = (if let { error: _e } = (net.connect_unix("x".pad_left(108, "x"))) { some(_e) } else { none })!;
println(invalid.code, " ", bad_path.code);
let busy = (if let { value: _v } = (net.listen(0)) { some(_v) } else { none })!;
let port = (if let { value: _v } = (net.local_port(busy)) { some(_v) } else { none })!;
let duplicate = (if let { error: _e } = (net.listen(port)) { some(_e) } else { none })!;
println(port > 0, " ", duplicate.code);
net.close(busy);
let stale = (if let { error: _e } = (net.accept(busy)) { some(_e) } else { none })!;
let bad_port = (if let { error: _e } = (net.local_port(busy)) { some(_e) } else { none })!;
println(stale.code, " ", bad_port.code);

// Keep a socket bound but never listening for a deterministic refusal.
let refuser: net.Socket = { handle: os_call("y_os_socket", 2, 1, 0) };
let addr: [byte; 16] = [0; 16];
addr[0] = 2;
println(os_call("y_os_bind", refuser.handle, &addr[0], 16));
let refused_port = (if let { value: _v } = (net.local_port(refuser)) { some(_v) } else { none })!;
let refused = (if let { error: _e } = (net.connect("127.0.0.1", refused_port)) { some(_e) } else { none })!;
println(refused.operation, " ", refused.code);
let baseline = (if let { value: _v } = (net.listen(0)) { some(_v) } else { none })!;
let available = baseline.handle;
net.close(baseline);
let all_refused = true;
for i in 0..2000 {
    match net.connect("127.0.0.1", refused_port) {
        { value: v } => { all_refused = false; net.close(v); },
        { error: err } => { if (err.code != -111) { all_refused = false; }; }
    };
};
let listener = (if let { value: _v } = (net.listen(0)) { some(_v) } else { none })!;
println(all_refused, " ", listener.handle == available);
net.close(refuser);

let local = (if let { value: _v } = (net.local_port(listener)) { some(_v) } else { none })!;
let client = (if let { value: _v } = (net.connect("127.0.0.1", local)) { some(_v) } else { none })!;
let server = (if let { value: _v } = (net.accept(listener)) { some(_v) } else { none })!;
let src = net.reader(client);
let dst = net.writer(client);
let buf: [byte] = [0; 20];
println(src.read(buf, 0, 0), " ", src.read(buf, 0, -2), " ", dst.write(buf, 19, 2));
let sent = (if let { value: _v } = (io.write_all(dst, bytes("from client"))) { some(_v) } else { none })!;
let received = (if let { value: _v } = (io.read_exact(net.reader(server), sent)) { some(_v) } else { none })!;
println(from_bytes(received));
let payload = bytes("x".pad_left(5000, "x"));
let reply = (if let { value: _v } = (io.write_all(net.writer(server), payload)) { some(_v) } else { none })!;
let whole = (if let { value: _v } = (io.read_exact(src, reply)) { some(_v) } else { none })!;
println(len(whole), " ", whole == payload);
println(net.close(server) is Ok<void>);
// Zero at EOF, a distinct truncation for exact reads, and no recycled fd
// through a borrowed adapter after a local close.
let ended = src.read(buf, 1, 1);
let truncated = (if let { error: _e } = (io.read_exact(src, 1)) { some(_e) } else { none })!;
println(ended, " ", truncated.code == io.TRUNCATED);
net.close(client);
let other = (if let { value: _v } = (net.listen(0)) { some(_v) } else { none })!;
println(src.read(buf, 0, 8), " ", dst.write(buf, 1, 1), " ", net.close(client) is Ok<void>);
println((if let { value: _ } = (net.local_port(other)) { true } else { false }));
net.close(other);
net.close(listener);
