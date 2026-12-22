import struct;

let hi = 9223372036854775807;
let lo = 0 - hi - 1;

println("u8");
println(struct.u8(0));
println(struct.u8(255));
println(struct.u8(-1));
println(struct.u8(lo));
println(struct.u8(hi));

println("i8");
println(struct.i8(0));
println(struct.i8(127));
println(struct.i8(-128));
println(struct.i8(-1));
println(struct.i8(lo));
println(struct.i8(hi));

println("u16le");
println(struct.u16le(0));
println(struct.u16le(32768));
println(struct.u16le(65535));
println(struct.u16le(-1));
println(struct.u16le(lo));
println(struct.u16le(hi));

println("u16be");
println(struct.u16be(0));
println(struct.u16be(32768));
println(struct.u16be(65535));
println(struct.u16be(-1));
println(struct.u16be(lo));
println(struct.u16be(hi));

println("i16le");
println(struct.i16le(0));
println(struct.i16le(32767));
println(struct.i16le(-32768));
println(struct.i16le(-1));
println(struct.i16le(lo));
println(struct.i16le(hi));

println("i16be");
println(struct.i16be(0));
println(struct.i16be(32767));
println(struct.i16be(-32768));
println(struct.i16be(-1));
println(struct.i16be(lo));
println(struct.i16be(hi));

println("u32le");
println(struct.u32le(0));
println(struct.u32le(2147483648));
println(struct.u32le(4294967295));
println(struct.u32le(-1));
println(struct.u32le(lo));
println(struct.u32le(hi));

println("u32be");
println(struct.u32be(0));
println(struct.u32be(2147483648));
println(struct.u32be(4294967295));
println(struct.u32be(-1));
println(struct.u32be(lo));
println(struct.u32be(hi));

println("i32le");
println(struct.i32le(0));
println(struct.i32le(2147483647));
println(struct.i32le(-2147483648));
println(struct.i32le(-1));
println(struct.i32le(lo));
println(struct.i32le(hi));

println("i32be");
println(struct.i32be(0));
println(struct.i32be(2147483647));
println(struct.i32be(-2147483648));
println(struct.i32be(-1));
println(struct.i32be(lo));
println(struct.i32be(hi));

println("u64le");
println(struct.u64le(0));
println(struct.u64le(hi));
println(struct.u64le(-1));
println(struct.u64le(lo));
println(struct.u64le(hi));

println("u64be");
println(struct.u64be(0));
println(struct.u64be(hi));
println(struct.u64be(-1));
println(struct.u64be(lo));
println(struct.u64be(hi));

println("i64le");
println(struct.i64le(0));
println(struct.i64le(hi));
println(struct.i64le(-1));
println(struct.i64le(lo));
println(struct.i64le(hi));

println("i64be");
println(struct.i64be(0));
println(struct.i64be(hi));
println(struct.i64be(-1));
println(struct.i64be(lo));
println(struct.i64be(hi));

println("pad and fill");
println(struct.pad(0));
println(struct.pad(4));
println(struct.fill(0, 255));
println(struct.fill(4, 255));
println(struct.fill(4, -1));
println(struct.fill(4, lo));
println(struct.fill(4, hi));
