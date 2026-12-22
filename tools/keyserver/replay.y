// tools/keyserver/replay.y -- a red-team probe: send a hello with a nonce the
// server has already accepted and print its reply. Used to check that the
// nonce store survives a server restart.
import net;
import io;
import crypto;
import proto;

def main() -> long {
    let a = argv();
    if (len(a) < 7) {
        eprint("usage: replay HOST PORT RELEASE USER HASHHEX NONCEHEX\n");
        return 1;
    };
    let port = (a[2] to long)!;
    let nonce = crypto.unhex(a[6]);
    let hash = crypto.unhex(a[5]);
    let random = crypto.random_bytes(32);
    if let crypto.Failure err = random { eprint(err.error.message + "\n"); return 2; };
    let entropy = random as crypto.Bytes;
    let hello: [byte] = [];
    hello = proto.put_str(hello, a[3]);
    hello = proto.put_str(hello, a[4]);
    hello = proto.put_bytes(hello, entropy.value);
    hello = proto.put_bytes(hello, nonce);
    hello = proto.put_bytes(hello, hash);
    hello = proto.put_blob(hello, []);
    hello = proto.put_blob(hello, []);
    hello = proto.put_blob(hello, []);
    let result = net.connect(a[1], port, 20);
    if let io.Err _ = result { return 2; };
    let c = result as net.Connected;
    if (!proto.send_msg(c.value, hello)) { net.close(c.value); return 3; };
    let r = proto.recv_msg(c.value);
    net.close(c.value);
    if (r == none) { println("NO REPLY\n"); return 4; };
    println(from_bytes(r!) + "\n");
    0
};
let r = main();
exit(r);
