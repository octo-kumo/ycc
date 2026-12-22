// index_of/last_index_of with an OFFSET: "the next ) from here" without
// slicing the tail (a slice allocates a copy and returns an index into the
// copy). The one-argument forms are unchanged.
let s = "a(b)c(d)e";
println(s.index_of("("));
println(s.index_of("(", 2));
println(s.index_of("(", 4));
println(s.index_of("(", 5));
println(s.index_of("(", 99));
println(s.index_of("(", -3));
println(s.last_index_of("("));
println(s.last_index_of("(", 5));
println(s.last_index_of("(", 2));
println(s.last_index_of("(", 1));
println(s.last_index_of("(", 0));
println(s.last_index_of("(", -1));

// the builtin spellings take the same offset, and the two-argument form is
// the whole string for last_index_of (LONG_MAX is clamped) and 0 for
// index_of -- the C copy's ys() macro made these two defaults disagree once
println(index_of("abcabc", "b", 2));
println(last_index_of("abcabc", "b", 2));
println(index_of("abcabc", "bc"));
println(last_index_of("abcabc", "b"));
println(last_index_of("abcabc", "c"));

// an overlap, and the empty needle (never a match)
let t = "aaaa";
println(t.index_of("aa", 1));
println(t.last_index_of("aa", 2));
println(t.index_of(""));
println(t.last_index_of(""));

// the scanner use: each record's closing paren, from where the last ended
let line = "x(1)y(22)z(333)";
let i = 0;
while (true) {
    let close = line.index_of(")", i);
    if (close < 0) { i = len(line) + 1; } else {
        println("body=" + line[i + 1:close]);
        i = close + 1;
    };
    if (i > len(line)) { break; };
};
