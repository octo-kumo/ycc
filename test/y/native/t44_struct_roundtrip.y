// std/struct: pack/unpack round trips across widths and signedness,
// building and parsing binary layouts.
import struct from "../../../src/y/std/struct.y";

// every width round trips
println(struct.unpack("u8", struct.pack("u8", [255])));
println(struct.unpack("i8", struct.pack("i8", [-128])));
println(struct.unpack("u16le", struct.pack("u16le", [65535])));
println(struct.unpack("u16be", struct.pack("u16be", [65535])));
println(struct.unpack("i16le", struct.pack("i16le", [-32768])));
println(struct.unpack("i32be", struct.pack("i32be", [-2147483648])));
println(struct.unpack("u32le", struct.pack("u32le", [4294967295])));
println(struct.unpack("i64le", struct.pack("i64le", [-1])));
println(struct.unpack("u64be", struct.pack("u64be", [72057594037927936])));

// a file-header layout
let hdr = struct.pack("u32be,u16le,u16le,u64be", [0x7f454c46, 2, 62, 4096]);
println(len(hdr));
println(struct.unpack("u32be,u16le,u16le,u64be", hdr));

// pad and fill
println(len(struct.pad(4)));
println(struct.fill(3, 65));

// a large structure: a length-prefixed payload
let body = struct.fill(100, 7);
let frame = struct.u32be(len(body)) + body;
println(len(frame));
println(struct.get_u32be(frame, 0));
println(frame[4:7]);
println(struct.get_u8(frame, 99));
