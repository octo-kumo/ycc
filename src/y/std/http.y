// HTTP/1.1 over borrowed byte streams. A successful exchange owns its body
// until EOF or close; only a clean boundary returns a link to the session.
import io;
import net;
import tls;
import url;

export {
    Response, Opts, Session, SessionOpts, request, get, head, delete, post, put, patch, session, read, text, discard,
    RequestHead, response, read_head, handle, serve
};

type Response = {
    status: long, reason: str, headers: { str => str }, size: long?, url: str,
    body: io.Reader, close: () -> Result<void, io.Error>, state?: Body
};

type Opts = {
    headers?: { str => str }, body?: str, timeout?: long, redirects?: long,
    insecure?: bool, anchors?: str
};

type Session = {
    get: (str) -> Result<Response, io.Error>, head: (str) -> Result<Response, io.Error>,
    delete: (str) -> Result<Response, io.Error>,
    post: (str, str) -> Result<Response, io.Error>, put: (str, str) -> Result<Response, io.Error>,
    patch: (str, str) -> Result<Response, io.Error>,
    request: (str, str, Opts) -> Result<Response, io.Error>,
    header: (str, str) -> void, close: () -> Result<void, io.Error>
};

type SessionOpts = {
    base?: str, headers?: { str => str }, timeout?: long, redirects?: long,
    insecure?: bool, anchors?: str
};

/** Close the response body without reading it. */
def (res: Response) discard() -> Result<void, io.Error> {
    if (res.state != none) { return finish(res.state!, io.CLOSED); }
};

/** Consume the remaining body, closing it even on overflow or read failure. */
def (res: Response) read(max_bytes: long) -> Result<[byte], io.Error> {
    if (res.state == none) { return { error: io.error("http body", io.INVALID) }; };
    let b = res.state!;
    let result = body_read_all(b, max_bytes);
    finish(b, io.CLOSED);
    result
};

/** Consume and close the remaining body as text, with an explicit byte limit. */
def (res: Response) text(max_bytes: long) -> Result<str, io.Error> {
    let data = try res.read(max_bytes);
    { value: from_bytes(data) }
};

// ── transports and framing ─────────────────────────────────────────────

type Link = {
    origin: str, timeout: long, tls_conn: tls.Conn?, socket: net.Socket?,
    buf: [byte], start: long, end: long, line: [byte; 8192],
    closed: bool, busy: bool, started: bool
};

def link_read(l: Link, buf: [byte], offset: long, count: long) -> long {
    if (l.tls_conn != none) { l.tls_conn!.read(buf, offset, count) }
    else if (l.socket != none) { l.socket!.read(buf, offset, count) }
    else { io.CLOSED }
};

def link_write_all(l: Link, data: [byte]) -> Result<long, io.Error> {
    let total = len(data);
    let off = 0;
    while (off < total) {
        let n = if (l.tls_conn != none) { l.tls_conn!.write(data, off, total - off) }
            else if (l.socket != none) { l.socket!.write(data, off, total - off) }
            else { io.CLOSED };
        if (n == -4) { continue; };
        if (n <= 0) { return { error: io.error("write", if (n < 0) { n } else { io.NO_PROGRESS }) }; };
        off += n;
    };
    { value: off }
};

def link_close(l: Link) -> Result<void, io.Error> {
    if (l.tls_conn != none) { return l.tls_conn!.close(); }
    if (l.socket != none) { return l.socket!.close(); }
};

def opened(key: str, secs: long, tls_conn: tls.Conn?, socket: net.Socket?) -> Result<Link, io.Error> {
    let buf: [byte] = [0; 16384];
    let scratch: [byte; 8192] = [0; 8192];
    let l: Link = {
        origin: key, timeout: secs, tls_conn: tls_conn, socket: socket,
        buf: buf, start: 0, end: 0, line: scratch, closed: false, busy: false, started: false
    };
    { value: l }
};

def connect(u: url.Url, key: str, o: Opts, secs: long) -> Result<Link, io.Error> {
    if (u.secure) {
        let opts: tls.Opts = { anchors: o.anchors, insecure: o.insecure, alpn: "http/1.1", timeout: secs };
        let conn = try tls.connect(u.host, u.port, opts);
        return opened(key, secs, some(conn), none);
    };
    let socket = try net.connect(u.host, u.port, secs);
    opened(key, secs, none, some(socket))
};

def shutdown(l: Link) -> Result<void, io.Error> {
    if (l.closed) { return; };
    l.closed = true;
    link_close(l)
};

// Read framing into reusable storage, including across transport boundaries.
// A line without a complete CRLF is never mistaken for a clean EOF.
def line(l: Link) -> long {
    let n = 0;
    let cr = false;
    while (true) {
        if (l.start == l.end) {
            let got = link_read(l, l.buf, 0, len(l.buf));
            if (got == -4) { continue; };
            if (got < 0) { return got; };
            if (got == 0) { return io.TRUNCATED; };
            l.started = true;
            l.start = 0;
            l.end = got;
        };
        let c = l.buf[l.start];
        l.start++;
        if (cr) {
            if (c != 10) { return io.MALFORMED; };
            return n;
        };
        if (c == 13) { cr = true; }
        else {
            if ((c < 32 && c != 9) || c == 127) { return io.MALFORMED; };
            if (n == len(l.line)) { return io.LIMIT; };
            l.line[n] = c;
            n++;
        };
    };
    n
};

def token(s: str) -> bool {
    if (len(s) == 0) { return false; };
    for i in 0..len(s) {
        let c = s[i];
        if ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) { continue; };
        if (c != '!' && c != '#' && c != '$' && c != '%' && c != '&' && c != 39 && c != '*' &&
            c != '+' && c != '-' && c != '.' && c != '^' && c != '_' && c != '`' && c != '|' && c != '~') { return false; };
    };
    true
};

def decimal(s: str) -> long {
    if (len(s) == 0) { return -1; };
    let n = 0;
    for i in 0..len(s) {
        let d = s[i] - '0';
        if (d < 0 || d > 9 || n > (9223372036854775807 - d) / 10) { return -1; };
        n = 10 * n + d;
    };
    n
};

// Empty lines terminate both response headers and chunk trailers. Reject
// malformed fields and bound the complete block, not just individual lines.
def fields(l: Link, headers: { str => str }?) -> long {
    let left = 65536;
    let remaining = 256;
    while (true) {
        let n = line(l);
        if (n <= 0) { return n; };
        left -= n + 2;
        remaining--;
        if (left < 0 || remaining < 0) { return io.LIMIT; };
        let hl = from_bytes(l.line[0:n]);
        let colon = index_of(hl, ":");
        if (colon <= 0 || !token(hl[0:colon])) { return io.MALFORMED; };
        if (headers != none) {
            let h = headers!;
            let name = hl[0:colon].lower();
            let value = hl[colon + 1:len(hl)].trim();
            if (h[name] == none) { h[name] = value; }
            else if (name == "set-cookie") { h[name] = h[name]! +"\n" + value; }
            else { h[name] = h[name]! +", " + value; };
        };
    };
    0
};

// ── advancing body reader ──────────────────────────────────────────────

// A finished reader drops its link. In particular, reading or closing an
// old response cannot release a connection lent to a newer response.
type Body = { link: Link?, mode: str, keep: bool, left: long, after_chunk: bool, code: long };

def finish(b: Body, code: long) -> Result<void, io.Error> {
    if (b.link == none) { return; };
    let l = b.link!;
    b.link = none;
    b.code = code;
    l.busy = false;
    if (code != 0 || !b.keep || l.start != l.end) { return shutdown(l); };
};

// Count hex digits before a chunk extension. Overflow is not an end marker.
def chunk_size(l: Link, n: long) -> long {
    let v = 0;
    let i = 0;
    while (i < n) {
        let c = l.line[i];
        let d = -1;
        if (c >= '0' && c <= '9') { d = c - '0'; }
        else if (c >= 'a' && c <= 'f') { d = c - 'a' + 10; }
        else if (c >= 'A' && c <= 'F') { d = c - 'A' + 10; }
        else { break; };
        if (v > 0x7ffffffffffffff) { return io.MALFORMED; };
        v = v * 16 + d;
        i++;
    };
    if (i == 0) { return io.MALFORMED; };
    while (i < n && (l.line[i] == 32 || l.line[i] == 9)) { i++; };
    if (i < n && (l.line[i] != ';' || i + 1 == n)) { return io.MALFORMED; };
    v
};

def next_chunk(l: Link, after_chunk: bool) -> long {
    if (after_chunk) {
        let end = line(l);
        if (end < 0) { return end; };
        if (end != 0) { return io.MALFORMED; };
    };
    let n = line(l);
    if (n < 0) { return n; };
    let size = chunk_size(l, n);
    if (size == 0) { return fields(l, none); };
    size
};

def body_read(b: Body, buf: [byte], offset: long, count: long) -> long {
    if (!io.valid_range(buf, offset, count)) { return io.INVALID; };
    if (count == 0) { return 0; };
    if (b.link == none) { return b.code; };
    let l = b.link!;
    if (l.closed) { finish(b, io.CLOSED); return io.CLOSED; };
    if (b.mode == "chunked" && b.left == 0) {
        let size = next_chunk(l, b.after_chunk);
        if (size <= 0) { finish(b, size); return size; };
        b.left = size;
        b.after_chunk = true;
    };
    let n = count;
    if (b.mode != "close" && n > b.left) { n = b.left; };
    if (l.start < l.end) {
        if (n > l.end - l.start) { n = l.end - l.start; };
        for i in 0..n { buf[offset + i] = l.buf[l.start + i]; };
        l.start += n;
    } else {
        let got = link_read(l, buf, offset, n);
        while (got == -4) { got = link_read(l, buf, offset, n); };
        if (got == 0 && b.mode != "close") { got = io.TRUNCATED; };
        if (got <= 0) { finish(b, got); return got; };
        n = got;
    };
    if (b.mode != "close") {
        b.left -= n;
        if (b.mode == "length" && b.left == 0) { finish(b, 0); };
    };
    n
};

def body_read_all(b: Body, max_bytes: long) -> Result<[byte], io.Error> {
    if (max_bytes < 0) { return { error: io.error("limit", io.INVALID) }; };
    let buf = io.buffer(if (max_bytes < 65536) { max_bytes + 1 } else { 65536 });
    let out: [byte] = [];
    while (true) {
        let left = max_bytes - len(out);
        let count = if (left < len(buf)) { left + 1 } else { len(buf) };
        let n = body_read(b, buf, 0, count);
        if (n == -4) { continue; };
        if (n < 0) { return { error: io.error("read", n) }; };
        if (n == 0) { break; };
        if (n > count) { return { error: io.error("read", io.INVALID) }; };
        if (n > left) { return { error: io.error("read", io.LIMIT) }; };
        if (n == len(buf)) { out += buf; } else { out += buf[:n]; };
    };
    { value: out }
};

// ── exchanges ──────────────────────────────────────────────────────────

def make_response(l: Link, method: str, target: str, keep: bool) -> Result<Response, io.Error> {
    let status = 0;
    let reason = "";
    let headers: { str => str } = {};
    let reusable = keep;
    let interim = 0;
    while (status < 200) {
        let n = line(l);
        if (n < 0) { return { error: io.error("http status", n) }; };
        let sl = from_bytes(l.line[0:n]);
        if (n < 12 || (!sl.starts_with("HTTP/1.1 ") && !sl.starts_with("HTTP/1.0 ")) || (n > 12 && sl[12] != 32)) {
            return { error: io.error("http status", io.MALFORMED) };
        };
        status = decimal(sl[9:12]);
        if (status < 100 || status > 599 || status == 101) { return { error: io.error("http status", io.MALFORMED) }; };
        if (status < 200) {
            interim++;
            if (interim > 8) { return { error: io.error("http interim responses", io.LIMIT) }; };
            let code = fields(l, none);
            if (code < 0) { return { error: io.error("http headers", code) }; };
        } else {
            if (n > 12) { reason = sl[13:n]; };
            if (sl.starts_with("HTTP/1.0")) { reusable = false; };
            let code = fields(l, some(headers));
            if (code < 0) { return { error: io.error("http headers", code) }; };
        };
    };
    let size: long? = none;
    let left = 0;
    if (headers["content-length"] != none) {
        left = decimal(headers["content-length"] !);
        if (left < 0) { return { error: io.error("http content-length", io.MALFORMED) }; };
        size = some(left);
    };
    let mode = "close";
    if (headers["transfer-encoding"] != none) {
        if (size != none || headers["transfer-encoding"] !.lower() != "chunked") {
            return { error: io.error("http transfer-encoding", io.MALFORMED) };
        };
        mode = "chunked";
    } else if (size != none) { mode = "length"; };
    if (method == "HEAD" || status == 204 || status == 304) { mode = "length"; left = 0; };
    if (mode == "close" || (headers["connection"] != none && index_of(headers["connection"] !.lower(), "close") >= 0)) {
        reusable = false;
    };
    let b: Body = { link: some(l), mode: mode, left: left, keep: reusable, after_chunk: false, code: 0 };
    l.busy = true;
    if (mode == "length" && left == 0) { finish(b, 0); };
    let get_bytes = def (buf: [byte], offset: long, count: long) -> long { body_read(b, buf, offset, count) };
    let close = def () -> Result<void, io.Error> { finish(b, io.CLOSED) };
    let res: Response = {
        status: status, reason: reason, headers: headers, size: size, url: target,
        body: { read: get_bytes }, close: close, state: some(b)
    };
    { value: res }
};

def valid_header(name: str, value: str) -> bool {
    if (!token(name) || name == "host" || name == "connection" || name == "content-length" || name == "transfer-encoding") { return false; };
    for i in 0..len(value) {
        if ((value[i] < 32 && value[i] != 9) || value[i] == 127) { return false; };
    };
    true
};

def request_bytes(method: str, u: url.Url, headers: { str => str }, body: str, keep: bool) -> [byte] {
    let head = method + " " + u.path + " HTTP/1.1\r\nhost: " + u.authority() + "\r\n";
    if (headers["user-agent"] == none) { head += "user-agent: y-http/1\r\n"; };
    if (headers["accept"] == none) { head += "accept: */*\r\n"; };
    if (keep) { head += "connection: keep-alive\r\n"; } else { head += "connection: close\r\n"; };
    if (len(body) > 0 || method == "POST" || method == "PUT" || method == "PATCH") {
        head += "content-length: " + len(body) as str + "\r\n";
    };
    foreach (k in keys(headers)) { head += k + ": " + headers[k]! +"\r\n"; };
    head += "\r\n";
    let out = bytes(head);
    if (body != "") { out += bytes(body); };
    out
};

def exchange(l: Link, method: str, target: str, data: [byte], keep: bool) -> Result<Response, io.Error> {
    l.started = false;
    match link_write_all(l, data) {
        { error: err } => { shutdown(l); return { error: err }; },
        { value: _ } => {}
    };
    let result = make_response(l, method, target, keep);
    match result {
        { error: err } => { shutdown(l); return { error: err }; },
        { value: _ } => result
    }
};

// Only an already-used connection can be stale. Retry at most once, on a
// fresh link, for safe methods and only before the first response octet.
def send(pool: [Link], u: url.Url, key: str, o: Opts, method: str, data: [byte], keep: bool) -> Result<Response, io.Error> {
    let target = key + u.path;
    let secs = 30;
    if (o.timeout != none) { secs = o.timeout!; };
    let i = 0;
    while (i < len(pool)) {
        let l = pool[i];
        if (l.closed) {
            pool[i] = pool[len(pool) - 1];
            pool.pop();
            continue;
        };
        if (keep && !l.busy && l.origin == key && l.timeout == secs) {
            let result = exchange(l, method, target, data, keep);
            match result {
                { error: err } => {
                    let code = err.code;
                    if (!l.started && (method == "GET" || method == "HEAD") &&
                        (code == io.TRUNCATED || code == -32 || code == -104 || code == -107)) { break; };
                },
                { value: _ } => {}
            };
            return result;
        };
        i++;
    };
    let link = try connect(u, key, o, secs);
    pool += link;
    exchange(link, method, target, data, keep && len(pool) <= 16)
};

// ── redirects and cookies ──────────────────────────────────────────────

// Scope the small session jar to the issuing origin, never a sibling port,
// a parent domain or a downgrade from HTTPS to HTTP.
def cookie_header(jar: { str => str }, key: str) -> str {
    let parts: [str] = [];
    let pre = key + " ";
    foreach (k in keys(jar)) {
        if (k.starts_with(pre) && jar[k] ! != "") { parts += k[len(pre):len(k)] + "=" + jar[k]!; };
    };
    join(parts, "; ")
};

def take_cookies(jar: { str => str }, u: url.Url, lines: str) -> void {
    let key = u.origin();
    foreach (entry in lines.split("\n")) {
        let attrs = entry.split(";");
        let nv = attrs[0];
        let eq = index_of(nv, "=");
        if (eq > 0) {
            let name = nv[0:eq].trim();
            let value = nv[eq + 1:len(nv)].trim();
            let accept = token(name);
            foreach (a in attrs) {
                let al = a.trim().lower();
                if (al == "max-age=0" || al.starts_with("max-age=-")) { value = ""; };
                if (al == "secure" && !u.secure) { accept = false; };
            };
            if (accept) { jar[key + " " + name] = value; };
        };
    };
};

def credential(name: str) -> bool {
    name == "authorization" || name == "cookie" || name == "proxy-authorization"
};

def fetch(method: str, path: str, base: str, o: Opts, defaults: { str => str }, pool: [Link], keep: bool, jar: { str => str }) -> Result<Response, io.Error> {
    let m = method.upper();
    if (!token(m) || m == "CONNECT") { return { error: io.error("http method", io.INVALID) }; };
    let headers: { str => str } = {};
    let base_key = "";
    let current = url.parse(if (base == "") { path } else { base });
    if (base != "") {
        match current {
            { error: err } => { return { error: io.error(err.message, io.INVALID) }; },
            { value: parsed } => {
                base_key = parsed.origin();
                current = parsed.resolve(path);
            }
        };
    };
    foreach (k in keys(defaults)) { headers[k.lower()] = defaults[k]!; };
    if (o.headers != none) {
        let more = o.headers!;
        foreach (k in keys(more)) { headers[k.lower()] = more[k]!; };
    };
    foreach (k in keys(headers)) {
        if (!valid_header(k, headers[k] !)) { return { error: io.error("http request header", io.INVALID) }; };
    };
    let body = "";
    if (o.body != none) { body = o.body!; };
    let hops = 5;
    if (o.redirects != none) { hops = o.redirects!; };
    let forward = true;
    while (true) {
        let u_opt: url.Url? = match current { { value: v } => some(v), { error: _ } => none };
        if (u_opt == none) {
            match current {
                { error: err } => { return { error: io.error(err.message, io.INVALID) }; },
                { value: _ } => {}
            };
        };
        let u = u_opt!;
        let key = u.origin();
        if (base_key != "" && key != base_key) { forward = false; };
        base_key = key;
        let hdrs: { str => str } = {};
        foreach (k in keys(headers)) {
            if (forward || !credential(k)) { hdrs[k] = headers[k]!; };
        };
        let ck = cookie_header(jar, key);
        if (ck != "" && hdrs["cookie"] == none) { hdrs["cookie"] = ck; };
        let result = send(pool, u, key, o, m, request_bytes(m, u, hdrs, body, keep), keep);
        let r = try result;
        if (r.headers["set-cookie"] != none) { take_cookies(jar, u, r.headers["set-cookie"] !); };
        let loc = r.headers["location"];
        let redirect = r.status == 301 || r.status == 302 || r.status == 303 || r.status == 307 || r.status == 308;
        if (!redirect || hops <= 0 || loc == none) { return result; };
        r.discard();
        hops--;
        current = u.resolve(loc !);
        if ((r.status == 303 && m != "HEAD") || ((r.status == 301 || r.status == 302) && m == "POST")) {
            m = "GET";
            body = "";
        };
    };
    { error: io.error("http redirect", io.LIMIT) }
};

// ── sessions and one-shot requests ─────────────────────────────────────

/** Create a session. Close it after use, including on early return. */
def session(o?: SessionOpts) -> Session {
    let so: SessionOpts = {};
    if (o != none) { so = o!; };
    let base = "";
    if (so.base != none) { base = so.base!; };
    let defaults: { str => str } = {};
    if (so.headers != none) {
        let sh = so.headers!;
        foreach (k in keys(sh)) { defaults[k.lower()] = sh[k]!; };
    };
    let pool: [Link] = [];
    let jar: { str => str } = {};
    let closed = false;
    let run = def (method: str, path: str, more: Opts) -> Result<Response, io.Error> {
        if (closed) { return { error: io.error("http session", io.CLOSED) }; };
        let opts: Opts = {
            headers: more.headers, body: more.body, timeout: so.timeout, redirects: so.redirects,
            insecure: so.insecure, anchors: so.anchors
        };
        if (more.timeout != none) { opts.timeout = more.timeout; };
        if (more.redirects != none) { opts.redirects = more.redirects; };
        if (more.insecure != none || more.anchors != none) {
            if (more.insecure != none) { opts.insecure = more.insecure; };
            if (more.anchors != none) { opts.anchors = more.anchors; };
            return fetch(method, path, base, opts, defaults, pool, false, jar);
        };
        fetch(method, path, base, opts, defaults, pool, true, jar)
    };
    let plain: Opts = {};
    let get = def (path: str) -> Result<Response, io.Error> { run("GET", path, plain) };
    let head = def (path: str) -> Result<Response, io.Error> { run("HEAD", path, plain) };
    let delete = def (path: str) -> Result<Response, io.Error> { run("DELETE", path, plain) };
    let post = def (path: str, body: str) -> Result<Response, io.Error> { run("POST", path, { body: body }) };
    let put = def (path: str, body: str) -> Result<Response, io.Error> { run("PUT", path, { body: body }) };
    let patch = def (path: str, body: str) -> Result<Response, io.Error> { run("PATCH", path, { body: body }) };
    let header = def (name: str, value: str) -> void { defaults[name.lower()] = value; };
    let close = def () -> Result<void, io.Error> {
        closed = true;
        let failure: io.Error? = none;
        while (len(pool) > 0) {
            let err = shutdown(pool.pop()!);
            if failure == none { try err catch e => { failure = some(e); }; }
        };
        if let some(e) = failure { fail e; }
    };
    { get: get, head: head, delete: delete, post: post, put: put, patch: patch, request: run, header: header, close: close }
};

def once(method: str, target: str, o: Opts?, body: str?) -> Result<Response, io.Error> {
    let opts: Opts = {};
    if (o != none) { opts = o!; };
    if (body != none) {
        opts = {
            headers: opts.headers, body: body, timeout: opts.timeout, redirects: opts.redirects,
            insecure: opts.insecure, anchors: opts.anchors
        };
    };
    let empty: { str => str } = {};
    let pool: [Link] = [];
    let jar: { str => str } = {};
    fetch(method, target, "", opts, empty, pool, false, jar)
};

def request(method: str, target: str, o?: Opts) -> Result<Response, io.Error> { once(method, target, o, none) };
def get(target: str, o?: Opts) -> Result<Response, io.Error> { once("GET", target, o, none) };
def head(target: str, o?: Opts) -> Result<Response, io.Error> { once("HEAD", target, o, none) };
def delete(target: str, o?: Opts) -> Result<Response, io.Error> { once("DELETE", target, o, none) };
def post(target: str, body: str, o?: Opts) -> Result<Response, io.Error> { once("POST", target, o, some(body)) };
def put(target: str, body: str, o?: Opts) -> Result<Response, io.Error> { once("PUT", target, o, some(body)) };
def patch(target: str, body: str, o?: Opts) -> Result<Response, io.Error> { once("PATCH", target, o, some(body)) };

// ── HTTP/1.1 serving (merged from http_server.y) ──────────────────────────

type RequestHead = { head: str, remainder: [byte] };

/** Build a complete response with Content-Length and Connection: close. */
def response(status: long, body: str) -> str {
    let text = if (status == 200) { "OK" } else if (status == 404) { "Not Found" }
    else if (status == 500) { "Internal Server Error" } else { "Status" };
    "HTTP/1.1 " + status as str + " " + text + "\r\nContent-Length: " + len(body) as str
    + "\r\nConnection: close\r\n\r\n" + body
};

/** Read through CRLF CRLF, preserving any body bytes received with the head.
 An incomplete or oversized head is an error, never a request. */
def read_head(src: io.Reader, max_bytes: long = 65536) -> Result<RequestHead, io.Error> {
    if (max_bytes < 0) { return { error: io.error("request head", io.INVALID) }; };
    let chunk: [byte] = [0; 4096];
    let data: [byte] = [];
    let at = 0;
    while (len(data) < max_bytes) {
        let want = max_bytes - len(data);
        if (want > len(chunk)) { want = len(chunk); };
        let n = src.read(chunk, 0, want);
        if (n == -4) { continue; };
        if (n < 0) { return { error: io.error("request head", n) }; };
        if (n == 0) { return { error: io.error("request head", io.TRUNCATED) }; };
        if (n > want) { return { error: io.error("request head", io.INVALID) }; };
        if (n == len(chunk)) { data += chunk; } else { data += chunk[0:n]; };
        while (at + 4 <= len(data)) {
            if (data[at] == 13 && data[at + 1] == 10 && data[at + 2] == 13 && data[at + 3] == 10) {
                at += 4;
                return { value: { head: from_bytes(data[0:at]), remainder: data[at:] } };
            };
            at += 1;
        };
    };
    { error: io.error("request head", io.LIMIT) }
};

/** Borrow one socket. Pass the complete head to handler and send its full
 response. This head-only handler does not process a request body. */
def handle(peer: net.Socket, handler: (str) -> str) -> Result<void, io.Error> {
    let req = try read_head(peer.reader());
    let reply = bytes(handler(req.head));
    try peer.writer().write_all(reply);
};

/** Serve until max_requests (zero for unlimited) or an error. For custom
 per-peer error handling, call handle inside a net.serve callback instead. */
def serve(port: long, handler: (str) -> str, max_requests: long = 0) -> Result<void, io.Error> {
    if (max_requests < 0) { fail io.error("HTTP request limit", io.INVALID); };
    let count = 0;
    let failed: io.Error? = none;
    let listen_error = net.serve(port, def (peer: net.Socket) -> bool {
        try handle(peer, handler) catch e => { failed = some(e); };
        count += 1;
        failed == none && (max_requests == 0 || count < max_requests)
    });
    if let some(e) = failed { fail e; }
    listen_error
};
