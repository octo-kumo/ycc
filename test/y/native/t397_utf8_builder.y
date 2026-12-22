// utf8.Builder: pushes append in place and allocate nothing per glyph; build
// makes the one str. Checked against chr/utf8.chr/as str.
import utf8;
let sb = utf8.builder();
utf8.push_str(sb, "x=");
utf8.push_long(sb, 0);
utf8.push_byte(sb, ' ');
utf8.push_long(sb, -9223372036854775807 - 1);
utf8.push_byte(sb, 32);
utf8.push_long(sb, 9223372036854775807);
utf8.push_byte(sb, 32);
utf8.push_long(sb, -105);
utf8.push_byte(sb, 256 + 33);
utf8.push_cp(sb, 65);
utf8.push_cp(sb, 0xe9);
utf8.push_cp(sb, 0x2588);
utf8.push_cp(sb, 0x1F600);
utf8.push_cp(sb, -1);
utf8.push_cp(sb, 0x110000);
let s = utf8.build(sb);
println(s);
println(s == "x=0 " + (-9223372036854775807 - 1) as str + " 9223372036854775807 -105!A" + utf8.chr(0xe9) + utf8.chr(0x2588) + utf8.chr(0x1F600));
println(len(s));
utf8.push_str(sb, "!");
println(len(utf8.build(sb)));
utf8.reset(sb);
println(len(utf8.build(sb)));
// 100k glyphs: the buffer grows by doubling, so the heap grows by about the
// final size, not by a string per push
let big = utf8.builder();
let h0 = heap_used();
for i in 0..100000 { utf8.push_cp(big, 0x2588); utf8.push_long(big, i % 10); };
let grown = heap_used() - h0;
println(len(utf8.build(big)));
println(grown < 3000000);
