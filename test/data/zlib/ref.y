// ./ycc run test/data/zlib/ref.y -- [FIXTURE]
// Independently decode the streams and compute t412's decoder/checksum lines.
import std.fs;
import std.struct;
import codec;

def reference(fixture: str) -> Result<void, str> {
    let { value: blob } = fs.read(fixture) else { fail "cannot read " + fixture; };
    let ins = codec.inputs();
    println("decode");
    let p = 0;
    while (p < blob.length) {
        let nl = blob[p];
        let name_end = p + 1 + nl;
        if (name_end + 5 > blob.length) { fail "truncated record header at " + p as str; };
        let name = from_bytes(blob[p + 1:name_end]);
        let kind = blob[name_end];
        let n = struct.get_u32le(blob, name_end + 1);
        let stream_end = name_end + 5 + n;
        if (stream_end > blob.length) { fail "truncated stream for " + name; };
        if (kind > 2) { fail "unknown wrapper kind " + kind as str + " for " + name; };
        let sep = name.index_of("_");
        if (sep < 1) { fail "bad record name: " + name; };
        let which = (name[1:sep] to long);
        if (which == none || which! < 0 || which! >= ins.length) { fail "unknown input index in " + name; };
        let stream = blob[name_end + 5:stream_end];
        let want = ins[which!];
        let out = try codec.decode(stream, kind, len(want));
        println(name, " ", kind, " ", n, " ", out == want, " ", len(out), " ", codec.crc(out));
        p = stream_end;
    }
}

let args = argv();
if len(args) > 2 { eprintln("usage: ref.y [FIXTURE]"); exit(2); }
if let { error: e } = reference(len(args) == 2 ? args[1] : "test/data/zlib/fixtures.bin") {
    eprintln("zlib ref: ", e);
    exit(1);
}
