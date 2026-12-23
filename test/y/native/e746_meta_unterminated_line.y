// expect-error: 5:1: error: unterminated #{ block: no }# before the end of the file
let ok = #{ "1" }#;
let mid = 2;
let more = 3;
let bad = #{ "oops"
