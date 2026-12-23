// su_net.y -- the net, http and tls modules over loopback.
//
// The blocking listeners (http_server.serve, net.serve): the first connection is
// the readiness probe, the next one makes each handler exit cleanly, and one
// serves 100 connections under `ulimit -n 32` (an fd leak per accept fails
// it). Then the resolver against a fake DNS server (test/y/net/dns_srv.y), the
// http client against test/y/net/http_srv.y, and the TLS 1.3 client against
// `openssl s_server` when the machine has openssl. Every program is built by
// both copies, which must agree byte for byte.
import fs;
import path;
import net;
import io;
import yt;
import yc;

let W = "";
let SEED = 0;

// A port in 20000..60000, different in every case and every try.
def random_port() -> long {
    SEED = (SEED * 6364136223846793005 + 1442695040888963407 + clock_us()) & 9223372036854775807;
    20000 + (SEED >> 20) % 40001
};

// Both copies build test/y/net/NAME.y to the same bytes: W/NAME.ref, W/NAME.copy.
def pair(name: str) -> bool {
    let src = yc.ROOT + "/test/y/net/" + name + ".y";
    let r = yc.compile(yc.YREF, [], src, W + "/" + name + ".ref", 60);
    if (r.code != 0) {
        yt.fail(name + " reference compile", yt.clip(r.out, 300));
        return false;
    };
    let c = yc.compile(yc.CYCC, [], src, W + "/" + name + ".copy", 60);
    if (c.code != 0) {
        yt.fail(name + " C-copy compile", yt.clip(c.out, 300));
        return false;
    };
    yt.check(name + " compiler parity", yt.same_file(W + "/" + name + ".ref", W + "/" + name + ".copy"),
        "compiled server binaries differ")
};

def server(argv: [str], nofile: long) -> yt.Proc {
    let c = yt.cmd(argv);
    c.merge = true;
    c.timeout = 20;
    c.nofile = nofile;
    c.out = yt.tmp("srv");
    yt.start(c)
};

def stop(p: yt.Proc) {
    yt.kill(p);
    yt.wait(p);
};

// Connect to 127.0.0.1:port, send `req`, read to EOF within 3 s: the reply,
// or none when there was no connection or no clean end.
def request(port: long, req: str, read: bool) -> str? {
    let connection = net.connect("127.0.0.1", port, 3);
    if let { error: _ } = connection { return none; };
    let c = (connection as { value: net.Socket }).value;
    if (req != "" && !(if let { value: _ } = (io.write_all(net.writer(c), bytes(req))) { true } else { false })) {
        net.close(c);
        return none;
    };
    if (!read) {
        net.close(c);
        return some("");
    };
    let out: [byte] = [];
    let buf: [byte] = [0; 4096];
    let deadline = clock_us() + 3000000;
    let src = net.reader(c);
    let reply: str? = none;
    while (true) {
        let left = (deadline - clock_us()) / 1000;
        if (left <= 0) { break; };
        let poll = net.wait_readable(c, left);
        if let { error: _ } = poll { break; };
        let ready = (poll as { value: bool }).value;
        if (!ready) { break; };
        let k = src.read(buf, 0, len(buf));
        if (k < 0) { break; };
        if (k == 0) { reply = some(from_bytes(out)); break; };
        out += buf[0:k];
    };
    net.close(c);
    reply
};

// Start a listener and probe it until it answers `want` (20 ports, 5 s each):
// the server and its port, or the server with port 0 and the reason in `why`.
def listener(bin: str, limit: long, nofile: long, probe: str, want: str, why: [str]) -> yt.Proc {
    for attempt in 0..20 {
        let port = random_port();
        let p = server([bin, port as str, limit as str], nofile);
        let polls = 0;
        while (polls < 50 && yt.alive(p)) {
            let got = request(port, probe, true);
            if (got != none) {
                if (got! == want && yt.alive(p)) {
                    why[0] = port as str;
                    return p;
                };
                why[0] = "port " + port as str + " answered with a different response; retrying";
                polls = 50;
            } else {
                yt.sleep_us(100000);
                polls += 1;
            };
        };
        stop(p);
    };
    if (why[0] == "") { why[0] = "no listener became ready after 20 port attempts"; };
    server(["true"], 0)
};

let HTTP_OK = "HTTP/1.1 200 OK\r\nContent-Length: 7\r\nConnection: close\r\n\r\nhttp-ok";

def http_listener(bin: str, label: str) {
    let why = [""];
    let p = listener(bin, 2, 0, "GET /x HTTP/1.0\r\n\r\n", HTTP_OK, why);
    let port = yt.num(why[0], 0);
    if (port == 0) {
        yt.fail(label + " http_server.serve", why[0]);
        return;
    };
    let reply = request(port, "GET /stop HTTP/1.0\r\n\r\n", true);
    if (reply == none || reply! != HTTP_OK) {
        yt.fail(label + " http_server.serve", "did not receive the handler's final response");
        stop(p);
        return;
    };
    let r = yt.wait(p);
    yt.check(label + " http_server.serve response and exit", r.code == 0, "server did not exit successfully");
};

def tcp_listener(bin: str, label: str) {
    let why = [""];
    let p = listener(bin, 2, 0, "ping", "tcp-ok", why);
    let port = yt.num(why[0], 0);
    if (port == 0) {
        yt.fail(label + " net.serve", why[0]);
        return;
    };
    if (request(port, "", false) == none) {
        yt.fail(label + " net.serve", "could not open the handler's final connection");
        stop(p);
        return;
    };
    yt.check(label + " net.serve response and exit", yt.wait(p).code == 0, "server did not exit successfully");
};

def tcp_leak(bin: str, label: str) {
    let why = [""];
    let p = listener(bin, 101, 32, "ping", "tcp-ok", why);
    let port = yt.num(why[0], 0);
    if (port == 0) {
        yt.fail(label + " accept-loop fd limit", why[0]);
        return;
    };
    let detail = "";
    let i = 2;
    while (i <= 100 && detail == "") {
        let got = request(port, "ping", true);
        if (got == none) { detail = "connection " + i as str + " did not receive a complete response"; }
        else if (got! != "tcp-ok") { detail = "connection " + i as str + " returned an unexpected response"; };
        i += 1;
    };
    if (detail == "" && request(port, "", false) != none) {
        yt.check(label + " net.serve serves 100 connections under ulimit -n 32", yt.wait(p).code == 0,
            "server did not exit successfully");
    } else {
        yt.fail(label + " accept-loop fd limit", if (detail == "") { "could not open final shutdown connection" } else { detail });
        stop(p);
    };
};

// A server that prints "ready" once it listens: it, with its port in `port[0]`.
def ready_server(bin: str, port: [long]) -> yt.Proc {
    for attempt in 0..20 {
        let pt = random_port();
        let p = server([bin, pt as str, "0"], 0);
        let polls = 0;
        while (polls < 50 && yt.alive(p) && !yt.read(p.outp).contains("ready")) {
            yt.sleep_us(100000);
            polls += 1;
        };
        if (yt.read(p.outp).contains("ready")) {
            port[0] = pt;
            return p;
        };
        stop(p);
    };
    port[0] = 0;
    server(["true"], 0)
};

def client(bin: str, args: [str]) -> str { yc.run_bin(bin, args, "", 30).out };

// The resolver (net.resolve_with) against the fake server, UDP and TCP on one
// port: a CNAME and two A records, a truncated answer retried over TCP,
// NXDOMAIN, a malformed answer, an unaskable name; then names that need none.
def dns() {
    let want = "[10.1.2.3, 10.4.5.6]\n[10.7.8.9]\nerror -2\nerror -74\nerror -22\n[10.0.0.1] [127.0.0.1]\n";
    if (!(pair("dns_srv") && pair("dns_cli"))) { return; };
    foreach (side in [["copy", "C copy"], ["ref", "reference"]]) {
        let port = [0];
        let p = ready_server(W + "/dns_srv." + side[0], port);
        if (port[0] == 0) {
            yt.fail(side[1] + " DNS server", "no DNS server became ready after 20 port attempts");
        } else {
            foreach (c in ["dns_cli.copy", "dns_cli.ref"]) {
                let got = client(W + "/" + c, [port[0] as str]);
                yt.check(side[1] + " DNS server: " + c + " resolves", got == want, "got: " + got);
            };
        };
        stop(p);
    };
};

// The http client (std/http.y) against http_srv.y: one-shot requests and a
// session (cookies, a default header, one kept connection, Connection: close).
def http_client() {
    let want = "https://example.com/c?y=2 https://example.com/a/b?new\ninvalid true true\n"
        + "200 OK 11 hello world\n200 chunked 0 b'ab' cdefgh 0\nadvance b'hell' b'o wo' rld 0\n"
        + "copy 98304 98304\n200 true hello world\n200 POST posted body\nsame-origin 200 true\ncross-origin 200 -1 true\n"
        + "custom value\n200 11 []\n404 no /nothing\nframing true true true true true\n"
        + "cookies: anon\ncookies: sid=abc123; theme=dark\nheader: from session\nsame connection: true\n"
        + "put: PUT put body\nbye then a new one: true\nabort true true true\nbounded true true\n"
        + "stale recovered\nno replay true true true 3\nclosed true true\nquit: quit\n";
    if (!(pair("http_srv") && pair("http_cli"))) { return; };
    foreach (c in ["http_cli.copy", "http_cli.ref"]) {
        let port = [0];
        let p = ready_server(W + "/http_srv.copy", port);
        if (port[0] == 0) {
            yt.fail("http client", "the test server did not start");
        } else {
            let got = client(W + "/" + c, [port[0] as str]);
            yt.check("http client: " + c, got == want, "got: " + got);
        };
        stop(p);
    };
};

def openssl_server(args: [str], cwd: str) -> yt.Proc {
    let c = yt.cmd(["openssl", "s_server"] + args);
    c.cwd = cwd;
    c.timeout = 20;
    yt.start(c)
};

// The TLS 1.3 client against `openssl s_server -www`: each suite, an RSA and
// an ECDSA P-384 certificate trusted as the anchor, ALPN, and a host the
// certificate does not name.
def tls_case(suite: str, cert: str, key: str, host: str, want: str, extra: [str]) {
    let port = 0;
    let p = server(["true"], 0);
    for attempt in 0..20 {
        if (port == 0) {
            let pt = random_port();
            p = openssl_server(["-accept", pt as str, "-cert", cert, "-key", key, "-tls1_3", "-ciphersuites", suite]
                + extra + ["-www", "-quiet"], "");
            // Ready means it ANSWERED: a server that is merely alive after the
            // polls (a loaded machine takes seconds to start openssl) is not
            // listening yet, and the client then gets "connection refused".
            let polls = 0;
            let up = false;
            while (polls < 100 && yt.alive(p) && !up) {
                if (request(pt, "", false) == none) {
                    yt.sleep_us(100000);
                    polls += 1;
                } else {
                    up = true;
                };
            };
            if (up && yt.alive(p)) { port = pt; } else { stop(p); };
        };
    };
    if (port == 0) {
        yt.fail("TLS " + suite, "openssl s_server did not start");
        return;
    };
    foreach (c in ["tls_cli.copy", "tls_cli.ref"]) {
        let got = client(W + "/" + c, [port as str, cert, host]);
        yt.check("TLS " + suite + " " + path.basename(cert) + " " + host + ": " + c, got == want + "\n", "got: " + got);
    };
    stop(p);
};

def req_cert(key: str, cert: str, newkey: [str], subj: str, san: str) {
    yt.exe2(["openssl", "req", "-x509"] + newkey + ["-keyout", key, "-out", cert, "-days", "2", "-nodes",
        "-subj", subj, "-addext", "subjectAltName=" + san]);
};

def tls() {
    if (!yt.have("openssl")) {
        yt.skip("TLS client", "openssl is not installed");
        return;
    };
    if (!pair("tls_cli")) { return; };
    req_cert(W + "/rsa_key.pem", W + "/rsa.pem", ["-newkey", "rsa:2048"], "/CN=localhost", "DNS:localhost");
    req_cert(W + "/ec_key.pem", W + "/ec.pem", ["-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-384"], "/CN=localhost",
        "DNS:localhost");
    let ok = " HTTP/1.0 200 ok true err []";
    tls_case("TLS_AES_128_GCM_SHA256", W + "/rsa.pem", W + "/rsa_key.pem", "localhost",
        "suite 4865 alpn [http/1.1] matched true" + ok, ["-alpn", "http/1.1"]);
    tls_case("TLS_AES_256_GCM_SHA384", W + "/rsa.pem", W + "/rsa_key.pem", "localhost", "suite 4866 alpn [] matched false" + ok, []);
    tls_case("TLS_CHACHA20_POLY1305_SHA256", W + "/ec.pem", W + "/ec_key.pem", "localhost",
        "suite 4867 alpn [] matched false" + ok, []);
    tls_case("TLS_AES_256_GCM_SHA384", W + "/ec.pem", W + "/ec_key.pem", "127.0.0.1",
        "ERROR certificate is not valid for 127.0.0.1", []);
    // a certificate naming the address in an iPAddress SAN: it was once refused
    // (names_host read only c.dns) while openssl s_client -CAfile verifies it
    req_cert(W + "/ip_key.pem", W + "/ip.pem", ["-newkey", "rsa:2048"], "/CN=127.0.0.1", "IP:127.0.0.1");
    tls_case("TLS_AES_128_GCM_SHA256", W + "/ip.pem", W + "/ip_key.pem", "127.0.0.1", "suite 4865 alpn [] matched false" + ok, []);
    // https: the http client against `openssl s_server -WWW` (built here
    // again, unreported: its parity is the http client case's)
    let src = yc.ROOT + "/test/y/net/http_cli.y";
    if (yc.compile(yc.CYCC, [], src, W + "/http_cli.copy", 60).code == 0
        && yc.compile(yc.YREF, [], src, W + "/http_cli.ref", 60).code == 0) {
        yt.write(W + "/hello.txt", "hello over tls\n");
        let pt = random_port();
        let p = openssl_server(["-accept", pt as str, "-cert", W + "/ec.pem", "-key", W + "/ec_key.pem", "-WWW", "-quiet"], W);
        let polls = 0;
        while (polls < 100 && yt.alive(p) && request(pt, "", false) == none) {
            yt.sleep_us(100000);
            polls += 1;
        };
        if (!yt.alive(p) || request(pt, "", false) == none) {
            yt.fail("https client", "openssl s_server did not start");
            stop(p);
            return;
        };
        foreach (c in ["http_cli.copy", "http_cli.ref"]) {
            let got = client(W + "/" + c, [pt as str, W + "/ec.pem"]);
            yt.check("https client: " + c, got == "200 hello over tls\n-71 certificate is not valid for 127.0.0.1\n", "got: " + got);
        };
        stop(p);
    };
};

def listeners() {
    if (pair("srv_http")) {
        http_listener(W + "/srv_http.copy", "C copy");
        http_listener(W + "/srv_http.ref", "reference");
    };
    if (pair("srv_tcp")) {
        tcp_listener(W + "/srv_tcp.copy", "C copy");
        tcp_listener(W + "/srv_tcp.ref", "reference");
        tcp_leak(W + "/srv_tcp.copy", "C copy");
        tcp_leak(W + "/srv_tcp.ref", "reference");
    };
};

def in_work(body: () -> void) -> () -> void {
    () => {
        W = yt.tmp_dir("net");
        SEED = yt.getpid() * 2654435761;
        body();
        fs.remove_all(W);
    }
};

def http_gc_never() {
    let srv = W + "/srv_http.ref";
    if (!fs.is_file(srv) && !pair("srv_http")) { return; };
    let cli_src = W + "/http_gcnever.y";
    let cli_bin = W + "/http_gcnever";
    yt.write(cli_src,
        "import http;\n" +
        "def run_one(port: str) -> long {\n" +
        "    let url = \"http://127.0.0.1:\" + port + \"/\";\n" +
        "    match http.get(url, { timeout: 5, redirects: 0 }) {\n" +
        "        { error: e } => { eprint(e.operation + \":\" + (e.code as str) + \"\\n\"); 1 },\n" +
        "        { value: r } => match r.text(4096) {\n" +
        "            { error: e } => { eprint(e.operation + \":\" + (e.code as str) + \"\\n\"); 1 },\n" +
        "            { value: t } => { println((r.status as str) + \" \" + t); 0 }\n" +
        "        }\n" +
        "    }\n" +
        "};\n" +
        "region { exit(run_one(argv()[1])); }\n");
    let comp = yc.compile(yc.YREF, ["--gc=never"], cli_src, cli_bin, 60);
    if (!yt.check("http client --gc=never compile", comp.code == 0, yt.clip(comp.out, 500))) { return; };
    let why = [""];
    let p = listener(srv, 2, 0, "GET / HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n", HTTP_OK, why);
    if (why[0] == "" || why[0].contains(" ")) {
        yt.fail("http gc=never server", why[0]);
        stop(p);
        return;
    };
    let got = client(cli_bin, [why[0]]);
    yt.check("http client --gc=never run", got == "200 http-ok\n", "got: " + got);
    stop(p);
};

def cases() -> [yt.Case] {
    [yt.case_of("net", "listeners", in_work(listeners)), yt.case_of("net", "dns", in_work(dns)),
     yt.case_of("net", "http client", in_work(http_client)),
     yt.case_of("net", "http gc=never", in_work(http_gc_never)), yt.case_of("net", "tls", in_work(tls))]
};

export { cases };
