// scratch: the harness runs this fixture in a scratch directory (relative paths)
// fs.remove_all decided "directory" with stat, which follows a symlink, so
// on a link to a directory it walked and deleted the *target's* contents --
// a path the caller never named -- and then answered false, because rmdir on
// a symlink fails. rm -rf unlinks the link and leaves the target, and so
// does remove_all now: lstat decides what a path is itself. The functions
// that are *about* what a path names still follow a link, which is what they
// are for, and the last block pins that too.
import fs;
import env;
import io;
// symlinkat is 266, and its target comes FIRST -- unlike every other *at
// syscall here, where the dirfd leads.
def link_to(target: str, link: str) -> bool { syscall(266, target, -100, link) == 0 };
let base = (if let { value: _v } = (env.cwd()) { some(_v) } else { none })! + "/ytest_t177_" + syscall(39) as str;
fs.remove_all(base);
println("tree ", (fs.make_dirs(base + "/target/deep") is Ok<void>), " ",
      (if let { value: _ } = (fs.write_text(base + "/target/keep.txt", "keep\n")) { true } else { false }), " ",
      (if let { value: _ } = (fs.write_text(base + "/target/deep/inner.txt", "inner\n")) { true } else { false }), " ",
      (if let { value: _ } = (fs.write_text(base + "/plain.txt", "plain\n")) { true } else { false }));

// A link to a directory: unlinked, with the target and all in it untouched.
println("link ", link_to(base + "/target", base + "/link"));
println("the link names a dir ", fs.is_dir(base + "/link"), " ",
      fs.is_file(base + "/link"), " ", fs.exists(base + "/link"));
println("remove_all(link) ", (fs.remove_all(base + "/link") is Ok<void>));
println("link gone ", !fs.exists(base + "/link"), " target kept ",
      (if let { value: _v } = (fs.read_text(base + "/target/keep.txt")) { some(_v) } else { none }), " ",
      (if let { value: _v } = (fs.read_text(base + "/target/deep/inner.txt")) { some(_v) } else { none }));

// A link to a file: the file stays, the link goes.
println("file link ", link_to(base + "/plain.txt", base + "/flink"), " ",
      (fs.remove_all(base + "/flink") is Ok<void>), " ", !fs.exists(base + "/flink"), " ",
      (if let { value: _v } = (fs.read_text(base + "/plain.txt")) { some(_v) } else { none }));

// A link inside a tree removed wholesale goes with the tree, and the
// directory it names -- outside that tree -- keeps everything. A dangling
// link (its target is not there) is unlinked all the same.
println("inside ", (fs.make_dirs(base + "/tree") is Ok<void>), " ",
      link_to(base + "/target", base + "/tree/out"), " ",
      link_to(base + "/nope", base + "/tree/dangling"), " ",
      (if let { value: _ } = (fs.write_text(base + "/tree/x.txt", "x\n")) { true } else { false }));
println("remove_all(tree) ", (fs.remove_all(base + "/tree") is Ok<void>), " ", !fs.exists(base + "/tree"),
      " target kept ", (if let { value: _v } = (fs.list_dir(base + "/target")) { some(_v) } else { none })!);
println("a dangling link ", link_to(base + "/nope", base + "/dangle"), " ",
      (fs.remove_all(base + "/dangle") is Ok<void>), " ", !fs.exists(base + "/dangle"));

// An ordinary tree still goes; a path that is not there still says so.
println("remove_all(target) ", (fs.remove_all(base + "/target") is Ok<void>), " ",
      !fs.exists(base + "/target"));
println("remove_all(nothing) ", (fs.remove_all(base + "/nothing") is Ok<void>), " ",
      (fs.remove_all(base + "/plain.txt") is Ok<void>), " ", !fs.exists(base + "/plain.txt"));

// A trailing slash is a different path: POSIX resolution makes "link/" name
// the target's contents, and rm -rf takes them there too, leaving the link
// and the emptied directory behind. remove_all matches that and adds the
// truth rm -f swallows: the directory it named is still there, so it says
// false.
println("slash link ", (fs.make_dirs(base + "/dir/inner") is Ok<void>), " ",
      (if let { value: _ } = (fs.write_text(base + "/dir/inner/v.txt", "v\n")) { true } else { false }), " ",
      link_to(base + "/dir", base + "/slink"));
println("remove_all(slink/) ", (fs.remove_all(base + "/slink/") is Ok<void>), " ",
      (if let { value: _v } = (fs.list_dir(base + "/dir")) { some(_v) } else { none })!, " ", fs.exists(base + "/slink"), " ",
      (if let { value: _v } = (fs.list_dir(base)) { some(_v) } else { none })!);

// What the rest of the module does with a link, unchanged: stat follows one,
// so it is a directory or a file by what it names, list_dir lists it and a
// read reads it; rename moves the link itself (rename never follows its
// last component); copy_file reads through a link and writes through one at
// `to`, as cp does; remove_file unlinks it and remove_dir refuses it.
println("setup ", (fs.make_dirs(base + "/dir2") is Ok<void>), " ",
      (if let { value: _ } = (fs.write_text(base + "/dir2/in.txt", "in\n")) { true } else { false }), " ",
      (if let { value: _ } = (fs.write_text(base + "/src.txt", "src\n")) { true } else { false }), " ",
      (if let { value: _ } = (fs.write_text(base + "/dst.txt", "dst\n")) { true } else { false }), " ",
      link_to(base + "/dir2", base + "/dlink"), " ",
      link_to(base + "/dst.txt", base + "/wlink"));
println("it names ", fs.is_dir(base + "/dlink"), " ",
      (if let { value: _v } = (fs.list_dir(base + "/dlink")) { some(_v) } else { none })!, " ",
      (if let { value: _v } = (fs.read_text(base + "/wlink")) { some(_v) } else { none }), " ",
      (if let { value: _v } = (fs.size(base + "/wlink")) { some(_v) } else { none })!);
println("rename moves the link ", (fs.rename(base + "/dlink", base + "/moved") is Ok<void>), " ",
      !fs.exists(base + "/dlink"), " ", fs.is_dir(base + "/moved"), " ",
      (if let { value: _v } = (fs.list_dir(base + "/dir2")) { some(_v) } else { none })!);
println("copy_file writes through ", (if let { value: _ } = (fs.copy(base + "/src.txt", base + "/wlink")) { true } else { false }),
      " ", (if let { value: _v } = (fs.read_text(base + "/dst.txt")) { some(_v) } else { none }), " ", fs.exists(base + "/wlink"));
println("remove_file unlinks ", (fs.remove_file(base + "/moved") is Ok<void>), " ",
      (if let { value: _v } = (fs.list_dir(base + "/dir2")) { some(_v) } else { none })!, " ", (fs.remove_dir(base + "/wlink") is Ok<void>), " ",
      (if let { value: _v } = (fs.list_dir(base)) { some(_v) } else { none })!);

println("cleanup ", (fs.remove_all(base) is Ok<void>), " ", !fs.exists(base));