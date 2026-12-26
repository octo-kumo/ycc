// A timed receive is an error, not EOF. Poll and stream results must
// agree across Winsock and Linux on data, timeout and remote hangup.
import std.net;
import std.io;

try {
    let srv = try net.listen(0, 4);
    defer srv.close();
    let port = try srv.local_port();
    let client = try net.connect("127.0.0.1", port, 1);
    defer client.close();
    let conn = try srv.accept();
    defer conn.close();
    println(client.handle >= 0 && conn.handle >= 0);
    let src = client.reader();
    let buf: [byte] = [0; 16];
    let t0 = clock_us();
    let nothing = src.read(buf, 0, len(buf));
    let dt = clock_us() - t0;
    println(nothing < 0, " ", dt < 4000000, " ", dt >= 500000);

    println(try client.wait_readable(100));
    try conn.writer().write_all(b"x");
    println(try client.wait_readable(1000));
    let got = src.read(buf, 0, len(buf));
    println(from_bytes(buf[:got]));
    println(try client.wait_readable(100));
    try conn.close();
    println(try client.wait_readable(1000));
    println(src.read(buf, 0, len(buf)) != 0);
    let addresses = try net.resolve("localhost");
    println(len(addresses) > 0 && addresses[0] == "127.0.0.1");
} catch {
    io.Error err => { eprintln(err.operation, " ", err.code); exit(1); }
};
