// Non-ASCII names on Windows: a path is UTF-8 in the program and UTF-16 in the
// file system, so a name outside ASCII (two, three and four bytes in UTF-8, the
// last a surrogate pair in UTF-16) has to make the round trip through create,
// list, read, chdir, cwd and remove. Its output is the same on a system that is
// UTF-8 throughout (a PE is compared with unicode.expected, an ELF with the same).
import fs;
import std.env;
import io;
let dir = "dir_é_日本";
let name = "𝄞_ü.txt";
print((fs.make_dir(dir) == none));
print(io.succeeded(fs.write_text(dir + "/" + name, "tune\n")));
print(io.strings_option(fs.list_dir(dir))!);
print(io.text_option(fs.read_text(dir + "/" + name))!);
print(fs.exists(dir + "/" + name), " ", fs.is_dir(dir), " ", io.count_option(fs.size(dir + "/" + name))!);
print((env.chdir(dir) == none));
print(io.text_option(env.cwd())!.ends_with("dir_é_日本"));
print(io.text_option(fs.read_text(name))!);
print((env.chdir("..") == none));
print((fs.rename(dir + "/" + name, dir + "/ß.txt") == none));
print(io.strings_option(fs.list_dir(dir))!);
print((fs.remove_file(dir + "/ß.txt") == none));
print((fs.remove_dir(dir) == none));
print(fs.exists(dir));
