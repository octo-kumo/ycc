// The stat half of the file system on both targets: exists, is_file, is_dir,
// path_mode and file_size, over paths that a suite run from the repo root
// always has. On NT these go through the PEB's current directory -- NT's
// kernel does NOT resolve a relative name, so the body assembles
// `\??\` + the CWD's DOS path + the relative part itself, and translates the
// Unix separator. file_size is compared rather than printed exactly: what
// matters is that a real size comes back, and an exact literal would have to
// change with fs.y.
import fs;
import io;
println(fs.exists("src"));
println(fs.is_dir("src"));
println(fs.is_file("src/y/std/fs.y"));
println(fs.is_dir("src/y/std/fs.y"));
println(((if let { value: _v } = (fs.mode("src/y/std/fs.y")) { some(_v) } else { none })! & 61440) == 32768);
println((if let { value: _v } = (fs.size("src/y/std/fs.y")) { some(_v) } else { none })! > 1000);
println(fs.exists("no-such-path-here-at-all"));
println(fs.exists("src/no-such-child"));
println((if let { value: _v } = (fs.size("no-such-path-here-at-all")) { some(_v) } else { none }) == none);
