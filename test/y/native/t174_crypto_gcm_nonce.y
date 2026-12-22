// For GCM this module implements only 96-bit nonces. A longer nonce
// must never be truncated: that would silently reuse its first 12 bytes.
import crypto;
let head = crypto.unhex("73329c9e62626c327ad7a008");
def nonce_of(n: long) -> [byte] {
    let b: [byte] = [];
    for i in 0..n { b += head[i % 12]; };
    b
};
let key = crypto.unhex("15e3db6cf395c3025e3d1c4b2cbb77fd");
let plain = crypto.unhex("5decba59cc58c88af346d1186b5a0cf1");
let sealed = crypto.gcm_seal(key, head, bytes(""), plain) as crypto.Bytes;
println(crypto.hex(sealed.value)[0:32], "...");
foreach (n in [4, 17, 32, 60]) {
    let failed = crypto.gcm_seal(key, nonce_of(n), bytes(""), plain) as crypto.Failure;
    println(failed.error.message);
};
let failed = crypto.gcm_open(key, head + [0], bytes(""), sealed.value) as crypto.Failure;
println(failed.error.message);
let recovered = crypto.gcm_open(key, head, bytes(""), sealed.value) as crypto.Bytes;
println(crypto.hex(recovered.value));
