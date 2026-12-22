// tools/keyserver/keygen.y -- create the keyserver's RSA server key and its
// public pin. Needs `openssl` in PATH. Writes PREFIX.key (modulus and private
// exponent) and PREFIX.pub (modulus and public exponent), both hex lines.
import fs;
import io;
import process;
import crypto;

def field(lines: [str], name: str) -> str {
    let out = "";
    let on = false;
    foreach (l in lines) {
        if (l.starts_with(name + ":")) {
            on = true;
            out += l[name.length + 1:].trim();
        } else if (on) {
            if (len(l) > 0 && l[0] == ' ' && l.trim() != "") { out += l.trim(); }
            else { break; };
        };
    };
    out.replace(":", "")
};

def main() -> long {
    let a = argv();
    if (len(a) < 2) { eprint("usage: keygen PREFIX [BITS]\n"); return 1; };
    let bits = if (len(a) >= 3) { a[2] } else { "2048" };
    // Stream the private key between tools rather than writing a temporary
    // PEM. The argument vector is not interpreted by a shell.
    let pem: [byte] = [];
    match process.capture(process.command("openssl", ["genrsa", bits]), []) {
        process.Captured ok => {
            if (ok.value.status.code != 0) { eprint("keygen: openssl genrsa failed\n"); return 1; };
            pem = ok.value.stdout;
        },
        process.CaptureFailed err => { eprint("keygen: " + err.error.operation + " failed\n"); return 1; }
    };
    let txt = "";
    match process.capture(process.command("openssl", ["rsa", "-noout", "-text"]), pem) {
        process.Captured ok => {
            if (ok.value.status.code != 0) { eprint("keygen: openssl rsa failed\n"); return 1; };
            txt = from_bytes(ok.value.stdout);
        },
        process.CaptureFailed err => { eprint("keygen: " + err.error.operation + " failed\n"); return 1; }
    };
    let lines = split(txt, "\n");
    let n = field(lines, "modulus");
    let d = field(lines, "privateExponent");
    let e = field(lines, "publicExponent");
    if (n.starts_with("00")) { n = n[2:]; };
    if (d.starts_with("00")) { d = d[2:]; };
    let sp = e.index_of(" ");
    if (sp > 0) {
        let dec = e[0:sp] to long;
        if (dec == none) { eprint("keygen: bad public exponent\n"); return 1; };
        let nb = 1;
        while ((dec! >> (8 * nb)) != 0) { nb += 1; };
        e = crypto.hex(crypto.be_bytes(dec!, nb));
    };
    if (len(n) < 512 || len(d) < 512 || len(e) == 0) {
        eprint("keygen: could not parse the RSA key\n"); return 1;
    };
    if (!io.succeeded(fs.write_text(a[1] + ".key", n + "\n" + d + "\n"))
        || !io.succeeded(fs.write_text(a[1] + ".pub", n + "\n" + e + "\n"))) {
        eprint("keygen: cannot write the key files\n"); return 1;
    };
    println("wrote " + a[1] + ".key and " + a[1] + ".pub");
    0
};
let r = main();
exit(r);
