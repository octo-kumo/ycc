// Python-style byte reprs: printable ASCII verbatim; quote and backslash
// escaped; \n \r \t as escapes; every other byte \xHH (lowercase).
println(b"hello world");
println(b"~");
println(b"");
println(b"\x01\x02\x1f\x7f\x80\xff");
println(b"'\"\\");
println(b"\n\r\t");
println(b"a\nb");

// slicing keeps bytes intact
let m = b"\x00ABC\xff";
println(m);
println(len(m));
println(m[1:4]);
println(m[1:4] + b"!");
