import fs;
// /dev/null exercises the write path without leaving a file in the tree.
let text = "hello world";
let { value: written } = fs.write_text("/dev/null", text) else { exit(1) };
if written != len(text) { exit(1) }
