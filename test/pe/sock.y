// A timed receive is an error, not EOF. Poll and stream results must
// agree across Winsock and Linux on data, timeout and remote hangup.
import net;
import io;

let srv: net.Connected = net.listen(0, 4);
let port: io.Count = net.local_port(srv.value);
let client: net.Connected = net.connect("127.0.0.1", port.value, 1);
let conn: net.Connected = net.accept(srv.value);
print(client.value.handle >= 0 && conn.value.handle >= 0);
let src = net.reader(client.value);
let buf: [byte] = [0; 16];
let t0 = clock_us();
let nothing = src.read(buf, 0, len(buf));
let dt = clock_us() - t0;
print(nothing < 0, " ", dt < 4000000, " ", dt >= 500000);

def ready(ms: long) -> bool {
    let result: net.Ready = net.wait_readable(client.value, ms);
    result.value
};

print(ready(100));
io.write_all(net.writer(conn.value), bytes("x"));
print(ready(1000));
let got = src.read(buf, 0, len(buf));
print(from_bytes(buf[:got]));
print(ready(100));
net.close(conn.value);
print(ready(1000));
print(src.read(buf, 0, len(buf)) != 0);
net.close(client.value);
net.close(srv.value);
let r: io.Strings = net.resolve("localhost");
print(len(r.value) > 0 && r.value[0] == "127.0.0.1");
