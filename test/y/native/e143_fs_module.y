// expect-error: 5:10: error: undefined function 'read_text'
// expect-error: 6:11: error: undefined function 'write_text'
// The file system is std/fs.y: without `import fs;` these functions
// are not available as builtins.
read_text("in");
write_text("out", "x");
