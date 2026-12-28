// scratch: the harness runs this fixture in a scratch directory (relative paths)
// std/path.y's helpers: the string half of a path, which every program
// that walks a tree re-implemented (the audit measured three of its own
// probes doing the same 14 lines). Nothing here touches the file system.
import fs;
import io;
import path;


// dirname/basename: POSIX shape, so a trailing slash does not count and a
// path that is only a root stays a root
println(path.dirname("/a/b/c"), " ", path.basename("/a/b/c"));
println(path.dirname("a"), " ", path.basename("a"));
println(path.dirname("/"), " ", path.basename("/"));
println(path.dirname(""), " ", path.basename(""));
println(path.dirname("/a/b/"), " ", path.basename("/a/b/"));
println(path.dirname("a/b"), " ", path.basename("a/b"));
println(path.dirname("./a"), " ", path.basename("./a"));

// extension/stem: a leading dot is part of the name, not an extension
println(path.extension("/a/b/c.txt"), " ", path.stem("/a/b/c.txt"));
println(path.extension("/a/.bashrc"), " ", path.stem("/a/.bashrc"));
println(path.extension("noext"), " ", path.stem("noext"));
println(path.extension("/a/b/a.tar.gz"), " ", path.stem("/a/b/a.tar.gz"));
println(path.extension("a."), " ", path.stem("a."));
println(path.extension(".."), " ", path.stem(".."));
println(path.extension("/"), " ", path.stem("/"));

// join: an empty side is the other, an absolute b replaces a outright, and
// otherwise exactly one "/" goes between
println(path.join("a", "b"), " ", path.join("a/", "b"), " ", path.join("a", "/b"));
println(path.join("", "b"), " ", path.join("a", ""), " ", path.join("", ""));
println(path.join("/", "a"), " ", path.join("a/b", "c/d"));
println(path.join("/a/b/", "c/"), " ", path.join(".", "x"));

// and they compose with the rest of fs: a real file, built from parts and
// taken apart again
let d = "ynative_t214_dir";
let f = path.join(d, "sub");
println((fs.make_dirs(f) is Ok<void>), " ", (if let { value: _ } = (fs.write_text(path.join(f, "data.tar.gz"), "x")) { true } else { false }));
println(fs.is_dir(f), " ", path.dirname(path.join(f, "data.tar.gz")));
println(path.basename(path.join(f, "data.tar.gz")), " ", path.extension(path.join(f, "data.tar.gz")));
println(path.stem(path.join(f, "data.tar.gz")), " ", (if let { value: _v } = (fs.list_dir(f)) { some(_v) } else { none })!);
println((fs.remove_all(d) is Ok<void>), " ", fs.exists(d));