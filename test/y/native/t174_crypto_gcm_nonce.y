// For GCM this module implements only 96-bit nonces. A longer nonce
// must never be truncated: that would silently reuse its first 12 bytes.
import crypto;
import struct;
let head = struct.unhex("73329c9e62626c327ad7a008");
def nonce_of(n: long) -> [byte] {
    let b: [byte] = [];
    for i in 0..n { b += head[i % 12]; };
    b
};
let key = struct.unhex("15e3db6cf395c3025e3d1c4b2cbb77fd");
let plain = struct.unhex("5decba59cc58c88af346d1186b5a0cf1");
let sealed = (if let { value: _v } = (crypto.gcm_seal(key, head, bytes(""), plain)) { some(_v) } else { none })!;
println(struct.hex(sealed)[0:32], "...");
foreach (n in [4, 17, 32, 60]) {
    let failed = (if let { error: _e } = (crypto.gcm_seal(key, nonce_of(n), bytes(""), plain)) { some(_e) } else { none })!;
    println(failed.message);
};
let failed = (if let { error: _e } = (crypto.gcm_open(key, head + [0], bytes(""), sealed)) { some(_e) } else { none })!;
println(failed.message);
let recovered = (if let { value: _v } = (crypto.gcm_open(key, head, bytes(""), sealed)) { some(_v) } else { none })!;
println(struct.hex(recovered));
