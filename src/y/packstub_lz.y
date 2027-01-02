// YCCPACK2 decoding shared by the Linux and Windows launchers. Keep it
// source-self-contained: ycc can inline this unit without a source checkout.
import std.struct;
import std.zlib;

// Eight decimal digits, then the signature. Never accept a partial length.
def frame_size(tail: [byte]) -> long {
    if len(tail) != 16 || from_bytes(tail[8:]) != "YCCPACK2" { return -1 }
    let n = 0;
    for i in 0..8 {
        let c = tail[i];
        if c < 48 || c > 57 { return -1 }
        n = n * 10 + (c - 48)
    }
    n
}

// Method 3: pack_codec.y's LZ tokens. Bound both types of runs by the
// declared size, including overlapping matches.
def lz_decode(b: [byte], limit: long) -> [byte] {
    let out: [byte] = [];
    let at = 0;
    let n = b.length;
    while at < n {
        let t = b[at];
        at++;
        let ll = t >> 4;
        let mh = t & 15;
        if ll == 15 {
            while true {
                if at >= n { return [] }
                let x = b[at];
                at++;
                ll += x;
                if x != 255 { break }
            }
        }
        if at + ll > n || len(out) + ll > limit { return [] }
        out += b[at:at + ll];
        at += ll;
        if at >= n { return out }
        if at + 2 > n { return [] }
        let moff = struct.le16(b, at);
        at += 2;
        let mlen = mh + 4;
        if mh == 15 {
            while true {
                if at >= n { return [] }
                let x = b[at];
                at++;
                mlen += x;
                if x != 255 { break }
            }
        }
        if !moff || moff > len(out) || len(out) + mlen > limit { return [] }
        for k in 0..mlen { out += out[len(out) - moff] }
    }
    out
}

def decode_body(body: [byte], why: [str]) -> [byte] {
    if len(body) < 5 {
        why[0] = "the payload frame is too short";
        return []
    }
    let method = body[0];
    let raw_len = struct.le32(body, 1);
    let data = body[5:];
    let img: [byte] = [];
    if method == 0 {
        img = data
    } else if method == 1 || method == 2 {
        match zlib.inflate(data, raw_len) {
            { value: raw } => { img = raw; },
            { error: e } => {
                why[0] = "inflate failed: " + e.message;
                return []
            },
        }
    } else if method == 3 {
        img = lz_decode(data, raw_len)
    } else {
        why[0] = "unknown method " + method as str;
        return []
    }
    if len(img) != raw_len {
        why[0] = "decoded " + len(img) as str + " bytes, expected " + raw_len as str;
        return []
    }
    img
}
