// Fixture inputs and a separate codec: use the host's zlib, never std.zlib.
// Linux x86-64, libz.so.1. All buffers are bounded by the known test inputs.
import dl from "../../../src/y/std/ui/ui_dl.y";
import std.struct;

export { inputs, encode, decode, crc };

def inputs() -> [[byte]] {
    let state = 12345;
    let next = () => {
        state = (state * 1103515245 + 12345) & 2147483647;
        state
    };
    let noise: [byte] = [];
    for _ in 0..2500 { noise += (next() >> 16) as byte; }
    let words = ["the", "quick", "brown", "fox", "jumps", "over", "lazy", "dog", "zlib", "deflate", "stream", "huffman"];
    let text: [byte] = [];
    while len(text) < 9000 {
        text += bytes(words[(next() >> 8) % len(words)]);
        text += 32;
    }
    let rows: [byte] = [];
    for i in 0..2000 { rows += struct.u32le(i * 3 + (next() >> 8) % 4); }
    let block: [byte] = [];
    for _ in 0..2000 { block += (next() >> 16) as byte; }
    let seq: [byte] = [];
    for i in 0..3072 { seq += i as byte; }
    return [bytes(""), bytes("a"), bytes("a".repeat(100000)), noise, text[:9000], rows, block + block + block, seq]
}

def symbol(name: str) -> long {
    let f = dl.sym("libz.so.1", name);
    if f == 0 { eprintln("cannot load libz.so.1: ", name); exit(1); }
    f
}

// z_stream on LP64 is 112 bytes. The first six words are next_in, avail_in,
// total_in, next_out, avail_out and total_out. Both avail fields are u32.
// The library checks the struct size in its init functions.
def transform(data: [byte], kind: long, cap: long, level: long, strategy: long) -> Result<[byte], str> {
    let compress = level >= 0;
    let bits = [15, -15, 31][kind];
    let z: [long; 14] = [0; 14];
    let p = ptr_addr(&z[0]);
    let version = dl.call0(symbol("zlibVersion"));
    let step = symbol(compress ? "deflate" : "inflate");
    let finish = symbol(compress ? "deflateEnd" : "inflateEnd");
    let rc = 0;
    if compress {
        let args = [p, level, 8, bits, 9, strategy, version, 112];
        rc = dl.call(symbol("deflateInit2_"), &args[0], 8);
    } else {
        rc = dl.call4(symbol("inflateInit2_"), p, bits, version, 112);
    }
    if rc != 0 { fail "zlib init: " + (rc as i32) as str; }
    defer dl.call1(finish, p);
    let output = struct.zeros(cap);
    z[0] = ptr_addr(data.ptr);
    z[1] = len(data);
    z[3] = ptr_addr(output.ptr);
    z[4] = cap;
    if compress && len(data) != 0 {
        rc = dl.call2(step, p, 0); // Z_NO_FLUSH
        if rc != 0 { fail "deflate: " + (rc as i32) as str; }
    }
    rc = dl.call2(step, p, 4); // Z_FINISH
    if rc != 1 || z[2] != len(data) { fail "incomplete zlib stream: " + (rc as i32) as str; }
    { value: output[:z[5]] }
}

def encode(data: [byte], kind: long, level: long, strategy: long) -> Result<[byte], str> {
    let cap = dl.call1(symbol("compressBound"), len(data)) + 32;
    transform(data, kind, cap, level, strategy)
}

def decode(stream: [byte], kind: long, size: long) -> Result<[byte], str> {
    transform(stream, kind, size + 1, -1, 0)
}

def crc(data: [byte]) -> long {
    dl.call3(symbol("crc32"), 0, ptr_addr(data.ptr), len(data))
}
