// tools/remote/client.y -- sends an authenticated argv/stdin to the executor.
import net;
import io;
import fs;
import crypto;
import proto from "../keyserver/proto.y";
import store from "../keyserver/store.y";

let MAX_IN = 61440;

def main() -> long {
    let a = argv();
    if (len(a) < 4) { eprint("usage: client HOST PORT TOKENFILE [args...]\n"); return 1; };
    let host = a[1];
    let port = a[2] to long;
    if (port == none) { eprint("bad port\n"); return 1; };
    let tk = store.load_tokens(a[3]);
    if (!tk.ok) { eprint("remote: " + tk.err + "\n"); return 1; };
    let token = tk.tokens[0];
    let input: [byte] = [];
    match io.read_all(fs.stdin(), MAX_IN) {
        io.Bytes data => { input = data.value; },
        io.Err err => {
            if (err.error.code == io.LIMIT) { eprint("remote: stdin too large\n"); }
            else { eprint("remote: cannot read stdin\n"); };
            return 1;
        }
    };
    let args: [str] = [];
    let i = 4;
    while (i < len(a)) { args += a[i]; i += 1; };
    let body: [byte] = [];
    body += proto.be32(len(args));
    foreach (x in args) { body = proto.put_str(body, x); };
    body += input;
    let random = crypto.random_bytes(16);
    if let crypto.Failure err = random { eprint(err.error.message + "\n"); return 1; };
    let nonce = random as crypto.Bytes;
    let mac = crypto.hmac(crypto.hash_sha256(), token, body);
    let req: [byte] = [];
    req += nonce.value;
    req += mac;
    req += body;
    let result = net.connect(host, port!);
    if let io.Err err = result { eprint(err.error.operation + ": " + err.error.code as str + "\n"); return 1; };
    let c = result as net.Connected;
    if (!proto.send_msg(c.value, req)) { net.close(c.value); eprint("send failed\n"); return 1; };
    let resp = proto.recv_msg(c.value);
    net.close(c.value);
    if (resp == none || len(resp!) < 8) { eprint("bad reply\n"); return 1; };
    let r = resp!;
    let code = proto.u32(r, 0);
    let flags = proto.u32(r, 4);
    let out = from_bytes(r[8:]);
    if (len(out) > 0) { println(out); };
    if ((flags & 1) != 0) { eprint("remote: output truncated\n"); };
    return code;
};

let r = main();
exit(r);
