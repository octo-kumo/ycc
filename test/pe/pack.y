// flags: --pack
// The command line names the outer executable, not the temporary file.
import std.env;
let args = argv();
println(args[0].ends_with("pack.exe"));
for arg in args[1:] { println("[", arg, "]") }
println(env.get("YTEST_PACK_ENV") ?? "missing");
exit(37);
