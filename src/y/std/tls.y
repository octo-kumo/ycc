// std/tls.y — a TLS 1.3 client (RFC 8446) over std/net, in plain Y.
//
// A successful connect owns the socket. Read and write through borrowed
// io.Reader and io.Writer adapters, then release it with tls.close.
//
// The handshake offers X25519 and the suites TLS_CHACHA20_POLY1305_SHA256,
// TLS_AES_128_GCM_SHA256 and TLS_AES_256_GCM_SHA384 (std/crypto). The
// server's chain must lead to a trust anchor and name the host
// (std/x509), its CertificateVerify and Finished must hold. Not done: a
// HelloRetryRequest (a server that will not take X25519), resumption,
// 0-RTT, client certificates (a request for one is answered with none).
import io;
import struct;
import crypto;
import x509;
import net;

export { Conn, Opts, connect, read, write, reader, writer, failure, close };

// A connection. Records are references, so the functions below update
// one in place: its keys, sequence numbers and buffers. `alpn` is the
// protocol the server chose by ALPN (RFC 7301) and `alpn_matched` whether
// that is the one `Opts.alpn` asked for -- RFC 7301 3.2 has the client
// check it, so a caller that offered one and needs it tests that flag
// rather than reading `alpn` itself.
type Conn = {
    socket: net.Socket, src: io.Reader, dst: io.Writer, problem: io.Error?,
    host: str, suite: long, alpn: str,
    alpn_matched: bool, eof: bool,
    wkey: [byte], wiv: [byte], wseq: long, wsecret: [byte],
    rkey: [byte], riv: [byte], rseq: long, rsecret: [byte],
    pending: [byte], at: long, hs: [byte]
};

// Connection options: trust anchors as PEM text instead of the
// system's, an ALPN protocol to ask for ("http/1.1"), no verification
// of the server's chain (insecure: its signatures still hold), and the
// seconds a read or a connect may wait (30).
type Opts = { anchors?: str, alpn?: str, insecure?: bool, timeout?: long };

// A record: its type and (decrypted) contents; typ -1 at the end or on an
// error (see failure).
type Rec = { typ: long, body: [byte] };

// A handshake message: its type, contents and its bytes for the
// transcript; typ -1 on an error.
type Msg = { typ: long, body: [byte], raw: [byte] };

// ── suites ───────────────────────────────────────────────────────────────

def suite_hash(s: long) -> crypto.Hash {
    if (s == 0x1302) { crypto.hash_sha384() } else { crypto.hash_sha256() }
};

def suite_keylen(s: long) -> long { if (s == 0x1301) { 16 } else { 32 } };

def seal(s: long, key: [byte], nonce: [byte], aad: [byte], plain: [byte]) -> Result<[byte], crypto.Error> {
    if (s == 0x1303) { crypto.chacha_seal(key, nonce, aad, plain) } else { crypto.gcm_seal(key, nonce, aad, plain) }
};

def open_sealed(s: long, key: [byte], nonce: [byte], aad: [byte], sealed: [byte]) -> Result<[byte], crypto.Error> {
    if (s == 0x1303) { crypto.chacha_open(key, nonce, aad, sealed) } else { crypto.gcm_open(key, nonce, aad, sealed) }
};

// ── the key schedule (RFC 8446 7.1) ──────────────────────────────────────

def hkdf_label(h: crypto.Hash, secret: [byte], label: str, ctx: [byte], n: long) -> [byte] {
    let info: [byte] = [];
    info += crypto.be_bytes(n, 2);
    let l = bytes("tls13 " + label);
    info += len(l) as byte;
    info += l;
    info += len(ctx) as byte;
    info += ctx;
    crypto.hkdf_expand(h, secret, info, n)
};

// Derive-Secret: the label over the hash of the transcript so far.
def derive(h: crypto.Hash, secret: [byte], label: str, transcript: [byte]) -> [byte] {
    hkdf_label(h, secret, label, crypto.hash_digest(h, transcript), h.size)
};

def set_write(c: Conn, secret: [byte]) -> void {
    let h = suite_hash(c.suite);
    c.wkey = hkdf_label(h, secret, "key", [], suite_keylen(c.suite));
    c.wiv = hkdf_label(h, secret, "iv", [], 12);
    c.wseq = 0;
    c.wsecret = secret;
};

def set_read(c: Conn, secret: [byte]) -> void {
    let h = suite_hash(c.suite);
    c.rkey = hkdf_label(h, secret, "key", [], suite_keylen(c.suite));
    c.riv = hkdf_label(h, secret, "iv", [], 12);
    c.rseq = 0;
    c.rsecret = secret;
};

// The per-record nonce: the IV XOR the sequence number (RFC 8446 5.3).
def nonce(iv: [byte], seq: long) -> [byte] {
    let n: [byte] = [];
    n += iv;
    let i = 0;
    while (i < 8) {
        n[11 - i] = (n[11 - i] ^ ((seq >>> (8 * i)) & 255)) as byte;
        i = i + 1;
    };
    n
};

// ── records ──────────────────────────────────────────────────────────────

/** First fatal transport or protocol error, retained after the socket closes. */
def failure(c: Conn) -> io.Error? { c.problem };

def fail(c: Conn, why: str, code: long = -71) -> bool {
    if (c.problem == none) { c.problem = some({ operation: why, code: code }); };
    c.socket.close();
    false
};

def write_all(c: Conn, data: [byte]) -> bool {
    let off = 0;
    while (off < len(data)) {
        let n = c.socket.write(data, off, len(data) - off);
        if (n == -4) { continue; };
        if (n <= 0) { return fail(c, "TLS send", if (n < 0) { n } else { io.NO_PROGRESS }); };
        off += n;
    };
    true
};

def read_exact(c: Conn, n: long) -> Result<[byte], io.Error> {
    if (n < 0) { return { error: io.error("read", io.INVALID) }; };
    let out = io.buffer(n);
    let off = 0;
    while (off < n) {
        let got = c.socket.read(out, off, n - off);
        if (got == -4) { continue; };
        if (got < 0) { return { error: io.error("read", got) }; };
        if (got == 0) { return { error: io.error("read", io.TRUNCATED) }; };
        if (got > n - off) { return { error: io.error("read", io.INVALID) }; };
        off += got;
    };
    { value: out }
};

// A plaintext record (the ClientHello, a ChangeCipherSpec).
def write_plain(c: Conn, typ: long, payload: [byte], legacy: long) -> bool {
    let r: [byte] = [];
    r += typ as byte;
    r += crypto.be_bytes(legacy, 2);
    r += crypto.be_bytes(len(payload), 2);
    r += payload;
    write_all(c, r)
};

// Seal one record, never retaining the sender's buffer.
def write_record(c: Conn, typ: long, data: [byte], offset: long, n: long) -> bool {
    let inner = data[offset:offset + n];
    inner += typ as byte;
    let aad: [byte] = [23, 3, 3];
    aad += crypto.be_bytes(len(inner) + 16, 2);
    let sealed = seal(c.suite, c.wkey, nonce(c.wiv, c.wseq), aad, inner);
    let ct_opt: [byte]? = match sealed {
        { value: v } => some(v),
        { error: err } => { fail(c, err.message, err.code); none },
    };
    if (ct_opt == none) { return false; };
    aad += ct_opt!;
    c.wseq += 1;
    write_all(c, aad)
};

// KeyUpdate, Finished, empty Certificate and close_notify each fit one record.
def write_sealed(c: Conn, typ: long, data: [byte]) -> bool {
    write_record(c, typ, data, 0, len(data))
};

// Read exactly the header, validate the length, then read the body. TCP
// EOF without an authenticated close_notify is truncation, not TLS EOF.
def read_record(c: Conn) -> Rec {
    let none_r: Rec = { typ: -1, body: [] };
    if (c.problem != none || c.eof) { return none_r; };
    let h = read_exact(c, 5);
    let header: [byte] = [];
    match h {
        { error: err } => {
            fail(c, "TLS record header", err.code);
            return none_r;
        },
        { value: v } => { header = v; }
    };
    let typ: long = header[0];
    let size = header[3] * 256 + header[4];
    if (size > 16384 + 256) {
        fail(c, "record overflow");
        return none_r;
    };
    let payload = read_exact(c, size);
    let body: [byte] = [];
    match payload {
        { error: err } => {
            fail(c, "TLS record body", err.code);
            return none_r;
        },
        { value: v } => { body = v; }
    };
    if (len(c.rkey) > 0 && typ != 23 && typ != 20) {
        fail(c, "unexpected plaintext TLS record");
        return none_r;
    };
    if (typ == 23 && len(c.rkey) > 0) {
        let plain = open_sealed(c.suite, c.rkey, nonce(c.riv, c.rseq), header, body);
        let p_opt: [byte]? = match plain {
            { value: v } => some(v),
            { error: err } => { fail(c, err.message, err.code); none },
        };
        if (p_opt == none) { return none_r; };
        c.rseq += 1;
        let p = p_opt!;
        let i = len(p) - 1;
        while (i >= 0 && p[i] == 0) { i = i - 1; };
        if (i < 0) {
            fail(c, "an empty record");
            return none_r;
        };
        return { typ: p[i], body: p[0:i] };
    };
    { typ: typ, body: body }
};

// The text of an alert record's description.
def alert_text(body: [byte]) -> str {
    if (len(body) < 2) { "a malformed alert" }
    else if (body[1] == 0) { "the server closed the connection during the handshake (does it speak TLS 1.3?)" }
    else if (body[1] == 40) { "the server ended the handshake (handshake_failure)" }
    else if (body[1] == 42 || body[1] == 43 || body[1] == 44 || body[1] == 45 || body[1] == 46) { "the server rejected a certificate" }
    else if (body[1] == 70) { "the server does not speak TLS 1.3 (protocol_version)" }
    else if (body[1] == 112) { "the server knows no such name (unrecognized_name)" }
    else { "the server sent alert " + body[1] as str }
};

// The next handshake message (one may span records, a record hold
// several); ChangeCipherSpec records pass unseen.
def next_msg(c: Conn) -> Msg {
    let bad: Msg = { typ: -1, body: [], raw: [] };
    while (len(c.hs) < 4 || len(c.hs) < 4 + ((c.hs[1] << 16) | (c.hs[2] << 8) | c.hs[3])) {
        let r = read_record(c);
        if (r.typ == 22) { c.hs += r.body; }
        else if (r.typ == 20) { }
        else if (r.typ == 21) {
            fail(c, alert_text(r.body));
            return bad;
        } else {
            fail(c, "unexpected record during the handshake");
            return bad;
        };
    };
    let n = (c.hs[1] << 16) | (c.hs[2] << 8) | c.hs[3];
    let raw = c.hs[0:4 + n];
    c.hs = c.hs[4 + n:len(c.hs)];
    { typ: raw[0], body: raw[4:len(raw)], raw: raw }
};

// ── the handshake ────────────────────────────────────────────────────────

def u16(v: long) -> [byte] { crypto.be_bytes(v, 2) };

def vec8(b: [byte]) -> [byte] {
    let o: [byte] = [];
    o += len(b) as byte;
    o += b;
    o
};

def vec16(b: [byte]) -> [byte] {
    let o: [byte] = [];
    o += u16(len(b));
    o += b;
    o
};

def ext(typ: long, data: [byte]) -> [byte] {
    let o: [byte] = [];
    o += u16(typ);
    o += vec16(data);
    o
};

def hs_msg(typ: long, body: [byte]) -> [byte] {
    let o: [byte] = [];
    o += typ as byte;
    o += crypto.be_bytes(len(body), 3);
    o += body;
    o
};

def client_hello(host: str, random: [byte], sid: [byte], pub: [byte], alpn: str) -> [byte] {
    let b: [byte] = [3, 3];
    b += random;
    b += vec8(sid);
    let suites: [byte] = [0x13, 0x03, 0x13, 0x01, 0x13, 0x02];
    b += vec16(suites);
    b += [1, 0];
    let exts: [byte] = [];
    if (!net.is_quad(host)) {
        let sn: [byte] = [0];
        sn += vec16(bytes(host));
        exts += ext(0, vec16(sn));
    };
    let groups: [byte] = [0, 0x1d];
    exts += ext(10, vec16(groups));
    let algs: [byte] = [4, 3, 5, 3, 8, 4, 8, 5, 4, 1, 5, 1];
    exts += ext(13, vec16(algs));
    let vers: [byte] = [3, 4];
    exts += ext(43, vec8(vers));
    let share: [byte] = [0, 0x1d];
    share += vec16(pub);
    exts += ext(51, vec16(share));
    if (alpn != "") { exts += ext(16, vec16(vec8(bytes(alpn)))); };
    b += vec16(exts);
    hs_msg(1, b)
};

// The 16-bit big-endian number at b[i].

// The server's X25519 share from a ServerHello body (setting c.suite), or
// [] after fail().
def server_hello(c: Conn, b: [byte], sid: [byte]) -> [byte] {
    let none_b: [byte] = [];
    // SHA-256("HelloRetryRequest"): the random of a HelloRetryRequest
    let hrr = crypto.unhex("cf21ad74e59a6111be1d8c021e65b891c2a211167abb8c5e079e09e2c8a8339c");
    if (len(b) < 38) {
        fail(c, "a malformed ServerHello");
        return none_b;
    };
    if (crypto.bytes_eq(b[2:34], hrr)) {
        fail(c, "the server asked to retry with a key share other than X25519");
        return none_b;
    };
    let p = 34;
    let sl: long = b[p];
    if (p + 1 + sl + 3 > len(b) || !crypto.bytes_eq(b[p + 1:p + 1 + sl], sid)) {
        fail(c, "a malformed ServerHello");
        return none_b;
    };
    p = p + 1 + sl;
    let suite = struct.be16(b, p);
    if (suite != 0x1301 && suite != 0x1302 && suite != 0x1303) {
        fail(c, "the server chose a cipher suite not offered");
        return none_b;
    };
    c.suite = suite;
    p = p + 3;
    let key: [byte] = [];
    let v13 = false;
    if (p + 2 <= len(b)) {
        let end = p + 2 + struct.be16(b, p);
        p = p + 2;
        while (p + 4 <= end && end <= len(b)) {
            let et = struct.be16(b, p);
            let el = struct.be16(b, p + 2);
            let d = p + 4;
            if (d + el > end) {
                fail(c, "a malformed ServerHello");
                return none_b;
            };
            if (et == 43 && el == 2 && struct.be16(b, d) == 0x0304) { v13 = true; };
            if (et == 51 && el >= 4 && struct.be16(b, d) == 0x1d && struct.be16(b, d + 2) == 32 && el == 36) { key = b[d + 4:d + 36]; };
            p = d + el;
        };
    };
    if (!v13) {
        fail(c, "the server does not speak TLS 1.3");
        return none_b;
    };
    if (len(key) != 32) {
        fail(c, "the server sent no X25519 key share");
        return none_b;
    };
    key
};

// The certificates (DER) of a Certificate message.
def cert_list(b: [byte]) -> [[byte]] {
    let out: [[byte]] = [];
    if (len(b) < 1) { return out; };
    let p = 1 + b[0];
    if (p + 3 > len(b)) { return out; };
    let end = p + 3 + ((b[p] << 16) | (b[p + 1] << 8) | b[p + 2]);
    p = p + 3;
    while (p + 3 <= end && end <= len(b)) {
        let n = (b[p] << 16) | (b[p + 1] << 8) | b[p + 2];
        if (p + 3 + n + 2 > end) { return out; };
        out += [b[p + 3:p + 3 + n]];
        p = p + 3 + n;
        p = p + 2 + struct.be16(b, p);
    };
    out
};

// The content a server's CertificateVerify signs (RFC 8446 4.4.3).
def verify_content(thash: [byte]) -> [byte] {
    let m: [byte] = [];
    let i = 0;
    while (i < 64) {
        m += 32;
        i = i + 1;
    };
    m += bytes("TLS 1.3, server CertificateVerify");
    m += 0;
    m += thash;
    m
};

/** Complete the TLS 1.3 handshake, or close the socket and report why it failed. */
def connect(host: str, port: long, options?: Opts) -> Result<Conn, io.Error> {
    let o: Opts = {};
    if (options != none) { o = options!; };
    let secs = if (o.timeout != none) { o.timeout! } else { 30 };
    let alpn = if (o.alpn != none) { o.alpn! } else { "" };
    if (len(alpn) > 255) { return { error: io.error("ALPN protocol", io.INVALID) }; };
    let s = try net.connect(host, port, secs);
    let c: Conn = {
        socket: s, src: s.reader(), dst: s.writer(), problem: none,
        host: host, suite: 0, alpn: "", alpn_matched: false, eof: false,
        wkey: [], wiv: [], wseq: 0, wsecret: [], rkey: [], riv: [], rseq: 0, rsecret: [],
        pending: [], at: 0, hs: []
    };
    if (!handshake(c, o, alpn)) {
        return { error: c.problem! };
    };
    { value: c }
};

def handshake(c: Conn, o: Opts, alpn: str) -> bool {
    let entropy_opt: [byte]? = match crypto.random_bytes(96) {
        { value: v } => some(v),
        { error: err } => { fail(c, err.message, err.code); none },
    };
    if (entropy_opt == none) { return false; };
    let entropy = entropy_opt!;
    let priv = entropy[0:32];
    let pub_opt: [byte]? = match crypto.x25519_base(priv) {
        { value: v } => some(v),
        { error: err } => { fail(c, err.message, err.code); none },
    };
    if (pub_opt == none) { return false; };
    let pub = pub_opt!;
    let sid = entropy[32:64];
    let ch = client_hello(c.host, entropy[64:96], sid, pub, alpn);
    let tr: [byte] = [];
    tr += ch;
    if (!write_plain(c, 22, ch, 0x0301)) { return false; };
    let sh = next_msg(c);
    if (sh.typ != 2) { return fail(c, "expected a ServerHello"); };
    let spub = server_hello(c, sh.body, sid);
    if (len(spub) == 0) { return false; };
    tr += sh.raw;
    let h = suite_hash(c.suite);
    let shared_opt: [byte]? = match crypto.x25519(priv, spub) {
        { value: v } => some(v),
        { error: err } => { fail(c, err.message, err.code); none },
    };
    if (shared_opt == none) { return false; };
    let shared = shared_opt!;
    let early = crypto.hkdf_extract(h, [], struct.zeros(h.size));
    let empty: [byte] = [];
    let hsec = crypto.hkdf_extract(h, derive(h, early, "derived", empty), shared);
    let chs = derive(h, hsec, "c hs traffic", tr);
    let shs = derive(h, hsec, "s hs traffic", tr);
    set_read(c, shs);
    set_write(c, chs);
    // EncryptedExtensions .. server Finished
    let certs: [[byte]] = [];
    let asked = false;
    let verified = false;
    let done = false;
    while (!done) {
        let m = next_msg(c);
        if (m.typ < 0) { return false; };
        if (m.typ == 8) {
            c.alpn = ee_alpn(m.body);
            // A peer may omit ALPN, but must not select an unoffered protocol.
            if (c.alpn != "" && c.alpn != alpn) { return fail(c, "unexpected ALPN protocol"); };
            c.alpn_matched = alpn != "" && c.alpn == alpn;
        } else if (m.typ == 13) {
            asked = true;
        } else if (m.typ == 11) {
            certs = cert_list(m.body);
            if (len(certs) == 0) { return fail(c, "the server sent no certificate"); };
            let insecure = o.insecure != none && o.insecure!;
            if (!insecure) {
                let now = time_us() / 1000000;
                let why: x509.Error? = if (o.anchors != none) {
                    x509.verify_chain_with(certs, c.host, now, x509.anchors_pem(o.anchors !))
                } else {
                    x509.verify_chain(certs, c.host, now)
                };
                if let some(e) = why { return fail(c, e.message); };
            };
        } else if (m.typ == 15) {
            if (len(certs) == 0 || len(m.body) < 4) { return fail(c, "a CertificateVerify without a certificate"); };
            let scheme = struct.be16(m.body, 0);
            let sig = m.body[4:len(m.body)];
            if (!x509.verify_signed(certs[0], scheme, verify_content(crypto.hash_digest(h, tr)), sig)) {
                return fail(c, "the server's CertificateVerify signature does not hold");
            };
            verified = true;
        } else if (m.typ == 20) {
            let fk = hkdf_label(h, shs, "finished", [], h.size);
            if (!crypto.bytes_eq(crypto.hmac(h, fk, crypto.hash_digest(h, tr)), m.body)) {
                return fail(c, "the server's Finished does not match");
            };
            if (!verified) { return fail(c, "the server proved no certificate"); };
            done = true;
        } else {
            return fail(c, "an unexpected handshake message " + m.typ as str);
        };
        tr += m.raw;
    };
    let msec = crypto.hkdf_extract(h, derive(h, hsec, "derived", empty), struct.zeros(h.size));
    let cap = derive(h, msec, "c ap traffic", tr);
    let sap = derive(h, msec, "s ap traffic", tr);
    // ChangeCipherSpec for middleboxes (RFC 8446 D.4), then our Finished
    let ccs: [byte] = [1];
    if (!write_plain(c, 20, ccs, 0x0303)) { return false; };
    if (asked) {
        // a Certificate with none: no client certificate
        let none_cert: [byte] = [0, 0, 0, 0];
        let cm = hs_msg(11, none_cert);
        if (!write_sealed(c, 22, cm)) { return false; };
        tr += cm;
    };
    let cfk = hkdf_label(h, chs, "finished", [], h.size);
    let fin = hs_msg(20, crypto.hmac(h, cfk, crypto.hash_digest(h, tr)));
    if (!write_sealed(c, 22, fin)) { return false; };
    set_read(c, sap);
    set_write(c, cap);
    true
};

// The protocol an EncryptedExtensions body chose by ALPN ("" for none).
def ee_alpn(b: [byte]) -> str {
    if (len(b) < 2) { return ""; };
    let end = 2 + struct.be16(b, 0);
    let p = 2;
    while (p + 4 <= end && end <= len(b)) {
        let et = struct.be16(b, p);
        let el = struct.be16(b, p + 2);
        if (et == 16 && el >= 3 && p + 4 + el <= end) {
            let n: long = b[p + 6];
            if (p + 7 + n <= end) { return from_bytes(b[p + 7:p + 7 + n]); };
        };
        p = p + 4 + el;
    };
    ""
};

// ── application data ─────────────────────────────────────────────────────

/** Write up to one record. Use w.write_all for a complete message. */
def (c: Conn) write(data: [byte], offset: long, count: long) -> long {
    if (!io.valid_range(data, offset, count)) { return io.INVALID; };
    if (count == 0) { return 0; };
    if (c.problem != none) { return c.problem!.code; };
    if (c.socket.handle < 0) { return io.CLOSED; };
    let n = if (count > 16384) { 16384 } else { count };
    if (!write_record(c, 23, data, offset, n)) { return c.problem!.code; };
    n
};

/** Deliver decrypted bytes once, preserving record tails across short reads. */
def (c: Conn) read(buf: [byte], offset: long, count: long) -> long {
    if (!io.valid_range(buf, offset, count)) { return io.INVALID; };
    if (count == 0) { return 0; };
    if (c.problem != none) { return c.problem!.code; };
    if (c.socket.handle < 0) { return io.CLOSED; };
    if (c.eof) { return 0; };
    while (c.at == len(c.pending)) {
        let r = read_record(c);
        if (r.typ == 23) {
            c.pending = r.body;
            c.at = 0;
        } else if (r.typ == 22) {
            c.hs += r.body;
            if (!post_handshake(c)) { return c.problem!.code; };
        } else if (r.typ == 21) {
            if (len(r.body) == 2 && r.body[1] == 0) {
                c.eof = true;
                return 0;
            };
            fail(c, alert_text(r.body));
            return c.problem!.code;
        } else {
            fail(c, "unexpected TLS application record");
            return c.problem!.code;
        };
    };
    let n = len(c.pending) - c.at;
    if (n > count) { n = count; };
    for i in 0..n { buf[offset + i] = c.pending[c.at + i]; };
    c.at += n;
    n
};

def (c: Conn) reader() -> io.Reader {
    { read: def (buf: [byte], offset: long, count: long) -> long { c.read(buf, offset, count) } }
};

def (c: Conn) writer() -> io.Writer {
    { write: def (buf: [byte], offset: long, count: long) -> long { c.write(buf, offset, count) } }
};

// Handshake messages after the handshake: NewSessionTicket (ignored),
// KeyUpdate (the read keys move on; answered when asked).
def post_handshake(c: Conn) -> bool {
    while (len(c.hs) >= 4 && len(c.hs) >= 4 + ((c.hs[1] << 16) | (c.hs[2] << 8) | c.hs[3])) {
        let n = (c.hs[1] << 16) | (c.hs[2] << 8) | c.hs[3];
        let typ: long = c.hs[0];
        let body = c.hs[4:4 + n];
        c.hs = c.hs[4 + n:len(c.hs)];
        if (typ == 24) {
            let h = suite_hash(c.suite);
            set_read(c, hkdf_label(h, c.rsecret, "traffic upd", [], h.size));
            if (len(body) == 1 && body[0] == 1) {
                let ku: [byte] = [0];
                if (!write_sealed(c, 22, hs_msg(24, ku))) { return false; };
                set_write(c, hkdf_label(h, c.wsecret, "traffic upd", [], h.size));
            };
        } else if (typ != 4) {
            return fail(c, "an unexpected handshake message " + typ as str);
        };
    };
    true
};

/** Send close_notify once, then release the socket even if the alert failed. */
def (c: Conn) close() -> io.Error? {
    if (c.socket.handle < 0) { return none; };
    let alert: [byte] = [1, 0];
    if (!write_sealed(c, 21, alert)) { return c.problem; };
    c.socket.close()
};
