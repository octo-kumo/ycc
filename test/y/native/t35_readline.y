// readline(): a line at a time, newline stripped, none at end of input
let n = 0;
let go = true;
while (go) {
    let line = readline();
    if (line == none) {
        go = false;
    } else {
        let s = unwrap(line);
        n = n + 1;
        println(n as str + ": [" + s + "] len=" + len(s) as str);
    };
};
println("lines=" + n as str);

// EOF is not latched, so asking again is legal (and none here: stdin is done)
let again = readline();
if (again == none) { println("eof again"); } else { println("unexpected"); };
