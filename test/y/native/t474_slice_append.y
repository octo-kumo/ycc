// flags: --gc=never
// Bulk append copies the selected elements, including across self-growth.
let src = [0, 1, 2, 3];
let dst = [9];
for i in 0..3 { dst += src[i:3] }
println(dst);
dst += dst[1:];
println(dst);
src += src[:-1];
src += src[2:1];
src += src[-2:999];
src += src[9223372036854775807:-9223372036854775808];
println(src);

let buf = b"abc";
let data: [byte] = [];
for i in 0..4 { data += buf[:i] }
println(from_bytes(data));

// Bounds run once, from left to right. A slice appended as one element
// still needs its own storage.
let next = 1;
let copied: [long] = [];
copied += src[next++:next++];
let rows: [[long]] = [];
rows += src[:2];
src[1] = 99;
println(next, copied, rows)
