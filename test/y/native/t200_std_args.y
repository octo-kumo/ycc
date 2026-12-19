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
    let ok = args.parse(p, tokens) as args.Success;
    ok.value
};

def error(p: args.Parser, tokens: [str]) -> args.UsageError {
    let failed = args.parse(p, tokens) as args.Failure;
    failed.error
};

def show(a: args.Parsed) {
    print(args.has(a, "fps"), " ", args.get_long(a, "fps", 30), " ", args.get_long(a, "seed", 7),
          " ", args.get_str(a, "color", "mono"), " ", args.has(a, "stats"), " ", a.positional);
};

let first = success(demo, ["demo", "left", "-sf25", "--seed=0", "--color=a=b", "right"]);
let bad = error(demo, ["demo", "input", "--fps", "fast"]);
let quiet = success(other, ["other", "--verbose", "--no-verbose", "-h12"]);
let second = success(demo, ["demo", "--", "--fps", "x"]);
show(first);
show(second);
print(args.has(quiet, "verbose"), " ", args.get_str(quiet, "verbose", "true"), " ", args.get_long(quiet, "height", 0));
print(bad.program, " ", bad.index, " ", bad.message);
show(success(demo, []));
show(success(demo, ["demo", "--fps", "60", "-", "-s", "-c", "red"]));
show(success(demo, ["demo", "--fps=60", "--stats", "--color", "blue"]));
show(success(demo, ["demo", "-f", "25", "--stats=yes", "--color=red"]));
show(success(demo, ["demo", "-f=-5", "--stats=no", "--color="]));
show(success(demo, ["demo", "--fps=0", "-c=", "file", "-s", "--no-stats"]));
show(success(demo, ["demo", "--fps=99", "-f44", "--stats=off", "-s"]));
print(args.has(success(demo, ["demo", "--color="]), "color"));
print(args.get_long(first, "color", 9), " ", args.get_str(first, "missing", "fallback"));
print(error(demo, ["demo", "--nope"]).message);
print(error(other, ["other", "--no-nope"]).message);
print(error(demo, ["demo", "--fps"]).message);
print(error(demo, ["demo", "-f", "--seed=3"]).message);
print(error(demo, ["demo", "--stats=typo"]).message);
print(error(demo, ["demo", "--no-stats=true"]).message);
print(error(demo, ["demo", "-f="]).message);
print(error(demo, ["demo", "-sx"]).message);
foreach (s in ["42", "-42", "0", "-7", "+7", "", "1.5", "1.0", "42x", " 42", "0x2a", "-", "9999999999999999999"]) {
    print(s, ": ", args.num_ok(s));
};
let h = args.parse(demo, ["demo", "--help"]) as args.Help;
let short = args.parse(demo, ["demo", "-h"]) as args.Help;
print(h.text == short.text && h.text == args.usage(demo));
puts(h.text);
puts(args.usage(other));
let custom = args.parser("custom", "", [{ long: "help", short: "h", kind: args.BOOL, help: "custom help" }]);
print(args.has(success(custom, ["custom", "--help"]), "help"));
puts(args.usage(custom));
