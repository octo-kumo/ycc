// Trust the certificate in argv[2], ask for ALPN http/1.1 and read a
// response from openssl s_server -www in chunks smaller than one record.
import tls;
import io;
import fs;

let port = (argv()[1] to long)!;
let pem = fs.read_text(argv()[2]) as io.Text;
let host = argv()[3];
let result = tls.connect(host, port, { anchors: pem.value, alpn: "http/1.1", timeout: 10 });
if let io.Err err = result {
    println("ERROR ", err.error.operation);
} else {
    let ok = result as tls.Connected;
    let c = ok.value;
    let src = tls.reader(c);
    let sent = io.write_all(tls.writer(c), bytes("GET / HTTP/1.0\r\n\r\n"));
    let buf: [byte] = [0; 67];
    let total = 0;
    let first = "";
    if (io.succeeded(sent)) {
        while (true) {
            let n = src.read(buf, 1, 65);
            if (n <= 0) { break; };
            if (first.index_of("\r\n") < 0) { first += from_bytes(buf[1:n + 1]); };
            total += n;
        };
    };
    let closed = tls.close(c);
    let problem = tls.failure(c);
    if (problem == none) { problem = closed; };
    let why = if (problem != none) { problem!.operation } else { "" };
    println("suite ", c.suite, " alpn [", c.alpn, "] matched ", c.alpn_matched, " ", first.split("\r\n")[0], " ", total > 100, " err [", why, "]");
};
