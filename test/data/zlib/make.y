// ./ycc run test/data/zlib/make.y -- [DESTINATION]
// Record: u8 name length, name, u8 wrapper (0 zlib, 1 raw, 2 gzip), u32 LE length, bytes.
import std.fs;
import std.struct;
import codec;

type ZCase = { name: str, kind: long, level: long, strategy: long };

// The variants in the order fixtures.bin records them. Stored and
// Huffman-only streams of the 100000-byte input would only repeat its size.
def variants(len: long) -> [ZCase] {
    let big = len > 10000;
    let out: [ZCase] = [];
    if (!big) { out += { name: "z0", kind: 0, level: 0, strategy: 0 }; };
    out += { name: "z1", kind: 0, level: 1, strategy: 0 };
    out += { name: "z6", kind: 0, level: 6, strategy: 0 };
    out += { name: "z9", kind: 0, level: 9, strategy: 0 };
    out += { name: "fixed", kind: 0, level: 9, strategy: 4 };
    if (!big) { out += { name: "huff", kind: 0, level: 9, strategy: 2 }; };
    out += { name: "rle", kind: 0, level: 9, strategy: 3 };
    out += { name: "raw", kind: 1, level: 6, strategy: 0 };
    out += { name: "gz", kind: 2, level: 6, strategy: 0 };
    out
};

def generate(dest: str) -> Result<void, str> {
    let buf: [byte] = [];
    for i, data in codec.inputs() {
        for c in variants(len(data)) {
            let compressed = try codec.encode(data, c.kind, c.level, c.strategy);
            let name = bytes(f"i{i}_{c.name}");
            buf += len(name) as byte;
            buf += name;
            buf += c.kind as byte;
            buf += struct.u32le(len(compressed));
            buf += compressed;
        }
    }
    if let { error: e } = fs.write(dest, buf) { fail dest + f": {e.operation} ({e.code})"; }
    println(len(buf));
}

let args = argv();
if len(args) > 2 { eprintln("usage: make.y [DESTINATION]"); exit(2); }
if let { error: e } = generate(len(args) == 2 ? args[1] : "test/data/zlib/fixtures.bin") {
    eprintln("zlib make: ", e);
    exit(1);
}
