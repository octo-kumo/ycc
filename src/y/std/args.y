// A parser describes a command. Each parse owns its values and operands;
// printing help or diagnostics and choosing an exit status belong to the caller.
export {
    Opt, BOOL, STR, NUM, Parser, parser, usage, parse, Error, Parsed,
    has, get_str, get_long, num_ok
};

type Opt = { long: str, short: str, kind: long, help: str };
const BOOL = 0;
const STR = 1;
const NUM = 2;

type Parser = { program: str, description: str, options: [Opt], tail: str };
type Parsed = { options: [Opt], values: [str?], positional: [str], help: str? };
type Error = { program: str, index: long, message: str };

/** Describe a command. The option table is shared: leave it unchanged. */
def parser(program: str, description: str, options: [Opt], tail: str = "") -> Parser {
    { program: program, description: description, options: options, tail: tail }
};

def find_long(options: [Opt], name: str) -> long {
    for i in 0..len(options) {
        if (options[i].long == name) { return i; };
    };
    -1
};

def find_short(options: [Opt], name: str) -> long {
    for i in 0..len(options) {
        if (options[i].short == name) { return i; };
    };
    -1
};

/** Signed decimal with at most 18 digits; no whitespace or plus sign. */
def num_ok(s: str) -> bool {
    let i = if (s.starts_with("-")) { 1 } else { 0 };
    if (len(s) <= i || len(s) - i > 18) { return false; };
    while (i < len(s)) {
        if (s[i] < '0' || s[i] > '9') { return false; };
        i++;
    };
    true
};

def fail(p: Parser, index: long, message: str) -> Result<Parsed, Error> {
    { error: { program: p.program, index: index, message: message } }
};

/** Parse argv, skipping entry zero. Repeated options keep their last value.
`--` ends option processing; a lone `-` is always an operand or value. */
def (p: Parser) parse(tokens: [str]) -> Result<Parsed, Error> {
    let out: Parsed = { options: p.options, values: [], positional: [], help: none };
    for k in 0..len(p.options) { out.values += none; };
    let i = 1;
    while (i < len(tokens)) {
        let token = tokens[i];
        let index = i;
        i++;
        if (token == "--") {
            while (i < len(tokens)) { out.positional += tokens[i]; i++; };
            break;
        };
        if (len(token) < 2 || token[0] != '-') {
            out.positional += token;
            continue;
        };
        let k = -1;
        let flag = "";
        let value = "";
        let attached = false;
        if (token[1] == '-') {
            let eq = token.index_of("=");
            attached = eq >= 0;
            flag = if (attached) { token[:eq] } else { token };
            if (attached) { value = token[eq + 1:]; };
            k = find_long(p.options, flag[2:]);
            if (k < 0 && flag == "--help") {
                out.help = some(p.usage());
                return { value: out };
            };
            if (k < 0 && flag.starts_with("--no-")) {
                let b = find_long(p.options, flag[5:]);
                if (b >= 0 && p.options[b].kind == BOOL && !attached) {
                    out.values[b] = some("false");
                    continue;
                };
            };
            if (k < 0) { return fail(p, index, "unknown option '" + flag + "'"); };
            if (p.options[k].kind == BOOL) {
                let on = value == "" || value == "true" || value == "yes" || value == "on" || value == "1";
                if (!on && value != "false" && value != "no" && value != "off" && value != "0") {
                    return fail(p, index, "option '" + flag + "' wants a boolean, got '" + value + "'");
                };
                out.values[k] = some(on ? "true" : "false");
                continue;
            };
        } else {
            // A value-taking short option consumes the rest of its cluster.
            let j = 1;
            while (j < len(token)) {
                let c = chr(token[j]);
                k = find_short(p.options, c);
                if (k < 0 && c == "h") {
                    out.help = some(p.usage());
                    return { value: out };
                };
                if (k < 0) { return fail(p, index, "unknown option '-" + c + "'"); };
                j++;
                if (p.options[k].kind != BOOL) {
                    flag = "-" + c;
                    attached = j < len(token);
                    if (attached) {
                        if (token[j] == '=') { j++; };
                        value = token[j:];
                    };
                    break;
                };
                out.values[k] = some("true");
            };
            if (flag == "") { continue; };
        };
        if (!attached) {
            if (i == len(tokens) || (len(tokens[i]) > 1 && tokens[i][0] == '-')) {
                return fail(p, index, "option '" + flag + "' needs a value");
            };
            value = tokens[i];
            i++;
        };
        if (p.options[k].kind == NUM && !num_ok(value)) {
            return fail(p, index, "option '" + flag + "' wants a number, got '" + value + "'");
        };
        out.values[k] = some(value);
    };
    { value: out }
};

/** True for a supplied value (even an empty string) or an enabled flag. */
def (a: Parsed) has(name: str) -> bool {
    let k = find_long(a.options, name);
    k >= 0 && is_some(a.values[k]) && (a.options[k].kind != BOOL || a.values[k]! == "true")
};

def (a: Parsed) get_str(name: str, dflt: str) -> str {
    let k = find_long(a.options, name);
    if (k >= 0 && is_some(a.values[k])) { a.values[k]! } else { dflt }
};

def (a: Parsed) get_long(name: str, dflt: long) -> long {
    let k = find_long(a.options, name);
    if (k >= 0 && a.options[k].kind == NUM && is_some(a.values[k])) {
        (a.values[k]! to long)!
    } else { dflt }
};

def label(o: Opt) -> str {
    let s = "  ";
    if (o.short != "") { s += "-" + o.short + ", "; };
    s += "--" + o.long;
    if (o.kind == NUM) { s += " N"; }
    else if (o.kind == STR) { s += " VALUE"; };
    s
};

/** The generated usage text, including only the unclaimed help spellings. */
def (p: Parser) usage() -> str {
    let out = "usage: " + p.program + " [options]";
    if (p.tail != "") { out += " " + p.tail; };
    out += "\n";
    if (p.description != "") { out += "\n  " + p.description + "\n"; };
    out += "\noptions:\n";
    let help = "";
    if (find_short(p.options, "h") < 0) { help = "  -h"; };
    if (find_long(p.options, "help") < 0) {
        help += if (help == "") { "  --help" } else { ", --help" };
    };
    let width = len(help);
    let labels: [str] = [];
    foreach (o in p.options) {
        let l = label(o);
        labels += l;
        if (len(l) > width) { width = len(l); };
    };
    for i in 0..len(p.options) {
        let o = p.options[i];
        let hint = o.help;
        if (hint == "") {
            hint = if (o.kind == BOOL) { "flag" } else if (o.kind == NUM) { "a number" } else { "a string" };
        };
        out += labels[i].pad_right(width + 2, " ") + hint + "\n";
    };
    if (help != "") { out += help.pad_right(width + 2, " ") + "print this message and exit\n"; };
    out
};
