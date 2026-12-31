import fs;
// /dev/null exercises the write path without leaving a file in the tree.
let text = "hello world";
match fs.write_text("/dev/null", text) {
    { value: written } => { assert written == len(text) },
    { error: e } => { assert false, e as str }
}
