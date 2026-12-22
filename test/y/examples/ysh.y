import fs;
import process;
const VERSION = { major: 6, minor: 7 };
// scratch files live in the working directory, which the test harness makes a temp dir
const SRC_PATH = "_ysh_eval.y";
const OUT_PATH = "./_ysh_out";

// A ysh started by path runs the ycc next to it; otherwise plain `ycc`.
def ycc_beside(argv0: str) -> str {
    let parts = split(argv0, "/");
    if (len(parts) > 1) {
        join(parts[0:len(parts) - 1], "/") + "/ycc"
    } else {
        "ycc"
    }
};
let YCC = ycc_beside(argv()[0]);

def banner() {
    print("    ▌ \n▌▌▛▘▛▌\n▙▌▄▌▌▌\n▄▌     \n" + VERSION.major + "." + VERSION.minor as str + " — type 'help' for commands\n");
};

def show_help(args: [str]) -> long {
    print("commands:\n");
    print("  help              show this help\n");
    print("  echo <args...>    print arguments\n");
    print("  eval              run y code: eval \"<code>\" or bare 'eval' + code + ctrl-D\n");
    print("  calc <expr...>    infix math -> RPN -> stack eval, supports + - * / % ( )\n");
    print("  rev <args...>     reverse argument order\n");
    print("  count <args...>   count arguments\n");
    print("  seq <n>           print 1..n\n");
    print("  fib <n>           nth fibonacci number\n");
    print("  exit              quit the shell\n");
    0
};

def has_non_ascii(s: str) -> bool {
    let found = false;
    foreach (i in range(len(s))) {
        if (!found && ord(s[i:i + 1]) > 127) {
            found = true;
        };
    };
    found
};

def run_command(cmd: process.Command) -> long {
    let code = 127;
    region {
        match process.run(cmd) {
            process.Exited done => {
                code = if (done.value.signal == 0) { done.value.code } else { 128 + done.value.signal };
            },
            _ => {}
        };
    }
    code
};

def run_src(src: str) -> long {
    if (has_non_ascii(src)) {
        print("eval rejected: non-ascii input\n");
        return 1;
    };
    fs.write_text(SRC_PATH, src);
    let rc = run_command(process.command(YCC, ["-o", OUT_PATH, SRC_PATH]));
    if (rc != 0) {
        print("compile failed (exit " + rc as str + ")\n");
        return rc;
    };
    run_command(process.command(OUT_PATH, []))
};

def read_eval_body() -> long {
    let lines: [str] = [];
    let line = readline();
    while (line != none) {
        lines += line!;
        line = readline();
    };
    let src = join(lines, "\n");
    if (len(trim(src)) == 0) {
        return 1;
    };
    run_src(src)
};

def cmd_eval(args: [str]) -> long {
    if (len(args) < 2) {
        return read_eval_body();
    };
    let code = join(args[1:], " ");
    if (len(code) > 1 && code[:1] == "\"" && code[len(code) - 1:] == "\"") {
        code = code[1:len(code) - 1];
    };
    if (len(trim(code)) == 0) {
        return read_eval_body();
    };
    run_src(code)
};

def op_prec(op: str) -> long {
    if (op == "*" || op == "/" || op == "%") {
        2
    } else if (op == "+" || op == "-") {
        1
    } else {
        0
    }
};

def to_rpn(toks: [str]) -> [str] {
    let out: [str] = [];
    let ops = ["", "", "", "", "", "", "", "", "", "", "", "", "", "", "", ""];
    let sp = 0;
    foreach (tok in toks) {
        if (op_prec(tok) > 0) {
            while (sp > 0 && ops[sp - 1] != "(" && op_prec(ops[sp - 1]) >= op_prec(tok)) {
                out += ops[sp - 1];
                sp = sp - 1;
            };
            ops[sp] = tok;
            sp = sp + 1;
        } else if (tok == "(") {
            ops[sp] = tok;
            sp = sp + 1;
        } else if (tok == ")") {
            while (sp > 0 && ops[sp - 1] != "(") {
                out += ops[sp - 1];
                sp = sp - 1;
            };
            if (sp > 0) {
                sp = sp - 1;
            };
        } else {
            out += tok;
        };
    };
    while (sp > 0) {
        out += ops[sp - 1];
        sp = sp - 1;
    };
    out
};

def op_apply(op: str, a: long, b: long) -> long {
    if (op == "+") {
        a + b
    } else if (op == "-") {
        a - b
    } else if (op == "*") {
        a * b
    } else if (op == "/") {
        a / b
    } else {
        a % b
    }
};

def calc(rpn: [str]) -> long {
    let st = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    let sp = 0;
    foreach (tok in rpn) {
        if (op_prec(tok) > 0) {
            let b = st[sp - 1];
            let a = st[sp - 2];
            sp = sp - 1;
            st[sp - 1] = op_apply(tok, a, b);
        } else {
            st[sp] = (tok to long)!;
            sp = sp + 1;
        };
    };
    st[0]
};

def cmd_calc(args: [str]) -> long {
    print(calc(to_rpn(args[1:])) as str + "\n");
    0
};

def cmd_echo(args: [str]) -> long {
    print(join(args[1:], " ") + "\n");
    0
};

def cmd_rev(args: [str]) -> long {
    let out: [str] = [];
    foreach (a in args[1:]) {
        out = a :: out;
    };
    print(join(out, " ") + "\n");
    0
};

def cmd_count(args: [str]) -> long {
    print((len(args) - 1) as str + "\n");
    0
};

def cmd_seq(args: [str]) -> long {
    if (len(args) < 2) {
        print("usage: seq <n>\n");
        return 1;
    };
    foreach (i in range((args[1] to long)!)) {
        print((i + 1) as str + "\n");
    };
    0
};

def fib(n: long) -> long {
    if (n < 2) {
        n
    } else {
        fib(n - 1) + fib(n - 2)
    }
};

def cmd_fib(args: [str]) -> long {
    if (len(args) < 2) {
        print("usage: fib <n>\n");
        return 1;
    };
    print(fib((args[1] to long)!) as str + "\n");
    0
};

def cmd_exit(t: [str]) -> long {
    1
};

const HANDLERS = {
    "echo": cmd_echo,
    "calc": cmd_calc,
    "rev": cmd_rev,
    "count": cmd_count,
    "seq": cmd_seq,
    "fib": cmd_fib,
    "help": show_help,
    "exit": cmd_exit,
    "quit": cmd_exit,
    "eval": def (args: [str]) -> long {
        cmd_eval(args);
        0
    }
};

def dispatch(line: str) -> long {
    let trimmed = trim(line);
    if (len(trimmed) == 0) {
        0
    } else {
        let tokens = split(trimmed, " ");
        let h = HANDLERS[tokens[0]];
        if (h == none) {
            print("ysh: unknown command: " + tokens[0] + "\n");
            0
        } else {
            h!(tokens)
        }
    }
};

def cmd_run_line(line: str) -> long {
    let segs = split(line, ";");
    if (len(segs) > 1) {
        let last = 0;
        foreach (s in segs) {
            last = cmd_run_line(s);
        };
        return last;
    };
    let trimmed = trim(line);
    if (len(trimmed) == 0) {
        return 0;
    };
    let tokens = split(trimmed, " ");
    if (tokens[0] == "exit" || tokens[0] == "quit") {
        if (len(tokens) > 1) {
            return (tokens[1] to long)!;
        };
        return 0;
    };
    if (tokens[0] == "eval") {
        return cmd_eval(tokens);
    };
    if (HANDLERS[tokens[0]] != none) {
        return dispatch(trimmed);
    };
    run_command(process.shell(trimmed))
};

let args = argv();
if (len(args) > 1) {
    if (args[1] == "-c") {
        if (len(args) > 2) {
            exit(cmd_run_line(join(args[2:], " ")));
        };
        print("ysh: -c: option requires an argument\n");
        exit(2);
    };
};

banner();
let running = true;
while (running) {
    print("y> ");
    let line = readline();
    if (line == none) {
        print("\n");
        running = false;
    } else {
        if (dispatch(line!) == 1) {
            running = false;
        };
    };
};
