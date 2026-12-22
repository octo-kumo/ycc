// Reject nonstandard key, nonce and block lengths without stopping the
// caller or silently using a prefix. Valid AES sizes retain FIPS 197 outputs.
import crypto;

def show(name: str, result: crypto.BytesResult) {
    let ok = result as crypto.Bytes;
    println(name, " ", crypto.hex(ok.value));
};

def reject(result: crypto.BytesResult) {
    let failed = result as crypto.Failure;
    println(failed.error.message);
};

def pad(b: [byte], sz: long) -> [byte] {
    let o: [byte] = [];
    for i in 0..sz { o += b[i % len(b)]; };
    o
};
let k = crypto.unhex("aff1fe38efd51a0f6b90c5f254c2a276a30a10d31d018e480c0e14dc9aa7b6d0");
let n = crypto.unhex("88460834a1d40e78a83c1663");
let aad = crypto.unhex("508bcbbe1de9e129");
let pt = crypto.unhex("23f397f2c68ee01ab359");
let block = crypto.unhex("00112233445566778899aabbccddeeff");
let aes = crypto.unhex("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f");
foreach (sz in [16, 24, 32]) {
    let key = crypto.aes_key(aes[:sz]) as crypto.ExpandedKey;
    show("aes" + (8 * sz) as str, crypto.aes_encrypt(key.value, block));
};
show("chacha", crypto.chacha_seal(k, n, aad, pt));
foreach (sz in [16, 31, 40, 64]) {
    reject(crypto.chacha_seal(pad(k, sz), n, aad, pt));
};
foreach (sz in [0, 4, 8, 13, 16]) {
    reject(crypto.chacha_seal(k, pad(n, sz), aad, pt));
};
foreach (sz in [0, 8, 15, 20, 31, 33, 64]) {
    let failed = crypto.aes_key(pad(k, sz)) as crypto.Failure;
    println(failed.error.message);
};
reject(crypto.gcm_seal(pad(k, 15), n, aad, pt));
reject(crypto.chacha20(pad(k, 40), 1, n, pt));
reject(crypto.chacha20(k, 1, n[:8], []));
reject(crypto.poly1305(k[:31], pt));
let expanded = crypto.aes_key(aes) as crypto.ExpandedKey;
reject(crypto.aes_encrypt(expanded.value, block[:15]));
reject(crypto.chacha_open(k, n, aad, []));
reject(crypto.gcm_open(k, n, aad, pt));
