// The literal spellings: a character literal is 'a' (one byte, typed byte),
// a byte literal carries a `b` suffix (129b, 0b10001b, 0o17b), and a
// triple-quoted string spans lines and may hold a `"`.
println('a');
println('a' + 0);
println(65b);
println(255b);
println(0b10001b);
println(0o17b);
println(129b);

// a byte literal is a byte: it unifies with a byte, not with a str
let bv: byte = 200b;
println(bv);
let bs: [byte] = [1b, 2b, 3b];
println(len(bs), " ", bs[2] as str);

// """...""" -- newlines and a `"` inside are text, escapes still mean what
// they mean
let m = """line one
line "two"
line three""";
println(len(m));
println(m);

// f"""...""" -- the same, with fields
let n = 7;
let f = f"""n is {n}
and "quoted" """;
println(f);
println(len(f));

// a one-line f-string still works, and a `{` is still escaped by doubling
println(f"[{{{n}}}]");
