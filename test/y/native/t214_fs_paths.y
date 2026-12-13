// scratch: the harness runs this fixture in a scratch directory (relative paths)
// std/path.y's helpers: the string half of a path, which every program
// that walks a tree re-implemented (the audit measured three of its own
// probes doing the same 14 lines). Nothing here touches the file system.
import fs;
import io;
import path;

// dirname/basename: POSIX shape, so a trailing slash does not count and a
// path that is only a root stays a root
print(path.dirname("/a/b/c"), " ", path.basename("/a/b/c"));
print(path.dirname("a"), " ", path.basename("a"));
print(path.dirname("/"), " ", path.basename("/"));
print(path.dirname(""), " ", path.basename(""));
print(path.dirname("/a/b/"), " ", path.basename("/a/b/"));
print(path.dirname("a/b"), " ", path.basename("a/b"));
print(path.dirname("./a"), " ", path.basename("./a"));

// extension/stem: a leading dot is part of the name, not an extension
print(path.extension("/a/b/c.txt"), " ", path.stem("/a/b/c.txt"));
print(path.extension("/a/.bashrc"), " ", path.stem("/a/.bashrc"));
print(path.extension("noext"), " ", path.stem("noext"));
print(path.extension("/a/b/a.tar.gz"), " ", path.stem("/a/b/a.tar.gz"));
print(path.extension("a."), " ", path.stem("a."));
print(path.extension(".."), " ", path.stem(".."));
print(path.extension("/"), " ", path.stem("/"));

// join: an empty side is the other, an absolute b replaces a outright, and
// otherwise exactly one "/" goes between
print(path.join("a", "b"), " ", path.join("a/", "b"), " ", path.join("a", "/b"));
print(path.join("", "b"), " ", path.join("a", ""), " ", path.join("", ""));
print(path.join("/", "a"), " ", path.join("a/b", "c/d"));
print(path.join("/a/b/", "c/"), " ", path.join(".", "x"));

// and they compose with the rest of fs: a real file, built from parts and
// taken apart again
let d = "ynative_t214_dir";
let f = path.join(d, "sub");
print((fs.make_dirs(f) == none), " ", io.succeeded(fs.write_text(path.join(f, "data.tar.gz"), "x")));
print(fs.is_dir(f), " ", path.dirname(path.join(f, "data.tar.gz")));
print(path.basename(path.join(f, "data.tar.gz")), " ", path.extension(path.join(f, "data.tar.gz")));
print(path.stem(path.join(f, "data.tar.gz")), " ", io.strings_option(fs.list_dir(f))!);
print((fs.remove_all(d) == none), " ", fs.exists(d));