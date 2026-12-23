// The result of a parse is independent of the next parse, including its
// operands and any diagnostic. The parser itself never prints or exits.
import args;

const OPTS: [args.Opt] = [
    { long: "fps", short: "f", kind: args.NUM, help: "frames per second (default 30)" },
    { long: "seed", short: "", kind: args.NUM, help: "random seed (default 1)" },
    { long: "color", short: "c", kind: args.STR, help: "color mode (default mono)" },
    { long: "stats", short: "s", kind: args.BOOL, help: "print stats at the end" }
];
let demo = args.parser("demo", "a table for the flag tests", OPTS, "[file...]");
let other = args.parser("other", "", [
    { long: "verbose", short: "v", kind: args.BOOL, help: "explain what is happening" },
    { long: "height", short: "h", kind: args.NUM, help: "" }
]);

def success(p: args.Parser, tokens: [str]) -> args.Parsed {
    if let { value: ok } = args.parse(p, tokens) { return ok; };
    exit(1);
    { options: [], values: [], positional: [], help: none }
};

def error(p: args.Parser, tokens: [str]) -> args.Error {
    if let { error: failed } = args.parse(p, tokens) { return failed; };
    exit(1);
    { program: "", index: -1, message: "" }
};

def help_text(p: args.Parser, tokens: [str]) -> str {
    if let { value: ok } = args.parse(p, tokens) { return ok.help ?? ""; };
    ""
};

def show(a: args.Parsed) {
    println(args.has(a, "fps"), " ", args.get_long(a, "fps", 30), " ", args.get_long(a, "seed", 7),
          " ", args.get_str(a, "color", "mono"), " ", args.has(a, "stats"), " ", a.positional);
};

let first = success(demo, ["demo", "left", "-sf25", "--seed=0", "--color=a=b", "right"]);
let bad = error(demo, ["demo", "input", "--fps", "fast"]);
let quiet = success(other, ["other", "--verbose", "--no-verbose", "-h12"]);
let second = success(demo, ["demo", "--", "--fps", "x"]);
show(first);
show(second);
println(args.has(quiet, "verbose"), " ", args.get_str(quiet, "verbose", "true"), " ", args.get_long(quiet, "height", 0));
println(bad.program, " ", bad.index, " ", bad.message);
show(success(demo, []));
show(success(demo, ["demo", "--fps", "60", "-", "-s", "-c", "red"]));
show(success(demo, ["demo", "--fps=60", "--stats", "--color", "blue"]));
show(success(demo, ["demo", "-f", "25", "--stats=yes", "--color=red"]));
show(success(demo, ["demo", "-f=-5", "--stats=no", "--color="]));
show(success(demo, ["demo", "--fps=0", "-c=", "file", "-s", "--no-stats"]));
show(success(demo, ["demo", "--fps=99", "-f44", "--stats=off", "-s"]));
println(args.has(success(demo, ["demo", "--color="]), "color"));
println(args.get_long(first, "color", 9), " ", args.get_str(first, "missing", "fallback"));
println(error(demo, ["demo", "--nope"]).message);
println(error(other, ["other", "--no-nope"]).message);
println(error(demo, ["demo", "--fps"]).message);
println(error(demo, ["demo", "-f", "--seed=3"]).message);
println(error(demo, ["demo", "--stats=typo"]).message);
println(error(demo, ["demo", "--no-stats=true"]).message);
println(error(demo, ["demo", "-f="]).message);
println(error(demo, ["demo", "-sx"]).message);
foreach (s in ["42", "-42", "0", "-7", "+7", "", "1.5", "1.0", "42x", " 42", "0x2a", "-", "9999999999999999999"]) {
    println(s, ": ", args.num_ok(s));
};
let h = help_text(demo, ["demo", "--help"]);
let short = help_text(demo, ["demo", "-h"]);
println(h == short && h == args.usage(demo));
print(h);
print(args.usage(other));
let custom = args.parser("custom", "", [{ long: "help", short: "h", kind: args.BOOL, help: "custom help" }]);
println(args.has(success(custom, ["custom", "--help"]), "help"));
print(args.usage(custom));
