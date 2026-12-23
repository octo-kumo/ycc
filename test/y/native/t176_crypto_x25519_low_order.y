// X25519 with a peer whose point is of low order (RFC 7748 6.1) gave an
// all-zero shared secret and said nothing; RFC 8446 7.4.2 requires the
// handshake to abort, since a key exchange that lands on zero decides
// nothing and everything sent under it is read by whoever offered the
// point. Seven such u-coordinates in one process, plus the
// lengths the function takes (a longer point would be used truncated)
// and RFC 7748's own key exchange, which must still agree.
import crypto;
import struct;
def show(what: str, b: [byte]) { println(what, " ", struct.hex(b)); };
def u(s: str) -> [byte] { struct.unhex(s) };
// the low-order points of RFC 7748 6.1, little-endian, as 32-byte hex:
// 0, 1, two more, then p-1, p and p+1 for p = 2^255 - 19
let low = ["0000000000000000000000000000000000000000000000000000000000000000",
           "0100000000000000000000000000000000000000000000000000000000000000",
           "e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800",
           "5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157",
           "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
           "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
           "eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f"];
let alice = u("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a");
let bob = u("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb");
// RFC 7748 6.1: the two public keys and the one secret both sides reach
let alice_key = (if let { value: _v } = (crypto.x25519_base(alice)) { some(_v) } else { none })!;
let bob_key = (if let { value: _v } = (crypto.x25519_base(bob)) { some(_v) } else { none })!;
show("alice_public", alice_key);
show("bob_public", bob_key);
let shared = (if let { value: _v } = (crypto.x25519(alice, bob_key)) { some(_v) } else { none })!;
let other = (if let { value: _v } = (crypto.x25519(bob, alice_key)) { some(_v) } else { none })!;
show("shared", shared);
show("shared_back", other);
def reject(what: str, result: Result<[byte], crypto.Error>) {
    match result {
        { value: b } => show("unexpected shared secret", b),
        { error: f } => println(what, ": ", f.message)
    };
};
foreach (pt in low) {
    reject("u = " + pt[0:8], crypto.x25519(alice, u(pt)));
};
reject("31-byte scalar", crypto.x25519(alice[0:31], bob_key));
reject("33-byte point", crypto.x25519(alice, bob_key + [0]));