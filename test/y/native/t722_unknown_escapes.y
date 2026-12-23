// A backslash that means nothing is dropped, with a warning where it stands.
let known = "\\ \" \' \n\t\r\0 \x41";
println(len(known), " ", ord("\0"), " ", '\0' as long, " ", b"a\0", " ", len(f"\0{1}"), " ", len("""\0"""));
println("q\q"); // expect-warning: unknown escape '\q' drops the backslash; write '\\q' for a backslash
println(len("\033[")); // expect-warning: '\0' is a NUL, not an octal escape; write '\xHH', or '\x00' before a digit
println("\xZZ"); // expect-warning: '\x' needs two hex digits; without them it is the letter x
println(b"\v"); // expect-warning: unknown escape '\v' drops the backslash; write '\\v' for a backslash
println(f"a\d"); // expect-warning: unknown escape '\d' drops the backslash; write '\\d' for a backslash
println(f"{1} \{\}
 y\e {len("i\w")}"); // expect-warning: unknown escape '\e' drops the backslash; write '\\e' for a backslash // expect-warning: unknown escape '\w' drops the backslash; write '\\w' for a backslash
println("""one
 \k"""); // expect-warning: unknown escape '\k' drops the backslash; write '\\k' for a backslash
