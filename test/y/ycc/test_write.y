import fs;
println("before write");
// /dev/null: the write path is the point, not a file left in the tree
fs.write_text("/dev/null", "hello world");
println("after write");
