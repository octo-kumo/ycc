# std.struct — Encode binary data

A two-byte integer on disk is not self-describing. The reader and writer must agree on the width, signedness and byte order. `std.struct` keeps those decisions visible in the function names.

## Write a number

```y,runnable
import std.struct;
let data = struct.u16be(0x1234)
println(data[0] as long)
```

```output
18
```

The first byte is 18, hexadecimal `12`. Big-endian puts the most significant byte first. Change `be` to `le`: the first byte becomes 52. Width is fixed; validate the range before writing if truncation would lose data.

## Change the order, not the number

```y,runnable
import std.struct;
let bytes = struct.u16le(0x1234)
println(struct.hex(bytes))
println(struct.get_u16le(bytes, 0))
println(struct.get_u16be(bytes, 0))
```

```output
3412
4660
13330
```

The stored bytes are `34` then `12` in hexadecimal. A little-endian reader treats the second as the high part: `0x1234`. A big-endian reader treats the first as the high part: `0x3412`. Both answers are in range. A bounds check cannot detect a disagreement about byte order.

## Read at an offset

```y,runnable
import std.struct;
let packet = b"Y\x01\x02"
if packet.length >= 3 {
    println(struct.get_u16be(packet, 1))
}
```

```output
258
```

Skip the one-byte tag and read two bytes for 258. Check the whole span **before** the call. An undersized buffer can trap. A clamped slice alone does not establish that enough bytes were present.

## Read the same bits two ways

```y,runnable
import std.struct;
let data = b"\xff\xfe"
println(struct.get_u16be(data, 0))
println(struct.get_i16be(data, 0))
```

```output
65534
-2
```

Both calls use the same byte order. Only the signedness changed. The operation names follow a pattern: `get_` reads a buffer, `u` or `i` selects the interpretation, the number gives the width in **bits**, and `le` or `be` gives the order of multiple bytes. One byte needs no endian suffix. For a 64-bit field the result is still a Y `long`; to use the high bit as part of a positive unsigned value, convert that bit pattern to `u64`.

## Keep all 64 bits

```y,runnable
import std.struct;
let data = struct.u64le(-1)
let bits = struct.get_u64le(data, 0)
println(bits)
println(bits as u64)
```

```output
-1
18446744073709551615
```

All eight bytes are `ff`. Printing a `long` interprets that pattern as -1. The cast changes the interpretation, not the bytes. In particular, the `u` in the name of a 64-bit reader does not change its return type.

## Pick the matching pair

Read across a row to match an encoder to its reader. For example, a signed four-byte field with the least significant byte first uses `i32le` to write and `get_i32le` to read. The short names in the last column are aliases for the unsigned readers.

| Bytes | Order | Unsigned pair | Signed pair | Alias |
|---|---|---|---|---|
| 1 | either | `u8` / `get_u8` | `i8` / `get_i8` | — |
| 2 | little | `u16le` / `get_u16le` | `i16le` / `get_i16le` | `le16` |
| 2 | big | `u16be` / `get_u16be` | `i16be` / `get_i16be` | `be16` |
| 4 | little | `u32le` / `get_u32le` | `i32le` / `get_i32le` | `le32` |
| 4 | big | `u32be` / `get_u32be` | `i32be` / `get_i32be` | `be32` |
| 8 | little | `u64le` / `get_u64le` | `i64le` / `get_i64le` | `le64` |
| 8 | big | `u64be` / `get_u64be` | `i64be` / `get_i64be` | `be64` |

## Describe a layout once

```y,runnable
import std.struct;
let format = "u32be,i16le"
let data = struct.pack(format, [42, -2])
println(struct.unpack(format, data))
```

```output
[42, -2]
```

This header has six bytes. The second field is signed, so the value comes back as -2. A round trip checks consistency; also test a known byte sequence to catch a reader and writer making the same mistake.

Use `width_of("i16le")` to get the width of a single fixed format in **bytes**. `pad` is not a fixed-width field. Its size comes from the value supplied when packing. An unknown format can stop the program; choose from known format names instead of accepting unchecked layout strings from a file.

## Count the bytes before reading

```y,runnable
import std.struct;
let size = struct.width_of("u32be") + struct.width_of("i16le")
let data = b"\x00\x00\x00\x2a\xfe\xff"
if data.length == size {
    println(struct.be32(data, 0))
    println(struct.get_i16le(data, 4))
}
```

```output
42
-2
```

The size is four **bytes** plus two. The second offset is four, not one: it follows the whole first field. Compare this hand-written input with the layout above. Remove the final byte. Neither read is attempted because this particular routine expects an entire header.

## Append a field to a buffer

```y,runnable
import std.struct;
let packet = b"Y"
struct.put_be32(packet, 258)
println(struct.hex(packet))
```

```output
5900000102
```

The first byte was already present; `put_be32` appends four bytes to the existing array. `put_le32` does the same with the least significant byte first. The short readers `be16`, `be32`, `be64` and their `le` counterparts are useful when an offset is already known. Use `unhex` for trusted hex text; it can return a prefix on malformed input.

## Reserve space

```y,runnable
import std.struct;
let header = b"Y" + struct.pad(3)
println(header.length)
```

```output
4
```

Use `pad` or `zeros` for zeroed storage, `fill` for a repeated value and `cstr` when a boundary explicitly needs a terminating zero. These helpers avoid private copies of common buffer code.

## Mark empty space visibly

```y,runnable
import std.struct;
let a = struct.zeros(3)
let b = struct.fill(3, 255)
println(struct.hex(a))
println(struct.hex(b))
```

```output
000000
ffffff
```

Both buffers have length three. The six characters count **hexadecimal digits**, not bytes. A distinctive fill helps when testing which part of a scratch buffer a write actually changed.

## Terminate a name

```y,runnable
import std.struct;
let name = struct.cstr("OK")
println(struct.hex(name))
```

```output
4f4b00
```

The final zero byte belongs to the representation expected by the receiver. It is not the digit `0`. Do not add it to length-prefixed data. A consumer that stops at the first zero cannot see anything after a zero already inside the name.

## Read a hex dump

```y,runnable
import std.struct;
println(from_bytes(struct.unhex("4f:4b")))
println(struct.hex(struct.unhex("4f ?? 4b")))
```

```output
OK
4f
```

A colon or whitespace can separate bytes. The first question mark is invalid and ends the second conversion early. If this is a fixed-size field, check the resulting length. That alone does not reject extra invalid text after the last expected byte.

## Carry bytes as text

```y,runnable
import std.struct;
let encoded = struct.b64_encode(b"hi")
println(encoded)
```

```output
aGk=
```

`b64_decode` reverses the representation. It skips nonalphabet characters and stops at padding, so successful decoding is not strict validation of the spelling. Base64 is a representation for transport, not compression.

## Decode a padded group

```y,runnable
import std.struct;
let data = struct.b64_decode("aGk=")
println(data.length)
println(from_bytes(data))
```

```output
2
hi
```

Four encoded characters describe two bytes here. The equals sign completes the final group; it does not become an extra byte. For arbitrary binary data, keep `data` as bytes instead of assuming it is readable text.

## Read a cross-check

Find the call to `struct.b64_decode` in [the toolkit tests](../../examples/toolkit-cli/selftest.y). The toolkit has its own encoder. Using a **different** implementation to decode its output helps catch a mistaken convention that a matched pair of local functions could share.
