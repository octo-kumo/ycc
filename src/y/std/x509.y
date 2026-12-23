// std/x509.y — X.509 certificates (RFC 5280) as a TLS client needs them:
// DER, PEM bundles, the system's trust anchors, and the verification of a
// server's chain for a host name.
//
//     import x509;
//     let why = x509.verify_chain(chain, "example.com", time_us() / 1000000);
//     // none when the chain is good; else some(Error)
//
// A chain is the DER of the server's certificates, its own first. It is
// good when some path leads from that certificate to a trust anchor
// (the system bundle, or anchors of the caller's), each certificate
// signed by the next (RSA PKCS #1 v1.5 or ECDSA on P-256/P-384, SHA-2),
// each in its validity period; and the first one names the host (its
// subjectAltName DNS names, `*.` matching one label) and may serve TLS (key
// usage, extended key usage). Each issuer is a CA that may sign certificates
// for this purpose, at this depth, and for the names below it (basic
// constraints, key usage, extended key usage, name constraints). An extension
// marked critical that is not understood refuses its certificate.
// Not checked: revocation, policies.
import crypto;
import fs;
import io;
import struct;

export {
    Error, Cert, parse_cert, names_host, pem_certs, verify_chain,
    verify_chain_with, anchors_pem, system_roots, verify_signed, name_matches
};

type Error = { message: str };

// ── DER (X.690) ──────────────────────────────────────────────────────────

// An element of b: its tag byte, where it starts, where its contents start
// (at) and end (end); tag -1 for one that is malformed.
type Tlv = { tag: long, start: long, at: long, end: long };

def tlv(b: [byte], p: long, limit: long) -> Tlv {
    let bad: Tlv = { tag: -1, start: p, at: p, end: p };
    if (p < 0 || p + 2 > limit) { return bad; };
    let tag: long = b[p];
    let l: long = b[p + 1];
    let at = p + 2;
    if (l >= 128) {
        let n = l & 127;
        if (n == 0 || n > 4 || at + n > limit) { return bad; };
        l = 0;
        let i = 0;
        while (i < n) {
            l = (l << 8) | b[at + i];
            i = i + 1;
        };
        at = at + n;
    };
    if (at + l > limit) { return bad; };
    { tag: tag, start: p, at: at, end: at + l }
};

// The elements inside constructed element e (a malformed one ends them).
def kids(b: [byte], e: Tlv) -> [Tlv] {
    let out: [Tlv] = [];
    let p = e.at;
    while (p < e.end) {
        let k = tlv(b, p, e.end);
        if (k.tag < 0) { return out; };
        out += k;
        p = k.end;
    };
    out
};

def content(b: [byte], e: Tlv) -> [byte] { b[e.at:e.end] };
def element(b: [byte], e: Tlv) -> [byte] { b[e.start:e.end] };

// ── base64 and PEM ───────────────────────────────────────────────────────

// The DER of every CERTIFICATE block in PEM text.
def pem_certs(text: str) -> [[byte]] {
    let out: [[byte]] = [];
    let begin = "-----BEGIN CERTIFICATE-----";
    let end = "-----END CERTIFICATE-----";
    let p = index_of(text, begin);
    while (p >= 0) {
        let rest = text[p + len(begin):len(text)];
        let q = index_of(rest, end);
        if (q < 0) { return out; };
        out += [struct.b64_decode(rest[0:q])];
        let after = rest[q + len(end):len(rest)];
        text = after;
        p = index_of(text, begin);
    };
    out
};

// ── time ─────────────────────────────────────────────────────────────────

// Days from 1970-01-01 to y-m-d (proleptic Gregorian; Howard Hinnant's
// days_from_civil).
def days_from_civil(y0: long, m: long, d: long) -> long {
    let y = y0;
    if (m <= 2) { y = y - 1; };
    let era = y / 400;
    if (y < 0) { era = (y - 399) / 400; };
    let yoe = y - era * 400;
    let mp = m + 9;
    if (m > 2) { mp = m - 3; };
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
};

def digits(b: [byte], p: long, n: long) -> long {
    let v = 0;
    let i = 0;
    while (i < n) {
        let c = b[p + i];
        if (c < '0' || c > '9') { return -1; };
        v = v * 10 + (c - '0');
        i = i + 1;
    };
    v
};

// A UTCTime (YYMMDDHHMMSSZ) or GeneralizedTime (YYYYMMDDHHMMSSZ) as Unix
// seconds; -1 for another form.
def asn1_time(b: [byte], e: Tlv) -> long {
    let p = e.at;
    let n = e.end - e.at;
    let y = -1;
    if (e.tag == 0x17 && n == 13) {
        y = digits(b, p, 2);
        if (y >= 0) {
            if (y < 50) { y = y + 2000; } else { y = y + 1900; };
        };
        p = p + 2;
    } else if (e.tag == 0x18 && n == 15) {
        y = digits(b, p, 4);
        p = p + 4;
    };
    if (y < 0 || b[e.end - 1] != 'Z') { return -1; };
    let mo = digits(b, p, 2);
    let d = digits(b, p + 2, 2);
    let h = digits(b, p + 4, 2);
    let mi = digits(b, p + 6, 2);
    let s = digits(b, p + 8, 2);
    if (mo < 1 || mo > 12 || d < 1 || d > 31 || h < 0 || mi < 0 || s < 0) { return -1; };
    days_from_civil(y, mo, d) * 86400 + h * 3600 + mi * 60 + s
};

// ── certificates ─────────────────────────────────────────────────────────

// What verification reads of a certificate. The algorithms are the hex of
// their OIDs; `key` is an RSAPublicKey's DER or an EC point (04 x y).
type Cert = {
    ok: bool, der: [byte], tbs: [byte], sig_alg: str, sig: [byte],
    issuer: [byte], subject: [byte], not_before: long, not_after: long,
    key_alg: str, key_curve: str, key: [byte], is_ca: bool, dns: [str],
    ips: [[byte]], ext: Ext
};

// A GeneralName: its context tag (0x82 dNSName, 0x87 iPAddress, 0xa4
// directoryName, ...) and contents.
type Name = { tag: long, value: [byte] };

// The extensions that limit what a certificate is good for. path_len is -1
// for no limit; usage is keyUsage's first byte (0x80 digitalSignature ...
// 0x04 keyCertSign), -1 when absent; server is false when extKeyUsage is
// there without serverAuth; refused names a critical extension that is
// unknown, or one that is malformed.
type Ext = {
    seen: [str], basic: bool, ca: bool, path_len: long, usage: long, server: bool,
    names: [Name], permitted: [Name], excluded: [Name], refused: str
};

def no_ext() -> Ext {
    { seen: [], basic: false, ca: false, path_len: -1, usage: -1, server: true,
        names: [], permitted: [], excluded: [], refused: "" }
};

let OID_RSA = "2a864886f70d010101";
let OID_EC = "2a8648ce3d0201";
let OID_P256 = "2a8648ce3d030107";
let OID_P384 = "2b81040022";

// NameConstraints' GeneralSubtrees; false when malformed. A minimum or a
// maximum (RFC 5280 allows neither) counts as malformed.
def read_subtrees(b: [byte], e: Tlv, out: [Name]) -> bool {
    foreach (tree in kids(b, e)) {
        let parts = kids(b, tree);
        if (tree.tag != 0x30 || len(parts) != 1) { return false; };
        let size = parts[0].end - parts[0].at;
        if (parts[0].tag == 0x87 && size != 8 && size != 32) { return false; };
        out += { tag: parts[0].tag, value: content(b, parts[0]) };
    };
    true
};

// Extension id's value into x; false when it is not one of these.
def read_ext(b: [byte], id: str, val: Tlv, x: Ext) -> bool {
    let inner = tlv(b, val.at, val.end);
    let ok = inner.end == val.end;
    if (id == "551d13") {                       // basicConstraints
        let bc = kids(b, inner);
        ok = ok && inner.tag == 0x30;
        x.basic = true;
        let i = 0;
        if (len(bc) > 0 && bc[0].tag == 0x01) {
            x.ca = bc[0].end > bc[0].at && b[bc[0].at] != 0;
            i = 1;
        };
        if (i < len(bc)) {
            let size = bc[i].end - bc[i].at;
            ok = ok && bc[i].tag == 0x02 && size > 0 && b[bc[i].at] < 128;
            // more than one byte is a limit no path here can reach
            x.path_len = 1 << 30;
            if (size == 1) { x.path_len = b[bc[i].at]; };
        };
    } else if (id == "551d0f") {                // keyUsage
        ok = ok && inner.tag == 0x03 && inner.end - inner.at >= 1;
        x.usage = 0;
        if (ok && inner.end - inner.at >= 2) { x.usage = b[inner.at + 1]; };
    } else if (id == "551d25") {                // extKeyUsage
        ok = ok && inner.tag == 0x30;
        x.server = false;
        foreach (k in kids(b, inner)) {
            let use = crypto.hex(content(b, k));
            // serverAuth, anyExtendedKeyUsage
            if (use == "2b06010505070301" || use == "551d2500") { x.server = true; };
        };
    } else if (id == "551d11") {                // subjectAltName
        ok = ok && inner.tag == 0x30;
        foreach (gn in kids(b, inner)) { x.names += { tag: gn.tag, value: content(b, gn) }; };
    } else if (id == "551d1e") {                // nameConstraints
        ok = ok && inner.tag == 0x30;
        foreach (part in kids(b, inner)) {
            if (part.tag == 0xa0) { ok = ok && read_subtrees(b, part, x.permitted); }
            else if (part.tag == 0xa1) { ok = ok && read_subtrees(b, part, x.excluded); }
            else { ok = false; };
        };
    } else if (id != "551d20") {
        // certificatePolicies, the one let through, limits nothing unless a
        // policy is asked for
        return false;
    };
    if (!ok) { x.refused = id; };
    true
};

// Every extension of the [3] element e.
def read_exts(b: [byte], e: Tlv) -> Ext {
    let x = no_ext();
    let exts = kids(b, e);
    if (len(exts) != 1 || exts[0].tag != 0x30) { x.refused = "extensions"; return x; };
    foreach (ext in kids(b, exts[0])) {
        let ek = kids(b, ext);
        let n = len(ek);
        if (n < 2 || n > 3 || ek[0].tag != 0x06 || ek[n - 1].tag != 0x04 || (n == 3 && ek[1].tag != 0x01)) {
            x.refused = "extensions";
            return x;
        };
        let id = crypto.hex(content(b, ek[0]));
        let critical = n == 3 && ek[1].end > ek[1].at && b[ek[1].at] != 0;
        if (id in x.seen) { x.refused = id; };  // at most one of each
        x.seen += id;
        if (!read_ext(b, id, ek[n - 1], x) && critical) { x.refused = id; };
    };
    x
};

// The certificate whose DER is b, or an Error when it is malformed.
def parse_cert(b: [byte]) -> Result<Cert, Error> {
    let top = tlv(b, 0, len(b));
    if (top.tag != 0x30) { return { error: { message: "malformed certificate" } }; };
    let parts = kids(b, top);
    if (len(parts) != 3 || parts[0].tag != 0x30 || parts[1].tag != 0x30 || parts[2].tag != 0x03) {
        return { error: { message: "malformed certificate" } };
    };
    let sa = kids(b, parts[1]);
    let sigbits = content(b, parts[2]);
    if (len(sa) < 1 || sa[0].tag != 0x06 || len(sigbits) < 1 || sigbits[0] != 0) {
        return { error: { message: "malformed certificate" } };
    };
    let t = kids(b, parts[0]);
    let i = 0;
    if (len(t) > 0 && t[0].tag == 0xa0) { i = 1; };
    if (len(t) < i + 6) { return { error: { message: "malformed certificate" } }; };
    let validity = kids(b, t[i + 3]);
    if (len(validity) != 2) { return { error: { message: "malformed certificate" } }; };
    let spki = kids(b, t[i + 5]);
    if (len(spki) != 2 || spki[1].tag != 0x03) { return { error: { message: "malformed certificate" } }; };
    let ka = kids(b, spki[0]);
    if (len(ka) < 1 || ka[0].tag != 0x06) { return { error: { message: "malformed certificate" } }; };
    let curve = "";
    if (len(ka) > 1 && ka[1].tag == 0x06) { curve = crypto.hex(content(b, ka[1])); };
    let keybits = content(b, spki[1]);
    if (len(keybits) < 1) { return { error: { message: "malformed certificate" } }; };
    // the algorithm inside the signed part is the one it is signed with
    if (!crypto.bytes_eq(element(b, t[i + 1]), element(b, parts[1]))) {
        return { error: { message: "malformed certificate" } };
    };
    let ext = no_ext();
    for j in i + 6..len(t) {
        if (t[j].tag == 0xa3) { ext = read_exts(b, t[j]); };
    };
    let dns: [str] = [];
    let ips: [[byte]] = [];
    foreach (n in ext.names) {
        if (n.tag == 0x82) { dns += from_bytes(n.value); }
        // GeneralName 7 is iPAddress: 4 bytes for IPv4, 16 for IPv6 (RFC
        // 5280 4.2.1.6).
        else if (n.tag == 0x87) { ips += n.value; };
    };
    { value: {
            ok: true, der: b, tbs: element(b, parts[0]), sig_alg: crypto.hex(content(b, sa[0])),
            sig: sigbits[1:len(sigbits)], issuer: element(b, t[i + 2]), subject: element(b, t[i + 4]),
            not_before: asn1_time(b, validity[0]), not_after: asn1_time(b, validity[1]),
            key_alg: crypto.hex(content(b, ka[0])), key_curve: curve, key: keybits[1:len(keybits)],
            is_ca: ext.ca, dns: dns, ips: ips, ext: ext
        } }
};

// ── signatures ───────────────────────────────────────────────────────────

// The hash a signature algorithm (OID hex) uses: its digest of data, or
// [] for an algorithm not supported (SHA-1 among them).
def alg_digest(alg: str, data: [byte]) -> [byte] {
    let none_d: [byte] = [];
    if (alg == "2a864886f70d01010b" || alg == "2a8648ce3d040302") { crypto.sha256(data) }
    else if (alg == "2a864886f70d01010c" || alg == "2a8648ce3d040303") { crypto.sha384(data) }
    else if (alg == "2a864886f70d01010d" || alg == "2a8648ce3d040304") { crypto.sha512(data) }
    else { none_d }
};

// An RSAPublicKey's modulus and exponent ([] each when malformed).
def rsa_key(k: [byte]) -> [[byte]] {
    let out: [[byte]] = [];
    let top = tlv(k, 0, len(k));
    if (top.tag != 0x30) { return out; };
    let ne = kids(k, top);
    if (len(ne) != 2 || ne[0].tag != 0x02 || ne[1].tag != 0x02) { return out; };
    out += [content(k, ne[0])];
    out += [content(k, ne[1])];
    out
};

// An ECDSA signature's DER (SEQUENCE { r INTEGER, s INTEGER }) as r, s.
def ecdsa_rs(sig: [byte]) -> [[byte]] {
    let out: [[byte]] = [];
    let top = tlv(sig, 0, len(sig));
    if (top.tag != 0x30) { return out; };
    let rs = kids(sig, top);
    if (len(rs) != 2 || rs[0].tag != 0x02 || rs[1].tag != 0x02) { return out; };
    out += [content(sig, rs[0])];
    out += [content(sig, rs[1])];
    out
};

// sig is a good signature of digest by key holder c: RSA PKCS #1 v1.5
// (pss false) or PSS (pss true, MGF1 and salt from the digest's hash),
// or ECDSA (sig in DER) on the curve of c's key.
def key_verifies(c: Cert, digest: [byte], sig: [byte], pss: bool) -> bool {
    if (len(digest) == 0) { return false; };
    if (c.key_alg == OID_RSA) {
        let ne = rsa_key(c.key);
        if (len(ne) != 2) { return false; };
        if (pss) {
            let h = crypto.hash_sha256();
            if (len(digest) == 48) { h = crypto.hash_sha384(); };
            crypto.rsa_verify_pss(ne[0], ne[1], h, digest, sig)
        } else {
            crypto.rsa_verify_pkcs1(ne[0], ne[1], digest, sig)
        }
    } else if (c.key_alg == OID_EC && !pss) {
        let rs = ecdsa_rs(sig);
        if (len(rs) != 2 || len(c.key) < 1 || c.key[0] != 4) { return false; };
        let n = (len(c.key) - 1) / 2;
        let qx = c.key[1:1 + n];
        let qy = c.key[1 + n:len(c.key)];
        if (c.key_curve == OID_P256 && n == 32) { crypto.ecdsa_verify(crypto.p256(), qx, qy, digest, rs[0], rs[1]) }
        else if (c.key_curve == OID_P384 && n == 48) { crypto.ecdsa_verify(crypto.p384(), qx, qy, digest, rs[0], rs[1]) }
        else { false }
    } else { false }
};

// Certificate c is signed by the holder of `by`'s key.
def signed_by(c: Cert, by: Cert) -> bool {
    let alg = c.sig_alg;
    let ec = alg == "2a8648ce3d040302" || alg == "2a8648ce3d040303" || alg == "2a8648ce3d040304";
    if (ec != (by.key_alg == OID_EC)) { return false; };
    key_verifies(by, alg_digest(alg, c.tbs), c.sig, false)
};

// A TLS 1.3 CertificateVerify signature (RFC 8446 4.2.3) of data by the
// key of the certificate whose DER is leaf: scheme rsa_pss_rsae_sha256
// (0x0804) or _sha384 (0x0805), ecdsa_secp256r1_sha256 (0x0403) or
// ecdsa_secp384r1_sha384 (0x0503).
def verify_signed(leaf: [byte], scheme: long, data: [byte], sig: [byte]) -> bool {
    let co: Cert? = match parse_cert(leaf) { { value: v } => some(v), { error: _ } => none };
    if (co == none) { return false; };
    let c = co!;
    if (scheme == 0x0804) { c.key_alg == OID_RSA && key_verifies(c, crypto.sha256(data), sig, true) }
    else if (scheme == 0x0805) { c.key_alg == OID_RSA && key_verifies(c, crypto.sha384(data), sig, true) }
    else if (scheme == 0x0403) { c.key_curve == OID_P256 && key_verifies(c, crypto.sha256(data), sig, false) }
    else if (scheme == 0x0503) { c.key_curve == OID_P384 && key_verifies(c, crypto.sha384(data), sig, false) }
    else { false }
};

// ── trust anchors ────────────────────────────────────────────────────────

let roots: [Cert] = [];
let roots_read = false;

def parse_der_roots(buf: [byte], total: long) -> [Cert] {
    let out: [Cert] = [];
    let p = 0;
    while (p + 4 <= total) {
        let n = struct.le32(buf, p);
        p += 4;
        if (n < 0 || p + n > total) { break; };
        if let { value: c } = parse_cert(buf[p:p + n]) { out += c; };
        p += n;
    };
    out
};

// The system's trust anchors: OS certificate store when available (Windows),
// else the first Linux CA bundle found, read once.
def system_roots() -> [Cert] {
    if (!roots_read) {
        roots_read = true;
        let probe: [byte; 1] = [0; 1];
        let need = os_call("y_os_system_certs", &probe[0], 0);
        if (need > 0) {
            let buf = io.buffer(need);
            let got = os_call("y_os_system_certs", &buf[0], need);
            if (got > 0 && got <= need) {
                heap { roots = parse_der_roots(buf, got); };
            };
        } else if (need < 0) {
            let paths = ["/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt",
                "/etc/ssl/ca-bundle.pem", "/etc/ssl/cert.pem", "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem"];
            foreach (p in paths) {
                if (len(roots) == 0) {
                    let text = match fs.read_text(p) { { value: v } => some(v), { error: _ } => none };
                    // kept for the process: outside any open region
                    if (text != none) { heap { roots = anchors_pem(text !); } };
                };
            };
        };
    };
    roots
};

// The certificates of a PEM text, as trust anchors.
def anchors_pem(text: str) -> [Cert] {
    let out: [Cert] = [];
    foreach (der in pem_certs(text)) {
        if let { value: c } = parse_cert(der) { out += c; };
    };
    out
};

// ── chains and names ─────────────────────────────────────────────────────

def in_period(c: Cert, now: long) -> bool { c.not_before <= now && now <= c.not_after };

// host matches a certificate's DNS name: equal but for case, or one label
// in place of a leading `*`.
def name_matches(pattern: str, host: str) -> bool {
    let p = pattern.lower();
    let h = host.lower();
    if (p == h) { return true; };
    if (len(p) > 2 && p[0] == '*' && p[1] == '.') {
        let rest = p[1:len(p)];
        let cut = len(h) - len(rest);
        cut > 0 && h[cut:len(h)] == rest && index_of(h[0:cut], ".") < 0
    } else { false }
};

// The four bytes of a dotted-quad host, or none when host is not one. Only the
// canonical decimal form is accepted (four parts, 0..255, no leading zero, no
// spaces), because a host string that is not an address must never accidentally
// compare equal to a SAN's bytes.
def ipv4_bytes(host: str) -> [byte]? {
    let n = len(host);
    let out: [byte] = [];
    let v = 0;
    let digits = 0;
    let i = 0;
    let ok = true;
    while (i < n) {
        let c = host[i];
        if (c == 46) {
            if (digits == 0) { ok = false; } else { out += v as byte; };
            v = 0;
            digits = 0;
        } else if (c >= 48 && c <= 57) {
            if (digits == 1 && v == 0) { ok = false; };
            v = v * 10 + (c - 48);
            digits = digits + 1;
            if (v > 255 || digits > 3) { ok = false; };
        } else {
            ok = false;
        };
        if (ok) { i = i + 1; } else { i = n; };
    };
    if (!ok || digits == 0 || len(out) != 3) { none } else { out += v as byte; some(out) }
};

def (c: Cert) names_host(host: str) -> bool {
    let ok = false;
    foreach (d in c.dns) {
        if (name_matches(d, host)) { ok = true; };
    };
    // An iPAddress SAN names an IP literal, and a certificate that serves one
    // says so there rather than in a dNSName. This check used to read only
    // c.dns, so a certificate with `IP:127.0.0.1` alone was refused while the
    // same certificate with `DNS:127.0.0.1` added was accepted -- and OpenSSL's
    // s_client verifies the same certificate. Only IPv4 literals are matched here; a
    // 16-byte (IPv6) SAN is left for whoever adds an IPv6 host parser.
    if (!ok) {
        let want = ipv4_bytes(host);
        if (want != none) {
            foreach (a in c.ips) {
                if (len(a) == 4 && crypto.bytes_eq(a, want !)) { ok = true; };
            };
        };
    };
    ok
};

// ── what an issuer may sign ──────────────────────────────────────────────

// A distinguished name (the DER of its SEQUENCE) as one comparable string per
// attribute: string type, case and repeated spaces do not tell names apart
// (RFC 5280 7.1).
def dn_parts(der: [byte]) -> [str] {
    let out: [str] = [];
    foreach (rdn in kids(der, tlv(der, 0, len(der)))) {
        foreach (atv in kids(der, rdn)) {
            let kv = kids(der, atv);
            if (len(kv) == 2) {
                let words = from_bytes(content(der, kv[1])).lower().split(" ").filter((w) => len(w) > 0);
                out += crypto.hex(content(der, kv[0])) + "=" + join(words, " ");
            } else { out += "?"; };
        };
    };
    out
};

// host is the constraint or below it. A leading dot asks for below only.
def dns_within(host: str, limit: str) -> bool {
    if (limit == "" || host == limit) { return true; };
    let tail = if (limit[0] == '.') { limit } else { "." + limit };
    len(host) > len(tail) && host.ends_with(tail)
};

// Name n is in the subtree `limit` (of the same kind). `excluded` says which
// way to err: a wildcard covers every name one label down, so it meets an
// excluded subtree that starts there.
def name_within(n: Name, limit: Name, excluded: bool) -> bool {
    if (n.tag == 0x82) {
        let host = from_bytes(n.value).lower();
        let l = from_bytes(limit.value).lower();
        if (dns_within(host, l)) { return true; };
        if (!excluded || !host.starts_with("*.")) { return false; };
        let bare = if (l[0] == '.') { l[1:] } else { l };
        let dot = index_of(bare, ".");
        return dot >= 0 && bare[dot:] == host[1:];
    };
    if (n.tag == 0x87) {
        let size = len(n.value);
        if (len(limit.value) != 2 * size) { return false; };
        for i in 0..size {
            let mask = limit.value[size + i];
            if ((n.value[i] & mask) != (limit.value[i] & mask)) { return false; };
        };
        return true;
    };
    if (n.tag == 0xa4) {
        let name = dn_parts(n.value);
        let head = dn_parts(limit.value);
        return len(head) <= len(name) && name[0:len(head)] == head;
    };
    excluded                                    // a kind not understood
};

// Certificate c breaks no name constraint of the issuer extensions x.
def names_allowed(c: Cert, x: Ext) -> bool {
    if (len(x.permitted) == 0 && len(x.excluded) == 0) { return true; };
    let names = c.ext.names[:];
    if (len(kids(c.subject, tlv(c.subject, 0, len(c.subject)))) > 0) { names += { tag: 0xa4, value: c.subject }; };
    foreach (n in names) {
        foreach (e in x.excluded) {
            if (e.tag == n.tag && name_within(n, e, true)) { return false; };
        };
        let limited = false;
        let inside = false;
        foreach (p in x.permitted) {
            if (p.tag == n.tag) {
                limited = true;
                if (name_within(n, p, false)) { inside = true; };
            };
        };
        if (limited && !inside) { return false; };
    };
    true
};

// Why `by` may not issue the last certificate of path (the leaf first), "" when
// it may. The signature is checked apart.
def issuer_refused(by: Cert, path: [Cert], anchor: bool) -> str {
    let x = by.ext;
    if (x.refused != "") { return "an issuer has a critical or malformed extension that is not supported"; };
    // a trust anchor may predate basicConstraints
    if (!x.ca && (x.basic || !anchor)) { return "an issuer is not a certificate authority"; };
    if (x.usage >= 0 && (x.usage & 4) == 0) { return "an issuer may not sign certificates"; };
    if (!x.server) { return "an issuer may not sign for TLS servers"; };
    let below = 0;
    for i in 0..len(path) {
        // a CA's certificate for itself (a key change) neither counts nor is limited
        if (i == 0 || !crypto.bytes_eq(path[i].subject, path[i].issuer)) {
            if (i > 0) { below++; };
            if (!names_allowed(path[i], x)) { return "a name is outside an issuer's name constraints"; };
        };
    };
    if (x.path_len >= 0 && below > x.path_len) { return "the chain is longer than an issuer allows"; };
    ""
};

// A path search. At most MAX_CHECKS signatures are checked: certificates that
// all sign each other would otherwise make it try every order.
const MAX_CHECKS = 100;
const MAX_DEPTH = 8;
type Search = { pool: [Cert], anchors: [Cert], now: long, checks: long, why: str };

// "" when the last certificate of path (the leaf first) leads to a trust
// anchor: an anchor, or a certificate of the pool, that is its issuer, in its
// period, allowed to issue the path and with a good signature on it; then on
// from there.
def path_from(s: Search, path: [Cert]) -> str {
    let cur = path[len(path) - 1];
    foreach (anchor in [true, false]) {
        let group = if (anchor) { s.anchors } else { s.pool };
        if (!anchor && len(path) >= MAX_DEPTH) { return "the chain is too long"; };
        foreach (c in group) {
            if (!crypto.bytes_eq(c.subject, cur.issuer) || !in_period(c, s.now)) { continue; };
            // the same authority twice only lengthens a path
            if (!anchor && path.some((p) => crypto.bytes_eq(p.subject, c.subject) && crypto.bytes_eq(p.key, c.key))) { continue; };
            let why = issuer_refused(c, path, anchor);
            if (why != "") { s.why = why; continue; };
            if (s.checks >= MAX_CHECKS) { return "the chain is too complex"; };
            s.checks++;
            if (!signed_by(cur, c)) { continue; };
            if (anchor || path_from(s, path + [c]) == "") { return ""; };
        };
    };
    if (s.why != "") { s.why } else { "certificate signed by an unknown authority" }
};

// none when chain (DER, the server's certificate first) is good for host at
// time now (Unix seconds) with these trust anchors; else some(Error).
def verify_chain_with(chain: [[byte]], host: str, now: long, anchors: [Cert]) -> Error? {
    if (len(chain) == 0) { return some({ message: "no certificate" }); };
    let leafo: Cert? = match parse_cert(chain[0]) { { value: v } => some(v), { error: e } => none };
    if (leafo == none) { return some({ message: "malformed certificate" }); };
    let leaf = leafo!;
    if (!in_period(leaf, now)) { return some({ message: "certificate has expired or is not yet valid" }); };
    if (!leaf.names_host(host)) { return some({ message: "certificate is not valid for " + host }); };
    if (leaf.ext.refused != "") { return some({ message: "certificate has a critical or malformed extension that is not supported" }); };
    // digitalSignature, keyEncipherment or keyAgreement
    if (!leaf.ext.server || (leaf.ext.usage >= 0 && (leaf.ext.usage & 0xa8) == 0)) {
        return some({ message: "certificate is not for a TLS server" });
    };
    foreach (a in anchors) {
        if (crypto.bytes_eq(a.der, leaf.der)) { return none; };
    };
    let pool: [Cert] = [];
    let i = 1;
    while (i < len(chain)) {
        if let { value: c } = parse_cert(chain[i]) { pool += c; };
        i = i + 1;
    };
    let why = path_from({ pool: pool, anchors: anchors, now: now, checks: 0, why: "" }, [leaf]);
    if (why == "") { none } else { some({ message: why }) }
};

// verify_chain_with the system's trust anchors.
def verify_chain(chain: [[byte]], host: str, now: long) -> Error? {
    verify_chain_with(chain, host, now, system_roots())
};
