// tools/remote/replay.y -- a red-team probe for the remote executor's nonce
// store. `save` sends one request and writes its exact bytes; `send` resends
// them, so a server restarted with the same NONCEFILE must refuse it.
import net;
import fs;
import io;
import crypto;
import proto from "../keyserver/proto.y";
import store from "../keyserver/store.y";

def send(host: str, port: long, r: [byte]) -> [byte]? {
    let result = net.connect(host, port);
    if let io.Err _ = result { return none; };
    let c = result as net.Connected;
    if (!proto.send_msg(c.value, r)) { net.close(c.value); return none; };
    let reply = proto.recv_msg(c.value);
    net.close(c.value);
    reply
};

def main() -> long {
    let a = argv();
    if (len(a) < 4) {
        eprint("usage: replay save HOST PORT TOKENFILE FILE   (or: replay send HOST PORT FILE)\n");
        return 1;
    };
    let port = a[3] to long;
    if (port == none) { eprint("bad port\n"); return 1; };
    if (a[1] == "save") {
        if (len(a) < 6) { eprint("usage: replay save HOST PORT TOKENFILE FILE\n"); return 1; };
        let tk = store.load_tokens(a[4]);
        if (!tk.ok) { eprint(tk.err + "\n"); return 1; };
        let body: [byte] = [];
        body += proto.be32(1);
        body = proto.put_str(body, "replay-probe");
        let random = crypto.random_bytes(16);
        if let crypto.Failure err = random { eprint(err.error.message + "\n"); return 1; };
        let nonce = random as crypto.Bytes;
        let mac = crypto.hmac(crypto.hash_sha256(), tk.tokens[0], body);
        let req: [byte] = [];
        req += nonce.value;
        req += mac;
        req += body;
        let r = send(a[2], port!, req);
        if (r == none) { eprint("send failed\n"); return 1; };
        if (!io.succeeded(fs.write(a[5], req))) { eprint("cannot save the request\n"); return 1; };
        println("saved\n");
        0
    } else if (a[1] == "send") {
        if (len(a) < 5) { eprint("usage: replay send HOST PORT FILE\n"); return 1; };
        let b = io.bytes_option(fs.read(a[4]));
        if (b == none) { eprint("cannot read the request\n"); return 1; };
        let r = send(a[2], port!, b!);
        if (r == none) { eprint("no reply\n"); return 1; };
        let resp = r!;
        println(from_bytes(resp[8:]));
        0
    } else {
        eprint("replay: mode must be save or send\n");
        1
    }
};

let r = main();
exit(r);
