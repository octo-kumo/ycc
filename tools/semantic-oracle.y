// Reference checks for a seeded set of small, valid Y programs.
//
// usage: ./ycc run --gc=auto tools/semantic-oracle.y -- COMPILER [--seed SEED]
//
// Generates one program exercising long arithmetic, checked and saturating
// operations, evaluation order, collections and option short-circuiting, and
// compares the output of the compiler's native and wasm targets in speed/size
// and pack/source modes against an independent model computed here with
// bigint arithmetic.
import std.args;
import std.env;
import std.fs;
import std.path;
import yt from "../src/tools/ytest/yt.y";
import rng from "../src/tools/ytest/mt19937.y";

const DEFAULT_SEED_STR: str = "1729";
const MIN_LONG: long = -9223372036854775807 - 1;
const MAX_LONG: long = 9223372036854775807;
const MIN_BIG: bigint = -9223372036854775808n;
const MAX_BIG: bigint = 9223372036854775807n;
const MOD64: bigint = 18446744073709551616n;

type Check = { statement: str, expected: str };
type Oracle = { source: str, checks: [Check] };
type Op = { symbol: str, name: str };

// ── independent arithmetic model ────────────────────────────────────────

def big_abs(x: bigint) -> bigint {
    if (x < 0n) { 0n - x } else { x }
};

def big_quotient(a: bigint, b: bigint) -> bigint {
    let magnitude = big_abs(a) / big_abs(b);
    if ((a < 0n) != (b < 0n)) { 0n - magnitude } else { magnitude }
};

def big_signed(v: bigint) -> long {
    // (v - MIN_LONG) mod 2^64 + MIN_LONG, matching two's-complement wraparound.
    let x = (v - MIN_BIG) % MOD64;
    if (x < 0n) { x = x + MOD64; };
    (x + MIN_BIG) as long
};

def big_u64(v: long) -> bigint {
    let x = v as bigint;
    if (x < 0n) { x = x + MOD64; };
    x
};

// Bit-by-bit XOR on 64-bit two's-complement values, without using ^ itself.
def big_xor_bits(x: bigint, y: bigint) -> bigint {
    let a = x;
    let b = y;
    let out = 0n;
    let bit = 1n;
    while (a > 0n || b > 0n) {
        let xa = a % 2n;
        let yb = b % 2n;
        if (xa != yb) { out = out + bit; };
        a = a / 2n;
        b = b / 2n;
        bit = bit * 2n;
    };
    out
};

def xor_ref(a: long, b: long) -> long {
    big_signed(big_xor_bits(big_u64(a), big_u64(b)))
};

def checked_saturating_ref(a: long, b: long, symbol: str) -> { sat: long, overflow: bool } {
    let ab = a as bigint;
    let bb = b as bigint;
    let exact = if (symbol == "+") { ab + bb }
    else if (symbol == "-") { ab - bb }
    else { ab * bb };
    let sat_big = if (exact > MAX_BIG) { MAX_BIG }
    else if (exact < MIN_BIG) { MIN_BIG }
    else { exact };
    { sat: sat_big as long, overflow: exact != sat_big }
};

// Draw 65 bits and reject the high bit to preserve the original seed stream.
def rand_long(m: rng.Mt) -> long {
    while true {
        let lo = rng.next32(m);
        let hi = rng.next32(m);
        if rng.next32(m) >> 31 == 0 {
            return ((lo as bigint) + (hi as bigint) * 4294967296n + MIN_BIG) as long
        }
    }
    0
};

def collection_ref(a: long, b: long, index: long) -> [long] {
    if (index == 0) { [17, a, b] }
    else if (index == 1) { [a, 17, b] }
    else { [a, b, 17] }
};

// ── generated program and expected answers ──────────────────────────────

def oracle_prelude() -> str {
    // The import line is concatenated rather than written at the start of a
    // triple-string line: the compiler's import scanner works on raw lines.
    "\nimport math;\n" + """let trace = 0;
def visit(tag: long, value: long) -> long { trace = trace * 10 + tag; value };
def value_if(on: bool, value: long) -> long? { if (on) { some(value) } else { none } };
def collections(a: long, b: long, k: long) -> long {
    let xs = [a, b];
    xs.insert(k, 17);
    let m: { str => long } = { "a": xs[0], "b": xs[1] };
    let total = 0;
    for entry in xs { total = total * 3 + entry; };
    (match m["b"] { some(v) => v, none => 0 }) ^ xs[2] ^ total
};
"""
};

def oracle_program(seed: bigint) -> Oracle {
    let mt = rng.seeded(seed);
    let checks: [Check] = [];
    let ops: [Op] = [
        { symbol: "+", name: "add" },
        { symbol: "-", name: "sub" },
        { symbol: "*", name: "mul" },
        { symbol: "/", name: "" },
        { symbol: "%", name: "" },
        { symbol: "^", name: "" }
    ];
    let pairs: [[long]] = [[MIN_LONG, -1], [-1, MIN_LONG], [MAX_LONG, 2], [-1, 0], [0, 0]];
    let pi = 0;
    while (pi < 20) {
        let a = rand_long(mt);
        let b = rand_long(mt);
        pairs += [a, b];
        pi = pi + 1;
    };
    foreach (pair in pairs) {
        let a = pair[0];
        let b = pair[1];
        foreach (op in ops) {
            let symbol = op.symbol;
            let name = op.name;
            if ((symbol == "/" || symbol == "%") && b == 0) { continue; };
            let expected_long = 0;
            let exact = 0n;
            if (symbol == "^") {
                expected_long = xor_ref(a, b);
            } else {
                let ab = a as bigint;
                let bb = b as bigint;
                if (symbol == "+") { exact = ab + bb; }
                else if (symbol == "-") { exact = ab - bb; }
                else if (symbol == "*") { exact = ab * bb; }
                else if (symbol == "/") { exact = big_quotient(ab, bb); }
                else { exact = ab - big_quotient(ab, bb) * bb; };
                expected_long = big_signed(exact);
            };
            let expected = expected_long as str;
            let a_text = a as str;
            let b_text = b as str;
            checks += { statement: "println((" + a_text + ") " + symbol + " (" + b_text + "));", expected: expected };
            checks += { statement: "trace = 0; println(visit(1, " + a_text + ") " + symbol + " visit(2, " + b_text + "), \" \", trace);", expected: expected + " 12" };
            if (name != "") {
                let model = checked_saturating_ref(a, b, symbol);
                let overflow = if (model.overflow) { "true" } else { "false" };
                let stmt = "println(math." + name + "_saturating(" + a_text + ", " + b_text + "), \" \", math." + name + "_checked(" + a_text + ", " + b_text + ") == none);";
                checks += { statement: stmt, expected: (model.sat as str) + " " + overflow };
            };
        };
        let index = rng.below(mt, 3);
        let values = collection_ref(a, b, index);
        let total: long = 0;
        let vi = 0;
        while (vi < values.length) {
            total = big_signed((total as bigint) * 3n + (values[vi] as bigint));
            vi = vi + 1;
        };
        let collection_result = xor_ref(xor_ref(values[1], values[2]), total);
        checks += {
            statement: "println(collections(" + (a as str) + ", " + (b as str) + ", " + (index as str) + "));",
            expected: collection_result as str
        };
        let on = rng.below(mt, 2) == 1;
        let literal = if (on) { "true" } else { "false" };
        let chosen = if (on) { a } else { b };
        checks += {
            statement: "println(match value_if(" + literal + ", " + (a as str) + ") { some(v) => v, none => " + (b as str) + " });",
            expected: chosen as str
        };
        let trace_expected = if (on) { "1" } else { "0" };
        checks += {
            statement: "trace = 0; println(" + literal + " && visit(1, 1) == 1, \" \", trace);",
            expected: literal + " " + trace_expected
        };
    };
    let source = oracle_prelude();
    let ci = 0;
    while (ci < checks.length) {
        if (ci > 0) { source += "\n"; };
        source += checks[ci].statement;
        ci = ci + 1;
    };
    source += "\n";
    { source: source, checks: checks }
};

// ── CLI, process and temporary files ────────────────────────────────────

def looks_signed_int(s: str) -> bool {
    if (s.length == 0) { return false; };
    let i = if (s[0] == '-' || s[0] == '+') { 1 } else { 0 };
    if (i == s.length) { return false; };
    while (i < s.length) {
        if (s[i] < '0' || s[i] > '9') { return false; };
        i = i + 1;
    };
    true
};

// Let std.args see a negative --seed value as an attached value instead of an
// option. Python's argparse accepts both `--seed -5` and `--seed=-5`.
def normalize_seed_args(av: [str]) -> [str] {
    let out: [str] = [];
    let i = 0;
    let options_done = false;
    while (i < av.length) {
        let token = av[i];
        if (options_done) {
            out += token;
            i = i + 1;
        } else if (token == "--") {
            options_done = true;
            out += token;
            i = i + 1;
        } else if (token == "--seed" && i + 1 < av.length && looks_signed_int(av[i + 1])) {
            out += "--seed=" + av[i + 1];
            i = i + 2;
        } else {
            out += token;
            i = i + 1;
        };
    };
    out
};

def parse_seed(s: str) -> bigint? {
    let text = s.trim();
    if (text.length == 0) { return none; };
    let negative = false;
    let body = text;
    if (body.starts_with("-")) {
        negative = true;
        body = body[1:];
    } else if (body.starts_with("+")) {
        body = body[1:];
    };
    if (body.length == 0) { return none; };
    let i = 0;
    while (i < body.length) {
        if (body[i] < '0' || body[i] > '9') { return none; };
        i = i + 1;
    };
    let parsed = body to bigint;
    if (parsed == none) { return none; };
    let value = parsed!;
    if (negative) { value = 0n - value; };
    some(value)
};

def split_lines(text: str) -> [str] {
    text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
};

def repr_str(s: str) -> str {
    "'" + s.replace("\\", "\\\\").replace("'", "\\'") + "'"
};

def format_argv(argv: [str]) -> str {
    let out = "[";
    let i = 0;
    while (i < argv.length) {
        if (i > 0) { out += ", "; };
        out += repr_str(argv[i]);
        i = i + 1;
    };
    out + "]"
};

def run_checked(argv: [str]) -> Result<[str], str> {
    let c = yt.raw_cmd(argv);
    c.timeout = 20;
    let result = yt.run(c);
    if (result.timed_out) {
        fail format_argv(argv) + ": timed out after 20 seconds\n" + result.out + result.err;
    };
    if (result.code != 0) {
        fail format_argv(argv) + ": exit " + (result.code as str) + "\n" + result.out + result.err;
    };
    { value: split_lines(result.out) }
};

def absolute(cwd: str, p: str) -> str {
    if (p.starts_with("/")) { p } else { path.join(cwd, p) }
};

def main(av: [str]) -> long {
    defer yt.cleanup();
    let parser = args.parser("semantic-oracle.y", "Reference checks for a seeded set of small, valid Y programs.", [
        { long: "seed", short: "", kind: args.STR, help: "seed (default 1729)" }
        ], "compiler");
    let parse_result = parser.parse(normalize_seed_args(av));
    if let { error: e } = parse_result {
        eprint(parser.usage());
        eprintln(parser.program + ": error: " + e.message);
        return 2;
    };
    let parsed = (parse_result as { value: args.Parsed }).value;
    if let some(help) = parsed.help {
        print(help);
        return 0;
    };
    let pos = parsed.positional;
    if (pos.length != 1) {
        eprint(parser.usage());
        if (pos.length == 0) {
            eprintln(parser.program + ": error: the following arguments are required: compiler");
        } else {
            eprintln(parser.program + ": error: unrecognized arguments: " + join(pos[1:], " "));
        };
        return 2;
    };
    let seed_text = parsed.get_str("seed", DEFAULT_SEED_STR);
    let seed_opt = parse_seed(seed_text);
    if (seed_opt == none) {
        eprint(parser.usage());
        eprintln(parser.program + ": error: argument --seed: invalid int value: '" + seed_text + "'");
        return 2;
    };
    let seed = seed_opt!;
    let cwd = "";
    let cwd_error = "";
    match env.cwd() {
        { value: p } => { cwd = p; },
        { error: e } => { cwd_error = e.operation + " " + (e.code as str); }
    };
    if (cwd_error != "") {
        eprintln("semantic-oracle: cannot get cwd: " + cwd_error);
        return 1;
    };
    let compiler = absolute(cwd, pos[0]);
    let script = absolute(cwd, av[0]);
    let host = path.join(path.dirname(path.dirname(script)), "src/web/yhost.js");
    let generated = oracle_program(seed);
    let directory = yt.tmp_dir("ycc-semantic");
    let source = directory + "/oracle.y";
    let output = directory + "/oracle";
    if let { error: e } = fs.write_text(source, generated.source) {
        eprintln("semantic-oracle: cannot write " + source + ": " + e.operation + " " + (e.code as str));
        return 1;
    };
    for target in ["native", "web"] {
        for optimize in ["speed", "size"] {
            for std_name in ["pack", "source"] {
                let compile_args: [str] = [compiler];
                if (target == "web") {
                    compile_args += "--target=web";
                    compile_args += "--emit=wasm";
                };
                compile_args += "--gc=auto";
                compile_args += "--optimize=" + optimize;
                compile_args += "--std=" + std_name;
                compile_args += "-o";
                compile_args += output;
                compile_args += source;
                match run_checked(compile_args) {
                    { value: _ } => {},
                    { error: message } => {
                        eprintln(message);
                        return 1;
                    }
                };
                let run_args: [str] = if (target == "native") {
                    [output]
                } else {
                    ["node", "--disable-wasm-trap-handler", host, "run", output]
                };
                let answers: [str] = [];
                match run_checked(run_args) {
                    { value: lines } => { answers = lines; },
                    { error: message } => {
                        eprintln(message);
                        return 1;
                    }
                };
                let total_cases = generated.checks.length;
                let total_answers = answers.length;
                let count = if (total_answers > total_cases) { total_answers } else { total_cases };
                let index = 0;
                while (index < count) {
                    let case_no = index + 1;
                    if (index >= total_cases) {
                        eprintln(target + "/" + optimize + "/" + std_name + " seed " + (seed as str) + ", case " + (case_no as str) + ": <extra output>\nexpected None, got " + repr_str(answers[index]));
                        return 1;
                    };
                    let check = generated.checks[index];
                    if (index >= total_answers) {
                        eprintln(target + "/" + optimize + "/" + std_name + " seed " + (seed as str) + ", case " + (case_no as str) + ": " + check.statement + "\nexpected " + repr_str(check.expected) + ", got None");
                        return 1;
                    };
                    if (answers[index] != check.expected) {
                        eprintln(target + "/" + optimize + "/" + std_name + " seed " + (seed as str) + ", case " + (case_no as str) + ": " + check.statement + "\nexpected " + repr_str(check.expected) + ", got " + repr_str(answers[index]));
                        return 1;
                    };
                    index = index + 1;
                };
                println(target + "/" + optimize + "/" + std_name + ": " + (total_cases as str) + " checks passed (seed " + (seed as str) + ")");
            };
        };
    };
    0
};

exit(main(argv()));
