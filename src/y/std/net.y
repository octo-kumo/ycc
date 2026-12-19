// std/net.y — IPv4 streams and name resolution. TCP and local sockets
// share one resource and the same byte streams. A socket is owned by the
// caller; all adapters borrow it and see it become closed together.
import io;
import fs;

export {
    Socket, Connected, SocketResult, connect, listen, accept, local_port,
    reader, writer, read, write, set_timeout, Ready, ReadyResult, wait_readable,
    close, serve, resolve, resolve_with, is_quad
};

type Socket = { handle: long };
type Connected = { value: Socket };
type SocketResult = Connected | io.Err;
type Ready = { value: bool };
type ReadyResult = Ready | io.Err;

/** Release a socket once, invalidating every borrowed reader and writer. */
def close(s: Socket) -> io.Error? {
    if (s.handle < 0) { return none; };
    let fd = s.handle;
    s.handle = -1;
    let code = os_call("y_os_closesocket", fd);
    if (code < 0) { return some({ operation: "close socket", code: code }); };
    none
};

/** Receive up to count bytes. A nonempty read returns zero only on EOF. */
def read(s: Socket, buf: [byte], offset: long, count: long) -> long {
    if (!io.valid_range(buf, offset, count)) { return io.INVALID; };
    if (count == 0) { return 0; };
    if (s.handle < 0) { return io.CLOSED; };
    let n = if (count > 2147483647) { 2147483647 } else { count };
    let got = os_call("y_os_recv", s.handle, &buf[offset], n);
    while (got == -4) { got = os_call("y_os_recv", s.handle, &buf[offset], n); };
    got
};

/** One possibly short send. MSG_NOSIGNAL keeps a broken pipe a returned error. */
def write(s: Socket, buf: [byte], offset: long, count: long) -> long {
    if (!io.valid_range(buf, offset, count)) { return io.INVALID; };
    if (count == 0) { return 0; };
    if (s.handle < 0) { return io.CLOSED; };
    let n = if (count > 2147483647) { 2147483647 } else { count };
    let sent = os_call("y_os_send", s.handle, &buf[offset], n, 16384);
    while (sent == -4) { sent = os_call("y_os_send", s.handle, &buf[offset], n, 16384); };
    if (sent == 0) { io.NO_PROGRESS } else { sent }
};

def reader(s: Socket) -> io.Reader {
    { read: def (buf: [byte], offset: long, count: long) -> long { read(s, buf, offset, count) } }
};

def writer(s: Socket) -> io.Writer {
    { write: def (buf: [byte], offset: long, count: long) -> long { write(s, buf, offset, count) } }
};

/** Wait for bytes or hangup. False means timeout, a negative ms waits indefinitely. */
def wait_readable(s: Socket, ms: long) -> ReadyResult {
    if (s.handle < 0) { return io.error("poll", io.CLOSED); };
    if (ms > 2147483647) { return io.error("poll", io.INVALID); };
    let p: [long; 1] = [0; 1];
    p[0] = s.handle | (1 << 32);
    let n = os_call("y_os_poll", &p[0], 1, if (ms < 0) { -1 } else { ms });
    if (n < 0) { return io.error("poll", n); };
    if ((p[0] & (32 << 48)) != 0) { return io.error("poll", io.CLOSED); };
    let ready: Ready = { value: n > 0 };
    ready
};

// SO_RCVTIMEO and SO_SNDTIMEO are unsigned 32-bit milliseconds on Windows.
const MAX_TIMEOUT = 4294967;

/** Set receive and send timeouts in seconds; zero disables them. */
def set_timeout(s: Socket, seconds: long) -> io.Error? {
    if (seconds < 0 || seconds > MAX_TIMEOUT) { return some({ operation: "socket timeout", code: io.INVALID }); };
    if (s.handle < 0) { return some({ operation: "socket timeout", code: io.CLOSED }); };
    let tv: [long; 2] = [0; 2];
    tv[0] = seconds;
    let r = os_call("y_os_setsockopt", s.handle, 1, 20, &tv[0], 16);
    if (r < 0) { return some({ operation: "receive timeout", code: r }); };
    r = os_call("y_os_setsockopt", s.handle, 1, 21, &tv[0], 16);
    if (r < 0) { return some({ operation: "send timeout", code: r }); };
    none
};

// sockaddr_in: the family in host order and the port in network order.
// Every caller has validated both the dotted quad and the port.
def address(host: str, port: long) -> [byte; 16] {
    let a: [byte; 16] = [0; 16];
    a[0] = 2;
    a[2] = (port >> 8) as byte;
    a[3] = port as byte;
    let at = 4;
    for i in 0..len(host) {
        if (host[i] == '.') { at += 1; } else { a[at] = (a[at] * 10 + host[i] - '0') as byte; };
    };
    a
};

def dial(host: str, port: long, kind: long, timeout: long) -> SocketResult {
    let fd = os_call("y_os_socket", 2, kind | 524288, 0);
    if (fd < 0) { return io.error("socket", fd); };
    let s: Socket = { handle: fd };
    if let some(err) = set_timeout(s, timeout) {
        close(s);
        return io.error(err.operation, err.code);
    };
    let a = address(host, port);
    let code = os_call("y_os_connect", fd, &a[0], 16);
    if (code < 0) {
        close(s);
        return io.error("connect", code);
    };
    let ok: Connected = { value: s };
    ok
};

/** Resolve host and try each IPv4 address. The timeout is in seconds. */
def connect(host: str, port: long, timeout: long = 30) -> SocketResult {
    if (port < 1 || port > 65535 || timeout < 0 || timeout > MAX_TIMEOUT) { return io.error("connect", io.INVALID); };
    if (is_quad(host)) { return dial(host, port, 1, timeout); };
    let result = resolve_host(host);
    if let io.Err err = result { return err; };
    let found = result as io.Strings;
    if (len(found.value) == 0) { return io.error("resolve", -2); };
    let last = dial(found.value[0], port, 1, timeout);
    for i in 1..len(found.value) {
        if let Connected ok = last { return ok; };
        last = dial(found.value[i], port, 1, timeout);
    };
    last
};

/** Open a TCP listener on all interfaces. Port zero lets the OS choose. */
def listen(port: long, backlog: long = 16) -> SocketResult {
    if (port < 0 || port > 65535 || backlog < 0 || backlog > 2147483647) { return io.error("listen", io.INVALID); };
    let fd = os_call("y_os_socket", 2, 524289, 0);
    if (fd < 0) { return io.error("socket", fd); };
    let s: Socket = { handle: fd };
    let a = address("0.0.0.0", port);
    let code = os_call("y_os_bind", fd, &a[0], 16);
    if (code < 0) {
        close(s);
        return io.error("bind", code);
    };
    code = os_call("y_os_listen", fd, backlog);
    if (code < 0) {
        close(s);
        return io.error("listen", code);
    };
    let ok: Connected = { value: s };
    ok
};

/** Accept one connection, retrying only interrupted calls. */
def accept(listener: Socket) -> SocketResult {
    if (listener.handle < 0) { return io.error("accept", io.CLOSED); };
    let fd = os_call("y_os_accept", listener.handle);
    while (fd == -4) { fd = os_call("y_os_accept", listener.handle); };
    if (fd < 0) { return io.error("accept", fd); };
    let ok: Connected = { value: { handle: fd } };
    ok
};

def local_port(s: Socket) -> io.CountResult {
    if (s.handle < 0) { return io.error("local port", io.CLOSED); };
    let a: [byte; 16] = [0; 16];
    let size: [long; 1] = [16; 1];
    let code = os_call("y_os_getsockname", s.handle, &a[0], &size[0]);
    if (code < 0) { return io.error("local port", code); };
    let port: io.Count = { value: a[2] * 256 + a[3] };
    port
};

/** Handle borrowed connections sequentially. Return false from the handler
 to stop normally. The loop closes each connection and the listener. */
def serve(port: long, handler: (Socket) -> bool, timeout: long = 30) -> io.Error? {
    if (timeout < 0 || timeout > MAX_TIMEOUT) { return some({ operation: "socket timeout", code: io.INVALID }); };
    let opened = listen(port);
    if let io.Err err = opened { return some(err.error); };
    let listener = opened as Connected;
    let more = true;
    let failure: io.Error? = none;
    while (more && failure == none) {
        let incoming = accept(listener.value);
        if let io.Err err = incoming { failure = some(err.error); break; };
        let peer = incoming as Connected;
        failure = set_timeout(peer.value, timeout);
        if (failure == none) { more = handler(peer.value); };
        let closed = close(peer.value);
        if (failure == none) { failure = closed; };
    };
    let closed = close(listener.value);
    if (failure != none) { failure } else { closed }
};

// ── names: hosts file, then DNS (RFC 1035) ─────────────────────────────

/** An IPv4 literal consists of four decimal octets. */
def is_quad(s: str) -> bool {
    let parts = 1;
    let digits = 0;
    let value = 0;
    for i in 0..len(s) {
        let c = s[i];
        if (c == '.') {
            if (digits == 0 || parts == 4) { return false; };
            parts += 1;
            digits = 0;
            value = 0;
        } else {
            if (c < '0' || c > '9' || digits == 3) { return false; };
            digits += 1;
            value = value * 10 + c - '0';
            if (value > 255) { return false; };
        };
    };
    parts == 4 && digits > 0
};

/** IPv4 addresses from a literal, the hosts file or the system resolvers.
 A valid answer without A records is empty; a failed lookup is an error. */
def resolve(name: str) -> io.StringsResult {
    if (is_quad(name)) {
        let literal: io.Strings = { value: [name] };
        return literal;
    };
    resolve_host(name)
};

def resolve_host(name: str) -> io.StringsResult {
    if (len(name) == 0 || len(name) > 254) { return io.error("resolve", io.INVALID); };
    let local: io.Strings = { value: hosts_lookup(name) };
    if (len(local.value) > 0) { return local; };
    let conf = resolv_conf();
    let names: [str] = [];
    if (index_of(name, ".") < 0) {
        foreach (d in conf.search) { names += name + "." + d; };
    };
    names += name;
    let last: io.StringsResult = local;
    foreach (n in names) {
        foreach (ns in conf.servers) {
            last = resolve_with(n, ns, 53);
            if let io.Strings found = last {
                if (len(found.value) > 0) { return found; };
            };
        };
    };
    last
};

/** Ask an IPv4 DNS server, retrying truncated UDP answers over TCP.
 Each call has a fresh socket and a private, randomly generated query ID. */
def resolve_with(name: str, server: str, port: long) -> io.StringsResult {
    if (!is_quad(server) || port < 1 || port > 65535) { return io.error("DNS server", io.INVALID); };
    let q = dns_query(name);
    if (len(q) == 0) { return io.error("DNS name", io.INVALID); };
    let got = 0;
    while (got < 2) {
        let n = os_call("y_os_random", &q[got], 2 - got);
        if (n == -4) { continue; };
        if (n <= 0) { return io.error("DNS query ID", if (n < 0) { n } else { io.NO_PROGRESS }); };
        got += n;
    };
    let reply = query(q, server, port, 2);
    if let io.Bytes udp = reply {
        if ((udp.value[2] & 2) != 0) { reply = query(q, server, port, 1); };
    };
    if let io.Err err = reply { return err; };
    let packet = reply as io.Bytes;
    dns_answers(packet.value, q)
};

def resolv_conf() -> { servers: [str], search: [str] } {
    let servers: [str] = [];
    let search: [str] = [];
    let text = "";
    if let io.Text conf = fs.read_text("/etc/resolv.conf") {
        text = conf.value;
    } else {
        let buf: [byte; 1024] = [0; 1024];
        let n = os_call("y_os_dns_servers", &buf[0], 1024);
        if (n > 0) { text = from_bytes(buf[0:n]); };
    };
    foreach (line in text.lines()) {
        let f = words(line);
        if (len(f) >= 2 && f[0] == "nameserver" && is_quad(f[1])) { servers += f[1]; };
        if (len(f) >= 2 && (f[0] == "search" || f[0] == "domain")) { search = f[1:len(f)]; };
    };
    if (len(servers) == 0) { servers += "127.0.0.1"; };
    { servers: servers, search: search }
};

def hosts_lookup(name: str) -> [str] {
    let out: [str] = [];
    let want = name.lower();
    let text = fs.read_text("/etc/hosts");
    if let io.Err _ = text { text = fs.read_text("C:/Windows/System32/drivers/etc/hosts"); };
    if let io.Text hosts = text {
        foreach (line in hosts.value.lines()) {
            let f = words(line);
            if (len(f) >= 2 && is_quad(f[0])) {
                for i in 1..len(f) {
                    if (f[i].lower() == want) {
                        let duplicate = false;
                        foreach (addr in out) { if (addr == f[0]) { duplicate = true; break; }; };
                        if (!duplicate) { out += f[0]; };
                        break;
                    };
                };
            };
        };
    };
    out
};

// Whitespace-separated fields before a '#' comment.
def words(s: str) -> [str] {
    let out: [str] = [];
    let start = -1;
    let i = 0;
    while (i <= len(s)) {
        let end = i == len(s) || s[i] == '#';
        let blank = end || s[i] == ' ' || s[i] == '\t' || s[i] == '\r';
        if (blank && start >= 0) {
            out += s[start:i];
            start = -1;
        } else if (!blank && start < 0) { start = i; };
        if (end) { break; };
        i += 1;
    };
    out
};

def dns_query(name: str) -> [byte] {
    let invalid: [byte] = [];
    let end = len(name);
    if (end > 0 && name[end - 1] == '.') { end -= 1; };
    if (end == 0 || end > 253) { return invalid; };
    let q: [byte] = [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0];
    let start = 0;
    let i = 0;
    while (i <= end) {
        if (i == end || name[i] == '.') {
            if (i == start || i - start > 63) { return invalid; };
            q += (i - start) as byte;
            while (start < i) { q += name[start]; start += 1; };
            start += 1;
        };
        i += 1;
    };
    q += [0, 0, 1, 0, 1];
    q
};

def query(q: [byte], server: str, port: long, kind: long) -> io.BytesResult {
    let opened = dial(server, port, kind, if (kind == 2) { 2 } else { 3 });
    if let io.Err err = opened { return err; };
    let s = opened as Connected;
    let response = if (kind == 2) { dns_udp(s.value, q) } else { dns_tcp(s.value, q) };
    close(s.value);
    response
};

def dns_udp(s: Socket, q: [byte]) -> io.BytesResult {
    let buf: [byte] = [0; 4096];
    let code = io.MALFORMED;
    for attempt in 0..2 {
        let sent = write(s, q, 0, len(q));
        if (sent != len(q)) { return io.error("DNS send", if (sent < 0) { sent } else { io.NO_PROGRESS }); };
        let n = read(s, buf, 0, len(buf));
        if (n < 0) {
            if (n != -11 && n != -110) { return io.error("DNS receive", n); };
            code = n;
        } else if (n >= 12 && buf[0] == q[0] && buf[1] == q[1]) {
            let ok: io.Bytes = { value: buf[0:n] };
            return ok;
        };
    };
    io.error("DNS receive", code)
};

def dns_tcp(s: Socket, q: [byte]) -> io.BytesResult {
    let msg: [byte] = [];
    msg += (len(q) >> 8) as byte;
    msg += (len(q) & 255) as byte;
    msg += q;
    if let io.Err err = io.write_all(writer(s), msg) { return err; };
    let src = reader(s);
    let size = io.read_exact(src, 2);
    if let io.Err err = size { return err; };
    let prefix = size as io.Bytes;
    io.read_exact(src, prefix.value[0] * 256 + prefix.value[1])
};

// Verify the echoed question and parse the complete answer section. Never
// return a partial address list from a malformed packet.
def dns_answers(r: [byte], q: [byte]) -> io.StringsResult {
    let n = len(r);
    if (n < len(q) || r[0] != q[0] || r[1] != q[1] || (r[2] & 250) != 128 || r[4] != 0 || r[5] != 1) {
        return io.error("DNS answer", io.MALFORMED);
    };
    for i in 12..len(q) {
        if (r[i] != q[i]) { return io.error("DNS question", io.MALFORMED); };
    };
    let rcode = r[3] & 15;
    if (rcode == 3) { return io.error("DNS name not found", -2); };
    if (rcode != 0) { return io.error("DNS response code " + rcode as str, -71); };
    let an = r[6] * 256 + r[7];
    let p = len(q);
    let out: [str] = [];
    for i in 0..an {
        p = dns_skip_name(r, p);
        if (p < 0 || p + 10 > n) { return io.error("DNS record", io.MALFORMED); };
        let typ = r[p] * 256 + r[p + 1];
        let cls = r[p + 2] * 256 + r[p + 3];
        let size = r[p + 8] * 256 + r[p + 9];
        p += 10;
        if (p + size > n) { return io.error("DNS record", io.MALFORMED); };
        if (typ == 1 && cls == 1) {
            if (size != 4) { return io.error("DNS A record", io.MALFORMED); };
            out += r[p] as str + "." + r[p + 1] as str + "." + r[p + 2] as str + "." + r[p + 3] as str;
        };
        p += size;
    };
    let ok: io.Strings = { value: out };
    ok
};

def dns_skip_name(r: [byte], p: long) -> long {
    let at = p;
    while (at < len(r)) {
        let b = r[at];
        if (b == 0) { return at + 1; };
        if ((b & 192) == 192) {
            if (at + 1 >= len(r) || (b & 63) * 256 + r[at + 1] >= at) { return -1; };
            return at + 2;
        };
        if (b > 63) { return -1; };
        at += 1 + b;
    };
    -1
};
