// HTTP(S) URLs. The path includes the query and excludes the fragment.
type Url = { secure: bool, host: str, port: long, path: str };
type Parsed = { value: Url };
type Err = { error: str };
type Result = Parsed | Err;

def invalid(message: str) -> Result {
    let err: Err = { error: message };
    err
};

def authority(u: Url) -> str {
    if ((u.secure && u.port == 443) || (!u.secure && u.port == 80)) { return u.host; };
    u.host + ":" + tostring(u.port)
};

def origin(u: Url) -> str {
    if (u.secure) { "https://" + authority(u) } else { "http://" + authority(u) }
};

def format(u: Url) -> str { origin(u) + u.path };

// Remove literal dot segments, without decoding escaped separators, changing
// repeated slashes or applying path rules to the query.
def normalize(path: str) -> str {
    if (index_of(path, "/.") < 0) { return path; };
    let q = index_of(path, "?");
    if (q < 0) { q = len(path); };
    let parts: [str] = [];
    foreach (p in path[1:q].split("/")) {
        if (p == "..") {
            if (len(parts) > 0) { parts.pop(); };
        } else if (p != ".") { parts += p; };
    };
    if (path[0:q].ends_with("/.") || path[0:q].ends_with("/..")) { parts += ""; };
    "/" + join(parts, "/") + path[q:len(path)]
};

/** Parse an HTTP(S) URL with a DNS name or IPv4 host, without userinfo. */
def parse(text: str) -> Result {
    let colon = index_of(text, ":");
    if (colon < 0 || colon + 3 > len(text) || text[colon + 1:colon + 3] != "//") {
        return invalid("expected an absolute HTTP(S) URL");
    };
    let scheme = text[0:colon].lower();
    let secure = scheme == "https";
    if (!secure && scheme != "http") { return invalid("unsupported URL scheme"); };
    let start = colon + 3;
    let i = start;
    while (i < len(text) && text[i] != ':' && text[i] != '/' && text[i] != '?' && text[i] != '#') {
        let c = text[i];
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '-' || c == '.' || c == '_')) {
            return invalid("invalid HTTP host");
        };
        i++;
    };
    if (i == start) { return invalid("missing HTTP host"); };
    let host = text[start:i].lower();
    let port = 80;
    if (secure) { port = 443; };
    if (i < len(text) && text[i] == ':') {
        i++;
        port = 0;
        while (i < len(text) && text[i] >= '0' && text[i] <= '9') {
            port = port * 10 + (text[i] - '0');
            if (port > 65535) { return invalid("invalid HTTP port"); };
            i++;
        };
        if (port == 0) { return invalid("invalid HTTP port"); };
    };
    if (i < len(text) && text[i] != '/' && text[i] != '?' && text[i] != '#') { return invalid("invalid HTTP authority"); };
    start = i;
    while (i < len(text) && text[i] != '#') {
        if (text[i] <= 32 || text[i] == 127 || text[i] == '\\') { return invalid("invalid request target"); };
        i++;
    };
    let path = text[start:i];
    if (path == "" || path.starts_with("?")) { path = "/" + path; };
    let u: Url = { secure: secure, host: host, port: port, path: normalize(path) };
    let ok: Parsed = { value: u };
    ok
};

/** Resolve a redirect or session reference against a parsed base. */
def resolve(base: Url, ref: str) -> Result {
    let i = 0;
    while (i < len(ref) && ref[i] != '/' && ref[i] != '?' && ref[i] != '#') {
        if (ref[i] == ':') { return parse(ref); };
        i++;
    };
    if (ref.starts_with("//")) {
        if (base.secure) { return parse("https:" + ref); };
        return parse("http:" + ref);
    };
    let root = origin(base);
    if (ref.starts_with("/")) { return parse(root + ref); };
    if (ref == "" || ref.starts_with("#")) {
        let ok: Parsed = { value: base };
        return ok;
    };
    let path = base.path;
    let q = index_of(path, "?");
    if (q >= 0) { path = path[0:q]; };
    if (!ref.starts_with("?")) { path = path[0:last_index_of(path, "/") + 1]; };
    parse(root + path + ref)
};

export { Url, Parsed, Err, Result, parse, resolve, authority, origin, format };
