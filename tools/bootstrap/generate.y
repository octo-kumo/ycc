// ycc run tools/bootstrap/generate.y -- SOURCE -o OUTPUT.c
import cgen from "./cgen.y";
import std.args;

let cli = args.parser("generate.y", "Generate the GNU99 bootstrap translation of a Y program.",
    [{ long: "output", short: "o", kind: args.STR, help: "C output file" }], "SOURCE")
let { value: options } = cli.parse(argv()) else { eprint(cli.usage()); exit(2) }
if let some(help) = options.help { print(help); exit(0) }
if len(options.positional) != 1 || !options.has("output") { eprint(cli.usage()); exit(2) }
cgen.cg_generate(options.positional[0], options.get_str("output", ""))
