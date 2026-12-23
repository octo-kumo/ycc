// fmt.y -- is src/y/ a fixed point? Prints one line per file.
//
// src/y/ is the style fmt targets (LSP.md R3.2), so reformatting it should be
// very nearly a no-op. It is a signal rather than a gate: what is left is the
// author's own layout -- column-aligned record literals, aligned trailing
// comments, blank lines past the first -- which fmt copies through on purpose.
//
//   argv[1]  the file to check
//   argv[2]  where to write the reformatted text, if it differs
//
// Prints SAME, DIFFERS, or REFUSED.

import fmt from "../../../y/lsp/fmt.y";
import fs;
import io;

let got = (if let { value: _v } = (fs.read_text(argv()[1])) { some(_v) } else { none });
let src = got!;
let out = fmt.fmt(src);

if (out == none) {
    println("REFUSED");
} else {
    let o = out!;
    if (o == src) {
        println("SAME");
    } else {
        println("DIFFERS");
        fs.write_text(argv()[2], o);
    }
}