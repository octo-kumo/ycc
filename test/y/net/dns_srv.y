// A fake DNS server for src/tools/ytest/su_net.y, on UDP and TCP port argv[1] of
// 127.0.0.1: two.test is a CNAME of real.test, which has 10.1.2.3 and
// 10.4.5.6; trunc.test answers truncated over UDP, then in full (10.7.8.9)
// over TCP; garbage.test gets a packet that claims answers it does not
// hold; anything else is NXDOMAIN. It prints "ready" once both sockets
// are bound, and serves until it is killed.
import net;
import io;

let port = (argv()[1] to long)!;

// The name a query asks for (its first question), labels joined by dots.
def qname(q: [byte]) -> str {
    let parts: [str] = [];
    let p = 12;
    while (p < len(q) && q[p] != 0) {
        let n: long = q[p];
        parts += from_bytes(q[p + 1:p + 1 + n]);
        p = p + 1 + n;
    };
    join(parts, ".")
};

// The bytes of a query's question: its name, type and class.
def question(q: [byte]) -> [byte] {
    let p = 12;
    while (p < len(q) && q[p] != 0) { p = p + 1 + q[p]; };
    q[12:p + 5]
};

// A name in labels, ending in a zero byte.
def labels(name: str) -> [byte] {
    let out: [byte] = [];
    foreach (l in name.split(".")) {
        out += len(l) as byte;
        out += bytes(l);
    };
    out += 0;
    out
};

// A resource record: owner (bytes), type, class IN, a TTL of 60, rdata.
def rr(owner: [byte], typ: long, rdata: [byte]) -> [byte] {
    let out: [byte] = [];
    out += owner;
    out += 0;
    out += typ as byte;
    out += 0;
    out += 1;
    out += [0, 0, 0, 60];
    out += ((len(rdata) >> 8) & 255) as byte;
    out += (len(rdata) & 255) as byte;
    out += rdata;
    out
};

// The answer to query q: its ID and question, flags (QR, AA, RD as asked,
// RA; tc: truncated) and rcode, then `count` answer records `body`.
def reply(q: [byte], tc: bool, rcode: long, count: long, body: [byte]) -> [byte] {
    let out: [byte] = [];
    out += q[0];
    out += q[1];
    let f1 = 128 | 4 | (q[2] & 1);
    if (tc) { f1 = f1 | 2; };
    out += f1 as byte;
    out += (128 | rcode) as byte;
    let counts: [byte] = [0, 1, 0, count as byte, 0, 0, 0, 0];
    out += counts;
    out += question(q);
    out += body;
    out
};

// two.test's answer: a CNAME to real.test, then its two A records, owned
// through a pointer to the CNAME's data.
def two_body(q: [byte]) -> [byte] {
    let qlen = len(question(q));
    let target = labels("real.test");
    let top: [byte] = [192, 12];
    let body = rr(top, 5, target);
    let at = 12 + qlen + 12;
    let owner: [byte] = [];
    owner += (192 | (at >> 8)) as byte;
    owner += at as byte;
    let a1: [byte] = [10, 1, 2, 3];
    let a2: [byte] = [10, 4, 5, 6];
    body += rr(owner, 1, a1);
    body += rr(owner, 1, a2);
    body
};

def send_to(fd: long, data: [byte], from: [byte; 16]) -> long {
    syscall(44, fd, &data[0], len(data), 0, &from[0], 16)
};

// The full answer to a truncated query, over one TCP connection.
def serve_tcp(listener: net.Socket) {
    if let net.Connected c = net.accept(listener) {
        let src = net.reader(c.value);
        if let io.Bytes prefix = io.read_exact(src, 2) {
            let size = prefix.value[0] * 256 + prefix.value[1];
            if let io.Bytes got = io.read_exact(src, size) {
                let top: [byte] = [192, 12];
                let addr: [byte] = [10, 7, 8, 9];
                let full = reply(got.value, false, 0, 1, rr(top, 1, addr));
                let msg: [byte] = [];
                msg += ((len(full) >> 8) & 255) as byte;
                msg += (len(full) & 255) as byte;
                msg += full;
                io.write_all(net.writer(c.value), msg);
            };
        };
        net.close(c.value);
    };
};

let ufd = syscall(41, 2, 2, 0);
let a: [byte; 16] = [0; 16];
a[0] = 2;
a[2] = (port >> 8) as byte;
a[3] = port as byte;
a[4] = 127;
a[7] = 1;
if (syscall(49, ufd, &a[0], 16) != 0) { exit(2); };
let opened = net.listen(port, 4);
if let io.Err _ = opened { exit(2); };
let listener = opened as net.Connected;
print("ready\n");
while (true) {
    let buf: [byte; 512] = [0; 512];
    let from: [byte; 16] = [0; 16];
    let fl: [long; 1] = [16; 1];
    let k = syscall(45, ufd, &buf[0], 512, 0, &from[0], &fl[0]);
    if (k >= 17) {
        let q = buf[0:k];
        let name = qname(q);
        if (name == "two.test") {
            send_to(ufd, reply(q, false, 0, 3, two_body(q)), from);
        } else if (name == "trunc.test") {
            send_to(ufd, reply(q, true, 0, 0, []), from);
            serve_tcp(listener.value);
        } else if (name == "garbage.test") {
            let junk: [byte] = [192, 12, 0, 1, 0, 1, 0, 0];
            send_to(ufd, reply(q, false, 0, 5, junk), from);
        } else {
            send_to(ufd, reply(q, false, 3, 0, []), from);
        };
    };
};
