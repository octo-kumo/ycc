// Reject nonstandard key, nonce and block lengths without stopping the
// caller or silently using a prefix. Valid AES sizes retain FIPS 197 outputs.
import crypto;
import struct;


def show(name: str, result: Result<[byte], crypto.Error>) {
    println(name, " ", struct.hex((if let { value: _v } = (result) { some(_v) } else { none })!));
};

def reject(result: Result<[byte], crypto.Error>) {
    println((if let { error: _e } = (result) { some(_e) } else { none })!.message);
};

def pad(b: [byte], sz: long) -> [byte] {
    let o: [byte] = [];
    for i in 0..sz { o += b[i % len(b)]; };
    o
};
let k = struct.unhex("aff1fe38efd51a0f6b90c5f254c2a276a30a10d31d018e480c0e14dc9aa7b6d0");
let n = struct.unhex("88460834a1d40e78a83c1663");
let aad = struct.unhex("508bcbbe1de9e129");
let pt = struct.unhex("23f397f2c68ee01ab359");
let block = struct.unhex("00112233445566778899aabbccddeeff");
let aes = struct.unhex("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f");
foreach (sz in [16, 24, 32]) {
    let key = (if let { value: _v } = (crypto.aes_key(aes[:sz])) { some(_v) } else { none })!;
    show("aes" + (8 * sz) as str, crypto.aes_encrypt(key, block));
};
show("chacha", crypto.chacha_seal(k, n, aad, pt));
foreach (sz in [16, 31, 40, 64]) {
    reject(crypto.chacha_seal(pad(k, sz), n, aad, pt));
};
foreach (sz in [0, 4, 8, 13, 16]) {
    reject(crypto.chacha_seal(k, pad(n, sz), aad, pt));
};
foreach (sz in [0, 8, 15, 20, 31, 33, 64]) {
    println((if let { error: _e } = (crypto.aes_key(pad(k, sz))) { some(_e) } else { none })!.message);
};
reject(crypto.gcm_seal(pad(k, 15), n, aad, pt));
reject(crypto.chacha20(pad(k, 40), 1, n, pt));
reject(crypto.chacha20(k, 1, n[:8], []));
reject(crypto.poly1305(k[:31], pt));
let expanded = (if let { value: _v } = (crypto.aes_key(aes)) { some(_v) } else { none })!;
reject(crypto.aes_encrypt(expanded, block[:15]));
reject(crypto.chacha_open(k, n, aad, []));
reject(crypto.gcm_open(k, n, aad, pt));
