// `chr` (the builtin) is the inverse of `ord`, and `ord` reads a BYTE, so
// `chr(9608)` is 0x88 -- one byte -- and not the block U+2588 it looks like.
// std/utf8.y is the sibling that makes the glyph, in
// every width, and it builds a `str`, which is the thing a renderer could not
// do at all before: a frame of text had to go through a byte buffer.
import utf8;
println(len(utf8.chr(65)), byte_at(utf8.chr(65), 0));
println(len(utf8.chr(9608)), len(chr(9608)));
let block = utf8.chr(9608);
println(byte_at(block, 0), byte_at(block, 1), byte_at(block, 2));
println(utf8.len_of(65), utf8.len_of(9608), utf8.len_of(0x1F600), utf8.len_of(-1));
println(len(utf8.chr(0xA9)), len(utf8.chr(0x20AC)));
println(len(utf8.chr(0x1F600)), len(utf8.chr(0x10FFFF)));
println(len(utf8.chr(0)), byte_at(utf8.chr(0), 0));
println(len(utf8.chr(-1)), len(utf8.chr(0x110000)));
let row = "";
let i = 0;
while (i < 4) { row += utf8.chr(0x2588); i = i + 1; };
println(len(row), byte_at(row, 3));
print(row + "\n");
println("q" + utf8.chr(9608) == "q" + block);
// Decoding is the other direction, and an invalid byte is U+FFFD, one per
// position: a caller never gets a trap and never loses sync.
let cs = utf8.codes("a\xc2\xa9\xe2\x96\x88");
println(len(cs), cs[1], cs[2]);
let bad = utf8.codes("a\xffb");
println(len(bad), bad[1], bad[2]);
println(len(utf8.chr(0xd800)), utf8.len_of(0xdfff));
println(utf8.invalid_at("x\xe2\x96\x88") ?? -1, utf8.invalid_at("x\xed\xa0\x80") ?? -1);
println(utf8.invalid_at("\xc0\x80") ?? -1, utf8.invalid_at("\xf4\x90\x80\x80") ?? -1, utf8.invalid_at("\xe2\x82") ?? -1);
let s_bad = match utf8.codes_strict("\x80") { { value: _ } => false, { error: _ } => true };
let s_ok = match utf8.codes_strict("") { { value: v } => v.length, { error: _ } => -1 };
println(s_bad, s_ok);
println(utf8.codes("\xe0\x80\x80"));
