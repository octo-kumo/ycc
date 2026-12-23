// std/zlib.y: the decoder against streams Python's zlib produced (every
// strategy it has, raw deflate and gzip too), the checksums against known
// values, the encoder's output round-tripping and never beating `stored`'s
// size the wrong way, and corrupt streams answering none. The expected output
// comes from t412_zlib.ref.py, which builds the same inputs independently and
// checks with Python's own zlib that each corrupt stream is refused there too.
import fs;
import io;
import zlib;
import struct;


let state = 12345;
def rnd(m: long) -> long {
    state = (state * 1103515245 + 12345) & 2147483647;
    (state >> 8) % m
};
def rbyte() -> byte {
    state = (state * 1103515245 + 12345) & 2147483647;
    (state >> 16) as byte
};
def rand_bytes(n: long) -> [byte] {
    let b: [byte] = [];
    let i = 0;
    while (i < n) { b += rbyte(); i = i + 1; };
    b
};
def repeat(blk: [byte], times: long) -> [byte] {
    let b: [byte] = [];
    let t = 0;
    while (t < times) { b += blk; t = t + 1; };
    b
};
def inputs() -> [[byte]] {
    let all: [[byte]] = [];
    let empty: [byte] = [];
    all += empty;
    all += bytes("a");
    let aa: [byte] = [];
    let i = 0;
    while (i < 100000) { aa += 97; i = i + 1; };
    all += aa;
    all += rand_bytes(2500);
    let words = ["the", "quick", "brown", "fox", "jumps", "over", "lazy", "dog", "zlib", "deflate", "stream", "huffman"];
    let t = "";
    while (t.length < 9000) {
        t = t + words[rnd(12)] + " ";
    };
    all += bytes(t[0:9000]);
    let st: [byte] = [];
    i = 0;
    while (i < 2000) {
        let v = i * 3 + rnd(4);
        st += v as byte;
        st += ((v >> 8) & 255) as byte;
        st += ((v >> 16) & 255) as byte;
        st += ((v >> 24) & 255) as byte;
        i = i + 1;
    };
    all += st;
    all += repeat(rand_bytes(2000), 3);
    let seq: [byte] = [];
    i = 0;
    while (i < 256) { seq += i as byte; i = i + 1; };
    all += repeat(seq, 12);
    all
};

def le32(b: [byte], p: long) -> long {
    b[p] | (b[p + 1] << 8) | (b[p + 2] << 16) | (b[p + 3] << 24)
};

let ins = inputs();
let blob = (if let { value: _v } = (fs.read("test/data/zlib/fixtures.bin")) { some(_v) } else { none })!;

println("decode");
let p = 0;
while (p < blob.length) {
    let nl = blob[p];
    let name = from_bytes(blob[p + 1:p + 1 + nl]);
    let kind = blob[p + 1 + nl];
    let n = le32(blob, p + 2 + nl);
    let stream = blob[p + 6 + nl:p + 6 + nl + n];
    p = p + 6 + nl + n;
    let which = (name[1:name.index_of("_")] to long)!;
    let out = if (kind == 0) { (if let { value: _v } = (zlib.decompress(stream)) { some(_v) } else { none }) } else if (kind == 1) { (if let { value: _v } = (zlib.inflate(stream)) { some(_v) } else { none }) } else { (if let { value: _v } = (zlib.gunzip(stream)) { some(_v) } else { none }) };
    if (out == none) {
        println(name, " ", kind, " ", n, " none");
    } else {
        println(name, " ", kind, " ", n, " ", out! == ins[which], " ", out!.length, " ", zlib.crc32(out!));
    };
};

println("checksums");
let none0: [byte] = [];
println(zlib.crc32(bytes("123456789")), " ", zlib.crc32(none0), " ", zlib.adler32(bytes("Wikipedia")), " ", zlib.adler32(none0));
let msg = bytes("The quick brown fox jumps over the lazy dog");
println(zlib.crc32(msg), " ", zlib.adler32(msg));
println(zlib.crc32(msg[20:], zlib.crc32(msg[0:20])) == zlib.crc32(msg), " ", zlib.adler32(msg[20:], zlib.adler32(msg[0:20])) == zlib.adler32(msg));
let ff: [byte] = [255];
println(zlib.adler32(repeat(ff, 70000)), " ", zlib.crc32(repeat(ff, 70000)));

println("corrupt");
let hdr: [byte] = [31, 139];
let b7: [byte] = [7];
let b3: [byte] = [1, 5, 0, 250, 255];
let empty: [byte] = [];
let text = ins[4];
let good = zlib.compress(text);
let gz = zlib.gzip(text);
let rawd = zlib.deflate(text);
println((if let { value: _v } = (zlib.decompress(good)) { some(_v) } else { none }) != none, " ", (if let { value: _v } = (zlib.inflate(rawd)) { some(_v) } else { none }) != none, " ", (if let { value: _v } = (zlib.gunzip(gz)) { some(_v) } else { none }) != none);
println((if let { value: _v } = (zlib.decompress(good[0:good.length / 2])) { some(_v) } else { none }), " ", (if let { value: _v } = (zlib.inflate(rawd[0:rawd.length / 2])) { some(_v) } else { none }) == none);
let bad = repeat(good, 1);
bad[bad.length - 1] = (bad[bad.length - 1] ^ 1) as byte;
println((if let { value: _v } = (zlib.decompress(bad)) { some(_v) } else { none }));
bad = repeat(good, 1);
bad[0] = 121;
println((if let { value: _v } = (zlib.decompress(bad)) { some(_v) } else { none }));
bad = repeat(good, 1);
bad[1] = (bad[1] | 32) as byte;
println((if let { value: _v } = (zlib.decompress(bad)) { some(_v) } else { none }));
bad = repeat(gz, 1);
bad[bad.length - 6] = (bad[bad.length - 6] ^ 1) as byte;
println((if let { value: _v } = (zlib.gunzip(bad)) { some(_v) } else { none }));
println((if let { value: _v } = (zlib.gunzip(good)) { some(_v) } else { none }), " ", (if let { value: _v } = (zlib.decompress(gz)) { some(_v) } else { none }), " ", (if let { value: _v } = (zlib.decompress(empty)) { some(_v) } else { none }), " ", (if let { value: _v } = (zlib.gunzip(hdr)) { some(_v) } else { none }));
println((if let { value: _v } = (zlib.decompress(good, text.length - 1)) { some(_v) } else { none }), " ", (if let { value: _v } = (zlib.decompress(good, text.length)) { some(_v) } else { none }) != none, " ", (if let { value: _v } = (zlib.inflate(zlib.deflate(ins[2]), 99999)) { some(_v) } else { none }), " ", (if let { value: _v } = (zlib.inflate(zlib.deflate(ins[2]), 100000)) { some(_v) } else { none }) != none);
println((if let { value: _v } = (zlib.inflate(b7)) { some(_v) } else { none }), " ", (if let { value: _v } = (zlib.inflate(empty)) { some(_v) } else { none }), " ", (if let { value: _v } = (zlib.inflate(b3)) { some(_v) } else { none }));

println("encode");
println(struct.hex(zlib.deflate(bytes("hello"))));
println(struct.hex(zlib.stored(bytes("hello"))), " ", struct.hex(zlib.stored(none0)));
foreach (k in [0, 1, 2, 3, 4, 5, 6, 7]) {
    let x = ins[k];
    let z = zlib.compress(x);
    let back = (if let { value: _v } = (zlib.decompress(z)) { some(_v) } else { none });
    let g = (if let { value: _v } = (zlib.gunzip(zlib.gzip(x))) { some(_v) } else { none });
    let r1 = (if let { value: _v } = (zlib.inflate(zlib.deflate(x, 1))) { some(_v) } else { none });
    let r64 = (if let { value: _v } = (zlib.inflate(zlib.deflate(x, 64))) { some(_v) } else { none });
    let st = (if let { value: _v } = (zlib.inflate(zlib.stored(x))) { some(_v) } else { none });
    println(k, " ", back! == x, " ", g! == x, " ", r1! == x, " ", r64! == x, " ", st! == x, " ", z.length <= zlib.stored(x).length + 6,
        " ", zlib.deflate(x, 64).length <= zlib.deflate(x, 1).length);
};
println(zlib.compress(ins[2]).length < 700, " ", zlib.compress(ins[4]).length < ins[4].length / 2, " ", zlib.compress(ins[3]).length <= 2500 + 11 + 6);
