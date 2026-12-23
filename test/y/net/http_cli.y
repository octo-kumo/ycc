// Run against http_srv.y on argv[1], or openssl s_server with argv[2] as CA.
import fs;
import http;
import io;
import url;

def expect(result: Result<http.Response, io.Error>) -> http.Response {
    if let { error: err } = result { println(err); exit(1); };
    (result as { value: http.Response }).value
};

def body(r: http.Response) -> str {
    (if let { value: _v } = r.text(65536) { some(_v) } else { none }) !
};

def body_error(result: Result<http.Response, io.Error>, limit: long) -> long {
    let err = (expect(result).read(limit) as { error: io.Error }).error;
    err.code
};

def request_error(result: Result<http.Response, io.Error>) -> io.Error {
    (result as { error: io.Error }).error
};

if (len(argv()) > 2) {
    let pem = (if let { value: _v } = fs.read_text(argv()[2], 1048576) { some(_v) } else { none }) !;
    let t = expect(http.get("https://localhost:" + argv()[1] + "/hello.txt", { anchors: pem, timeout: 10 }));
    println(t.status, " ", body(t).trim());
    let e = request_error(http.get("https://127.0.0.1:" + argv()[1] + "/hello.txt", { anchors: pem, timeout: 10 }));
    println(e.code, " ", e.operation);
    exit(0);
};
let base = "http://127.0.0.1:" + argv()[1];
let parsed = (url.parse("HTTPS://Example.com:443/a/b?x=1#top") as { value: url.Url }).value;
let sibling = (url.resolve(parsed, "../c?y=2#ignored") as { value: url.Url }).value;
let query = (url.resolve(parsed, "?new") as { value: url.Url }).value;
println(sibling.format(), " ", query.format());
println("invalid ", request_error(http.get(base + "/bad\r\npath")).code == io.INVALID,
      " ", request_error(http.get(base, { headers: {"Host": "other"} })).code == io.INVALID);
let r = expect(http.get(base + "/hello"));
println(r.status, " ", r.reason, " ", r.size !, " ", body(r));
let c = expect(http.get(base + "/chunked"));
let buf: [byte] = [0; 4];
let zero = c.body.read(buf, 0, 0);
let prefix = (if let { value: _v } = c.body.read_exact(2) { some(_v) } else { none }) !;
let rest = body(c);
println(c.status, " ", c.headers["transfer-encoding"], " ", zero, " ", prefix, " ", rest, " ", c.body.read(buf, 0, 1));
let rr = expect(http.get(base + "/hello"));
let first4 = (if let { value: _v } = rr.body.read_exact(4) { some(_v) } else { none }) !;
let next4 = (if let { value: _v } = rr.body.read_exact(4) { some(_v) } else { none }) !;
println("advance ", first4, " ", next4, " ", (if let { value: _v } = rr.text(3) { some(_v) } else { none }) !, " ", rr.body.read(buf, 0, 1));
// Larger than both the transport buffer and io.copy's scratch buffer.
let large = expect(http.get(base + "/large"));
let seen = 0;
let check = def (data: [byte], offset: long, count: long) -> long {
    for i in 0..count {
        if (data[offset + i] != 'a' + seen % 3) { return io.MALFORMED; };
        seen++;
    };
    count
};
let sink: io.Writer = { write: check };
let copied = (io.copy(sink, large.body) as { value: long }).value;
println("copy ", copied, " ", seen);
let d = expect(http.get(base + "/redirect"));
println(d.status, " ", d.url == base + "/hello", " ", body(d));
let e = expect(http.post(base + "/echo", "posted body"));
println(e.status, " ", body(e));
let same = expect(http.get(base + "/sredirect", { headers: { "Authorization": "Bearer secret", "X-Probe": "p" } }));
println("same-origin ", same.status, " ", body(same).index_of("authorization") >= 0);
let cross = expect(http.get(base + "/xredirect", { headers: { "Authorization": "Bearer secret", "X-Probe": "p" } }));
let names = body(cross);
println("cross-origin ", cross.status, " ", names.index_of("authorization"), " ", names.index_of("x-probe") >= 0);
println(body(expect(http.get(base + "/header", { headers: {"X-Custom": "custom value"} }))));
let hd = expect(http.head(base + "/hello"));
println(hd.status, " ", hd.size !, " [", body(hd), "]");
let nf = expect(http.get(base + "/nothing"));
println(nf.status, " ", body(nf));
println("framing ", body_error(http.get(base + "/short"), 64) == io.TRUNCATED,
      " ", body_error(http.get(base + "/bad-size"), 64) == io.MALFORMED,
      " ", body_error(http.get(base + "/bad-end"), 64) == io.MALFORMED,
      " ", body_error(http.get(base + "/short-trailer"), 64) == io.TRUNCATED,
      " ", request_error(http.get(base + "/bad-length")).code == io.MALFORMED);
let s = http.session({ base: base, headers: {"X-Custom": "from session"} });
let a = expect(s.get("/conn"));
let first = body(a);
println("cookies: ", body(expect(s.get("/whoami"))));
body(expect(s.get("/setcookie")));
println("cookies: ", body(expect(s.get("/whoami"))));
println("header: ", body(expect(s.get("/header"))));
println("same connection: ", body(expect(s.get("/conn"))) == first);
println("put: ", body(expect(s.put("/echo", "put body"))));
let bye = body(expect(s.get("/close")));
let second = body(expect(s.get("/conn")));
println(bye, " then a new one: ", second != first);
let partial = expect(s.get("/hello"));
a.close();
let n = partial.body.read(buf, 1, 1);
partial.close();
partial.close();
let third = body(expect(s.get("/conn")));
println("abort ", n == 1 && buf[1] == 'h', " ", partial.body.read(buf, 0, 1) == io.CLOSED, " ", third != second);
println("bounded ", body_error(s.get("/chunked"), 3) == io.LIMIT, " ", body(expect(s.get("/conn"))) != third);
println("stale ", body(expect(s.get("/retry"))));
let dropped = request_error(s.post("/drop", "do not replay"));
let fresh = request_error(s.get("/drop"));
body(expect(s.get("/conn")));
let started = request_error(s.get("/partial-head"));
println("no replay ", dropped.code == io.TRUNCATED, " ", fresh.code == io.TRUNCATED, " ", started.code == io.TRUNCATED,
      " ", body(expect(s.get("/drops"))));
let pending = expect(s.get("/hello"));
s.close();
s.close();
println("closed ", pending.body.read(buf, 0, 1) == io.CLOSED, " ", request_error(s.get("/conn")).code == io.CLOSED);
println("quit: ", body(expect(http.get(base + "/quit"))));
