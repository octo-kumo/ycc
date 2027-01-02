// An array of longs that grew must still be one the collector skips: the values
// in zlib's CRC-32 table are addresses in wasm's 4 GiB, and kept most large
// blocks alive, so every saved image took more memory.
import memstat
import std.zlib

def pack(n: long) -> long {
    let d: [byte] = []
    for i in 0..n { d += ((i * 7919 + (i >> 5)) & 127) as byte }
    len(zlib.compress(d))
}

let total = 0
for k in 0..7 { total += pack(3000000) }
println(total > 0, " ", memstat.live() < 167772160)
