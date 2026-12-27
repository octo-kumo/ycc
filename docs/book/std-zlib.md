# std.zlib — Compress and inflate

Choose the outer format before choosing an operation. Raw DEFLATE, zlib streams and gzip files use related compression but different framing. A receiver expecting one cannot simply assume another.

## Round-trip a zlib stream

```y,runnable
import std.zlib;
let data = b"red red red red"
let compressed = zlib.compress(data)
match zlib.decompress(compressed, 1024) {
    { value: plain } => println(plain == data),
    { error: e } => println(e.message)
}
```

```output
true
```

The equality test compares bytes. For very short inputs the wrapper can cost more than compression saves. The optional encoder effort is a work setting, not a guaranteed percentage reduction.

## Bound the expanded size

```y,runnable
import std.zlib;
let bytes = zlib.gzip(b"12345")
if let { error: e } = zlib.gunzip(bytes, 4) {
    println(e.message)
}
```

```output
invalid fixed Huffman block
```

Five bytes will not fit a four-byte output budget. The current decoder reports the block where it stopped, not a separate limit error. The data itself came from the matching encoder. Try `gunzip(bytes, 5)` with the same data and the error branch will be skipped. Set the limit from what the application can accept, not from the compressed length. Keep the error message for diagnostics; invalid frames can also fail.

## Recognize a framing error

```y,runnable
import std.zlib;
let archive = zlib.gzip(b"message")
if let { error: e } = zlib.decompress(archive, 100) {
    println(e.message)
}
```

```output
invalid zlib header
```

The budget is ample. The problem is the wrapper. Replace `decompress` with `gunzip`. Now the error branch is skipped. To inspect the text, match `{ value: bytes }` and print `from_bytes(bytes)`.

## Select raw DEFLATE

```y,runnable
import std.zlib;
let stream = zlib.deflate(b"table")
if let { value: data } = zlib.inflate(stream, 32) {
    println(from_bytes(data))
}
```

```output
table
```

Use this pair only when the surrounding format supplies the necessary framing. `stored` builds uncompressed DEFLATE blocks. Do not confuse them with the original unframed bytes.

## Recognize a stored block

```y,runnable
import std.zlib;
let original = b"AB"
let frame = zlib.stored(original)
println(frame == original)
if let { value: decoded } = zlib.inflate(frame, 2) {
    println(decoded == original)
}
```

```output
false
true
```

A stored block adds framing without searching for repeated data. It is still a DEFLATE stream, so decoding is necessary. Here the decoded data fits **exactly** at the limit.

## Continue a checksum

```y,runnable
import std.zlib;
let first = zlib.crc32(b"ab")
let continued = zlib.crc32(b"cd", first)
println(continued == zlib.crc32(b"abcd"))
```

```output
true
```

The earlier checksum is the second argument. `adler32` also supports continuation, with its own starting value. Use the checksum specified by the format to check for accidental changes.

## Start with an empty chunk

```y,runnable
import std.zlib;
let start = zlib.adler32(b"")
println(start)
println(zlib.adler32(b"A", start) == zlib.adler32(b"A"))
```

```output
1
true
```

An empty chunk contains no input, but the starting Adler-32 checksum is **one**, not zero. When processing chunks, use the default for the first chunk and carry the returned value into each later call. Do not start over for each read.
