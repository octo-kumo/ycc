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
println((fs.make_dir(dir) == none));
println(io.succeeded(fs.write_text(dir + "/" + name, "tune\n")));
println(io.strings_option(fs.list_dir(dir))!);
println(io.text_option(fs.read_text(dir + "/" + name))!);
println(fs.exists(dir + "/" + name), " ", fs.is_dir(dir), " ", io.count_option(fs.size(dir + "/" + name))!);
println((env.chdir(dir) == none));
println(io.text_option(env.cwd())!.ends_with("dir_é_日本"));
println(io.text_option(fs.read_text(name))!);
println((env.chdir("..") == none));
println((fs.rename(dir + "/" + name, dir + "/ß.txt") == none));
println(io.strings_option(fs.list_dir(dir))!);
println((fs.remove_file(dir + "/ß.txt") == none));
println((fs.remove_dir(dir) == none));
println(fs.exists(dir));
