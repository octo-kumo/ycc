import hard from "./harden.y";
import foreign from "./foreign.y";
// ycc — command-line driver for the native Y compiler.

import hostos from "./host_linux.y";
import ver from "./version.y";
import upgrader from "./upgrade.y";
import tags from "./tags.y";
import wintgt from "./target.y";
import lexer from "./lexer.y";
import parser from "./parser.y";
import nasm from "./asm.y";
import pe from "./pe.y";
import std.struct;
import std.zlib;
import nativelib from "./native.y";
import dumper from "./dump.y";
import optim from "./optimize.y";
import obf from "./obfuscate.y";
import seal from "./seal.y";
import meta from "./meta.y";
import pkg from "./pkg.y";
import cache from "./build_cache.y";
import settings from "./build_settings.y";
import process;
import lint from "./lint.y";
import wasmlink from "./wasm_link.y";
import fs;
import env;
import io;
import editor from "./lsp/server.y";
import formatter from "./format.y";
import cfg from "./config.y";
import config_ui from "./config_ui.y";
import stats from "./build_stats.y";
import scopes from "./test_scopes.y";
import runner from "./test_runner.y";
import cov from "./test_coverage.y";
import tui;

// ── argument parsing ─────────────────────────────────────────────────────

let test_events_path = "";
let test_selection = "";
let implicit_test_file = false;
let test_inventory_path = "";
let obf_report_flag = false;
let obf_key_file_path = "";
let obf_key_fd_flag = -1;
let obf_map_path = "";

// --target=web: the main stack's size (D6).
let web_stack_bytes = 8388608;
// --web-forms: a test hook that lowers one instance of every IR form.
let web_forms_flag = false;
// --web=KEY=VALUE, accepted by a single-file compile (S13).  The manifest keys
// are read by the page writer; the writer itself lives in W5.
let web_kv_list: [str] = [];
// The [web] config of the build being compiled: the manifest's, then --web.
// build_key hashes what changes the bundle; the page writer reads the rest.
let web_cfg: [str] = [];

def valid_obf_mode(m: str) -> bool {
    m in ["off", "full"]
};

def pick_obf_mode(m: str) -> void {
    if (!valid_obf_mode(m)) {
        eprint("ycc: --ob wants off or full, got '" + m + "'\n");
        exit(1);
    };
    if (obf.mode() != "off" && obf.mode() != m) {
        eprint("ycc: conflicting --ob modes\n");
        exit(1);
    };
    obf.set_mode(m)
};

def pick_optimize(mode: str, selected: str) -> str {
    if (mode != "size" && mode != "speed") {
        eprint("ycc: --optimize wants speed or size, got '" + mode + "'\n");
        exit(1);
    };
    if (selected != "" && selected != mode) {
        eprint("ycc: size and speed optimizations are mutually exclusive\n");
        exit(1);
    };
    optim.set_goal(mode);
    mode
};

def pack_method_ok(m: str) -> bool {
    m in ["dynamic", "store", "fixed", "lz"]
};

// --dump: a human-readable compiler stage, printed to stdout. This is the
// learning/debugging view; --emit writes the actual compiler output.
def pick_dump_stage(mode: str, selected: str) -> str {
    if (!(mode in ["tokens", "ast", "renamed", "types", "owned", "lifetime", "ir", "ir-opt"])) {
        eprint("ycc: --dump wants tokens, ast, renamed, types, owned, lifetime, ir or ir-opt, got '" + mode + "'\n");
        exit(1);
    };
    if (selected != "" && selected != mode) {
        eprint("ycc: choose one --dump stage, got '" + selected + "' and '" + mode + "'\n");
        exit(1);
    };
    mode
};

// --emit: an intermediate listing or the wasm module alone. The executable
// (the site on web) is the default.
def pick_emit(mode: str, emit: str) -> str {
    if (!(mode in ["asm", "source", "wasm", "wat"])) {
        eprint("ycc: --emit wants asm, source, wasm or wat, got '" + mode + "'\n");
        exit(1);
    };
    if (emit != "" && emit != mode) {
        eprint("ycc: choose one output kind: asm, source, wasm or wat\n");
        exit(1);
    };
    mode
};

// A --warnings level, shared by --warnings= and -W.
type WarnSel = { fix: bool, nowarn: bool, wlevel: long };

def pick_warnings(mode: str) -> WarnSel {
    let out: WarnSel = { fix: false, nowarn: false, wlevel: 0 };
    if (mode == "fix") {
        out = { fix: true, nowarn: false, wlevel: 2 };
    } else if (mode == "none") {
        out = { fix: false, nowarn: true, wlevel: 0 };
    } else if (mode == "default" || mode == "0") {
        out = { fix: false, nowarn: false, wlevel: 0 };
    } else if (mode == "heap") {
        out = { fix: false, nowarn: false, wlevel: 3 };
    } else if (mode == "extra" || mode == "1") {
        out = { fix: false, nowarn: false, wlevel: 1 };
    } else if (mode == "all" || mode == "2") {
        out = { fix: false, nowarn: false, wlevel: 2 };
    } else {
        eprint("ycc: --warnings wants none, default, extra, heap, all or fix, got '" + mode + "'\n");
        exit(1);
    };
    out
};

def usage() -> void {
    print("Usage: ycc [OPTIONS] FILE\n");
    print("       ycc init [-i] [DIR]   create a hello world project\n");
    print("       ycc config [-u|-p] [list|get KEY|set KEY VALUE|reset KEY]\n");
    print("       ycc run [OPTIONS] [FILE] [-- ARG...]\n");
    print("       ycc test [--list] [--filter TEXT] [--coverage] [--json] [--progress MODE] [--color=MODE] [FILE|DIR...]\n");
    print("       ycc build [OPTIONS] [DIR]\n");
    print("       ycc vendor [DIR]\n");
    print("       ycc clean [DIR]     clear project build caches\n");
    print("       ycc cache stats|prune   inspect or clear standalone images\n");
    print("       ycc fmt [--check] [FILE|DIR...]   (use - for stdin)\n");
    print("       ycc lsp [--stdio] [--root DIR] [-W] [--std=source]\n");
    print("       ycc upgrade [--check] [--tag=TAG] [--force]\n");
    print("\n");
    print("  -o, --output=PATH        write the output to PATH (default: a.out; on web,\n");
    print("                           the site in the current directory)\n");
    print("  -O, --optimize=speed|size  optimize for speed (default) or size\n");
    print("  -g, --debug              include symbols, DWARF and section headers\n");
    print("      --strip-assert-source  omit source locations and excerpts from native assertion failures\n");
    print("  -p, --pack[=METHOD]      self-decompressing Linux ELF or Windows PE:\n");
    print("                           dynamic (default), store, fixed or lz\n");
    print("      --target=OS          linux (default), win, kernel, web or macos\n");
    print("      --arch=ARCH          x64 or aarch64 (macos requires aarch64)\n");
    print("                           macos writes an Apple Silicon project; link on a Mac\n");
    print("                           with make -C DIR -f ui_macos.mk\n");
    print("      --ob[=MODE]          off, or full (bare = full): sealed image, VM,\n");
    print("                           anti-debug; Linux ELF and Windows PE\n");
    print("      --shared             write a native shared library (cabi exports)\n");
    print("      --header=PATH        also write a C header for --shared\n");
    print("      --emit=KIND          asm, source, wasm or wat (default: the executable;\n");
    print("                           the site on web)\n");
    print("      --dump=STAGE         print a compiler stage: tokens, ast, renamed,\n");
    print("                           types, owned, lifetime, ir or ir-opt\n");
    print("  -W, --warnings=LEVEL     none, default, extra, heap, all or fix\n");
    print("      ycc check [FILE|DIR] check a project or file without an executable\n");
    print("  -c, -r                   --diagnostics=context or rich (TTY default: compact)\n");
    print("      --color=MODE         auto, always or never\n");
    print("  -s, --stats=MODE         build sizes: summary, breakdown (-s), full or none\n");
    print("  -q, --quiet              suppress success output\n");
    print("  -v, --verbose            show build progress\n");
    print("      --diagnostics=json   emit source diagnostics as JSON lines on stderr\n");
    print("      --no-meta            reject compile-time generators\n");
    print("      --harden[=SPEC]      standard, strict, none or comma-separated features (prefix - to remove)\n");
    print("                           standard enables nx,pie,relro,clash,canary,cet,no-seh\n");
    print("                           strict adds cfi,zero,heap,overflow,no-raw and Linux mdwe\n");
    print("                           Optional canary=all and Linux nodump. mdwe conflicts with --ob.\n");
    print("                           Packed std arithmetic wraps. Use --std=source to check it.\n");
    print("      --no-raw             reject raw pointer access, syscalls, ndefs and meta\n");
    print("      --locked             require matching Git pins in y.lock (build/vendor)\n");
    print("      --offline            use local pinned dependencies without fetching\n");
    print("      --build-plan         print build inputs and cache decisions\n");
    print("      --no-cache           compile without reading or updating build caches\n");
    print("      --gc=MODE            auto (default), never (checked), always, stress or poison\n");
    print("      --std=pack|source    bundled std units (default) or compile sources\n");
    print("  -D, --define NAME[=VALUE]  define a build input a meta block reads\n");
    print("  -U, --undef NAME         remove a define, including one from y.toml\n");
    print("      --time               print phase timings and heap use to stderr\n");
    print("  -h, --help               show help\n");
    print("  -V, --version            show version\n");
    print("\n");
    print("Web page keys (--web=KEY=VALUE, repeatable):\n");
    print("  title id start canvas zoom smooth console persist files args url_args\n");
    print("  stack pause_hidden single template\n");
    print("  single=true writes one self-contained HTML file instead of a site.\n");
    print("\n");
    print("Obfuscation:\n");
    print("  --ob-key=PATH            16-byte external key file (implies full)\n");
    print("  --ob-key-fd=N            read the key from descriptor N at runtime\n");
    print("  --ob-seed=N              reproducible seed; --ob-report: counts\n");
    print("  --ob-map=PATH            write a label/address map outside the binary\n");
    print("\n");
    print("Value options accept --name=value or --name value.\n");
    print("Compile, run and build share code-generation options; build writes to DIR/build.\n");
    print("On --target=web, build writes DIR/build/web/NAME/ (the site),\n");
    print("DIR/build/web/bin/NAME (a Bun launcher) and, with [web] single = \"true\",\n");
    print("DIR/build/web/NAME.html.\n");
    print("Assembly and the wasm listing default to stdout; source output stops after\n");
    print("meta expansion. A single-file web compile writes a site, or one HTML file\n");
    print("with --web=single=true.\n");
    exit(0);
};

def parse_seed(v: str) -> long {
    let r = v to long;
    if (r == none) {
        eprint("ycc: --ob-seed wants a decimal number, got '" + v + "'\n");
        exit(1);
    };
    r!
};

type CliArgs = { out: str, files: [str], asm_only: bool, timing: bool, debug: bool, nowarn: bool, wlevel: long, std_src: bool, std_pack: str, run: bool, dump: bool, dump_stage: str, prog: [str], fix: bool, pack: bool, pack_method: str, one: str, defines: [Define], emit: str };
type BuildPair = { target: str, arch: str };

// One parser for compile, run and build. Value options accept =VALUE or VALUE.
def cli_value_option(a: str) -> bool {
    a in ["--output", "--optimize", "--emit", "--dump", "--warnings", "--target",
        "--arch", "--gc", "--std", "--one", "--define", "--undef", "--std-pack",
        "--ob-seed", "--ob-key", "--ob-key-fd", "--web", "--header", "--color", "--stats", "--diagnostics"]
};

// A -D name: [A-Za-z_][A-Za-z0-9_]*. The name is only a key in YCC.defines,
// so a keyword is a legal name.
def define_name_ok(s: str) -> bool {
    if (len(s) == 0) { return false; };
    let c = s[0];
    let ok = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
    let i = 1;
    while (ok && i < len(s)) {
        c = s[i];
        ok = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95;
        i++;
    };
    ok
};

// NAME or NAME=VALUE for -D (NAME alone is "1"); NAME for -U. `flag` is what
// the diagnostic calls the option, so the -D message is the plan's.
def parse_define(v: str, on: bool, flag: str) -> Define {
    let eq = index_of(v, "=");
    let nm = v;
    let val = "1";
    if (on) {
        if (eq >= 0) { nm = v[:eq]; val = v[eq + 1:]; };
    } else if (eq >= 0) {
        eprint("ycc: " + flag + " wants NAME, got '" + v + "'\n");
        exit(1);
    };
    if (!define_name_ok(nm)) {
        if (on) { eprint("ycc: " + flag + " wants NAME or NAME=VALUE, got '" + v + "'\n"); }
        else { eprint("ycc: " + flag + " wants NAME, got '" + v + "'\n"); };
        exit(1);
    };
    { name: nm, value: val, on: on }
};

let cli_gc_set = false;
let package_locked = false;
let package_offline = false;
let package_plan = false;
let use_cache = true;
let allow_meta_flag = true;
let allow_raw_flag = true;
let cli_harden = "";
let cli_shared = false;
let cli_header = "";
let cli_quiet = false;
let cli_verbose = false;
let cli_stats = "";
let cli_diagnostics = "";
let cli_color = "";
let cli_terminal = false;
let project_check = false;
// A build with several target/arch pairs runs each pair in its own compiler
// process and places its outputs under build/<target>-<arch>/. `matrix_build`
// reaches those children (and their package workers) as --matrix; the parent
// keeps the chosen pairs in `matrix_pairs`.
let matrix_build = false;
let matrix_pairs: [BuildPair] = [];

def presentation_flag(a: str) -> bool {
    if a == "--quiet" { cli_quiet = true }
    else if a == "--verbose" { cli_verbose = true }
    else if a.starts_with("--color=") {
        cli_color = a[8:];
        if !(cli_color in ["auto", "always", "never"]) { eprintln("ycc: --color wants auto, always or never"); exit(1) }
    } else if a.starts_with("--diagnostics=") {
        cli_diagnostics = a[14:];
        if !(cli_diagnostics in ["compact", "context", "rich", "auto", "short"]) {
            eprintln("ycc: --diagnostics wants compact, context, rich, auto, short or json"); exit(1)
        }
    } else if a.starts_with("--stats=") {
        cli_stats = a[8:];
        if !(cli_stats in ["none", "summary", "breakdown", "full"]) {
            eprintln("ycc: --stats wants summary, breakdown, full or none"); exit(1)
        }
    } else if len(a) > 1 && a[0] == '-' && a[1] != '-' {
        for i in 1..len(a) {
            let ch = a[i];
            if ch == 'c' { cli_diagnostics = "context" }
            else if ch == 'r' { cli_diagnostics = "rich" }
            else if ch == 's' { cli_stats = "breakdown" }
            else if ch == 'q' { cli_quiet = true }
            else if ch == 'v' { cli_verbose = true }
            else { return false }
        }
    } else { return false }
    true
}

def pick_hardening(manifest: str) -> void {
    let spec = len(cli_harden) > 0 ? cli_harden : manifest;
    if (len(spec) > 0) { hard.select(hard.parse(spec)); }
    hard.validate(obf.mode() != "off");
    if (hard.enabled(hard.NO_RAW)) {
        allow_raw_flag = false;
        allow_meta_flag = false;
        nativelib.set_allow_raw(false);
        nativelib.set_allow_meta(false);
    }
};

def manifest_gc(mode: str) -> void {
    if (mode != "" && !cli_gc_set) {
        if (target_is_kernel() && mode != "never") {
            eprint("error: y.toml: kernel builds need gc = \"never\"\n");
            exit(1);
        };
        pick_gc(mode);
    };
};

// A build axis is normalized by pkg.y as comma-separated choices. The driver
// expands the target x arch product, resolving "host" and "auto" per target.
def build_pair_arch(target: str, arch: str) -> str {
    if (arch != "auto") { return arch; };
    if (target == "web") { return "wasm32"; };
    if (target == "macos") { return "aarch64"; };
    if (target == "win" || target == "kernel") { return "x64"; };
    hostos.arch()
};

def build_pair_list(target_spec: str, arch_spec: str) -> [BuildPair] {
    let out: [BuildPair] = [];
    let arches = split(arch_spec, ",");
    for t in split(target_spec, ",") {
        let rt = t == "host" ? hostos.name() : t;
        for a in arches {
            if pkg.pk_build_compatible(rt, a) {
                let ra = build_pair_arch(rt, a);
                let seen = false;
                for e in out {
                    if (e.target == rt && e.arch == ra) { seen = true; };
                };
                if (!seen) { out += { target: rt, arch: ra }; };
            } else if !cli_quiet && !diagnostic_json {
                eprint("ycc: skipping incompatible build target " + t + " and architecture " + a + "\n");
            };
        };
    };
    out
};

def parse_cli_args(argv: [str], project: bool = false) -> CliArgs {
    let selected_goal = "";
    let one = "";
    let emit = "";
    let out = "";
    let files: [str] = [];
    let asm_only = false;
    let timing = false;
    let debug = false;
    let nowarn = false;
    let wlevel = 0;
    let std_src = false;
    let std_pack = "";
    let run = false;
    let dump = false;
    let dump_stage = "";
    let prog: [str] = [];
    let fix = false;
    let pack = false;
    let pack_method = "dynamic";
    let defines: [Define] = [];
    let target_set = false;
    let arch_set = false;
    let warning_set = false;
    let i = 1;  // skip argv[0]

    let n = len(argv);
    while (i < n) {
        let a = argv[i];
        if (cli_value_option(a)) {
            if (i + 1 >= n || argv[i + 1].starts_with("-")) {
                if (a == "--target") { eprint("ycc: --target needs an OS (" + target_names() + ")\n"); }
                else if (a == "--arch") { eprint("ycc: --arch needs an arch (x64, aarch64)\n"); }
                else if (a == "--one") { eprint("ycc: --one needs a package name\n"); }
                else if (a == "--std-pack") { eprint("ycc: --std-pack needs a path\n"); }
                else { eprint("ycc: " + a + " needs a value\n"); };
                exit(1);
            };
            i++;
            a += "=" + argv[i];
        };
        if a.starts_with("-W") || a.starts_with("--warnings=") { warning_set = true }
        if (a.starts_with("--output=")) {
            out = a[9:];
            if (out == "") { eprint("ycc: --output needs a path\n"); exit(1); };
        } else if (a == "--shared") {
            cli_shared = true;
        } else if (a == "--strip-assert-source") {
            nativelib.set_strip_assert_source(true);
        } else if (a.starts_with("--header=")) {
            cli_header = a[9:];
            if cli_header == "" { eprintln("ycc: --header needs a path"); exit(1) }
        } else if (a.starts_with("--optimize=")) {
            selected_goal = pick_optimize(a[11:], selected_goal);
        } else if (a == "--ob") {
            pick_obf_mode("full");
        } else if (a.starts_with("--ob=")) {
            pick_obf_mode(a[5:]);
        } else if (a.starts_with("--ob-seed=")) {
            obf.set_seed(parse_seed(a[10:]));
        } else if (a == "--ob-report") {
            obf_report_flag = true;
        } else if (a.starts_with("--ob-key-fd=")) {
            let fd = a[12:] to long;
            if (fd == none || fd! < 0) {
                eprint("ycc: --ob-key-fd wants a non-negative descriptor\n");
                exit(1);
            };
            obf_key_fd_flag = fd!;
        } else if (a.starts_with("--ob-key=")) {
            obf_key_file_path = a[9:];
            if (len(obf_key_file_path) == 0) {
                eprint("ycc: --ob-key needs a path\n");
                exit(1);
            };
            if (obf.mode() == "off") { pick_obf_mode("full"); };
        } else if (a.starts_with("--ob-map=")) {
            obf_map_path = a[9:];
            if (len(obf_map_path) == 0) {
                eprint("ycc: --ob-map needs a path\n");
                exit(1);
            };
        } else if (a.starts_with("--emit=")) {
            emit = pick_emit(a[7:], emit);
        } else if (a.starts_with("--dump=")) {
            dump_stage = pick_dump_stage(a[7:], dump_stage);
        } else if (a.starts_with("--warnings=")) {
            let ws = pick_warnings(a[11:]);
            fix = ws.fix;
            nowarn = ws.nowarn;
            wlevel = ws.wlevel;
        } else if (a == "-W") {
            if (i + 1 >= n) { eprint("ycc: -W needs LEVEL\n"); exit(1); };
            i++;
            let ws = pick_warnings(argv[i]);
            fix = ws.fix;
            nowarn = ws.nowarn;
            wlevel = ws.wlevel;
        } else if (a.starts_with("-W=")) {
            let ws = pick_warnings(a[3:]);
            fix = ws.fix;
            nowarn = ws.nowarn;
            wlevel = ws.wlevel;
        } else if (a.starts_with("-W") && len(a) > 2) {
            let ws = pick_warnings(a[2:]);
            fix = ws.fix;
            nowarn = ws.nowarn;
            wlevel = ws.wlevel;
        } else if (a.starts_with("--std=")) {
            let mode = a[6:];
            if (mode != "pack" && mode != "source") { eprint("ycc: --std wants pack or source, got '" + mode + "'\n"); exit(1); };
            std_src = mode == "source";
        } else if (a == "--pack") {
            pack = true;
        } else if (a.starts_with("--pack=")) {
            let m = a[7:];
            if (!pack_method_ok(m)) { eprint("ycc: --pack wants dynamic, store, fixed or lz, got '" + m + "'\n"); exit(1); };
            pack = true;
            pack_method = m;
        } else if (a == "-o") {
            if (i + 1 < n) {
                i++;
                out = argv[i];
                if (len(out) == 0) {
                    // an empty path used to be taken for "no -o", and the
                    // binary landed in ./a.out -- a silent write to the
                    // wrong place, which `make` scripts get wrong in turn
                    eprint("ycc: -o needs a path, got ''\n");
                    exit(1);
                };
            } else {
                eprint("ycc: -o needs an argument\n");
                exit(1);
            };
        } else if (a.starts_with("-o=")) {
            out = a[3:];
            if (len(out) == 0) { eprint("ycc: -o needs a path, got ''\n"); exit(1); };
        } else if (a.starts_with("-o") && len(a) > 2) {
            out = a[2:];
        } else if (a == "-O") {
            // Bare -O means speed, like the default; a following speed/size is
            // the goal, anything else is the next argument.
            if (i + 1 < n && (argv[i + 1] == "speed" || argv[i + 1] == "size")) {
                i++;
                selected_goal = pick_optimize(argv[i], selected_goal);
            } else {
                selected_goal = pick_optimize("speed", selected_goal);
            };
        } else if (a.starts_with("-O=")) {
            selected_goal = pick_optimize(a[3:], selected_goal);
        } else if (a.starts_with("-O") && len(a) > 2) {
            selected_goal = pick_optimize(a[2:], selected_goal);
        } else if (a == "-p") {
            pack = true;
        } else if (a.starts_with("-p=")) {
            let m = a[3:];
            if (!pack_method_ok(m)) { eprint("ycc: --pack wants dynamic, store, fixed or lz, got '" + m + "'\n"); exit(1); };
            pack = true;
            pack_method = m;
        } else if (a.starts_with("-p") && len(a) > 2) {
            let m = a[2:];
            if (!pack_method_ok(m)) { eprint("ycc: --pack wants dynamic, store, fixed or lz, got '" + m + "'\n"); exit(1); };
            pack = true;
            pack_method = m;
        } else if (a == "--harden" || a.starts_with("--harden=")) {
            cli_harden = a == "--harden" ? "standard" : a[9:];
            if (len(cli_harden) == 0) { hard.parse(cli_harden); }
        } else if (a.starts_with("--gc=")) {
            cli_gc_set = true;
            pick_gc(a[5:]);
        } else if (a == "--diagnostics=json") {
            diagnostic_json = true;
            too_deep_json = true;
        } else if (a == "--no-meta" || a == "--no-raw") {
            allow_meta_flag = false;
            nativelib.set_allow_meta(false);
            if (a == "--no-raw") {
                allow_raw_flag = false;
                nativelib.set_allow_raw(false);
            };
        } else if ((project || project_check || run) && a == "--locked") {
            package_locked = true;
        } else if ((project || project_check || run) && a == "--offline") {
            package_offline = true;
        } else if a.starts_with("--test-worker=") {
            test_events_path = a[14:];
            use_cache = false
        } else if a.starts_with("--test-filter=") {
            test_selection = a[14:]
        } else if a == "--test-implicit" {
            implicit_test_file = true
        } else if a.starts_with("--test-coverage=") {
            test_inventory_path = a[16:]
        } else if (a == "--no-cache") {
            use_cache = false;
        } else if (a == "--build-plan") {
            package_plan = true;
        } else if (a[0:9] == "--target=") {
            let name = a[9:];
            if (target_set && res_target != name) {
                eprint("ycc: conflicting --target values (" + res_target + ", " + name + ")\n");
                exit(1);
            };
            parse_target(name);
            target_set = true;
        } else if (a[0:7] == "--arch=") {
            let ar = a[7:];
            if (arch_set && res_arch != ar) {
                eprint("ycc: conflicting --arch values (" + res_arch + ", " + ar + ")\n");
                exit(1);
            };
            parse_arch(ar);
            arch_set = true;
        } else if ((project || project_check) && a == "--matrix") {
            matrix_build = true;
        } else if (a == "--web-forms") {
            web_forms_flag = true;
        } else if (a[0:6] == "--web=") {
            let wkv = a[6:];
            let eq = index_of(wkv, "=");
            if (eq < 1) {
                eprint("ycc: --web wants KEY=VALUE, got '" + wkv + "'\n");
                exit(1);
            };
            // S13: one rule for the manifest and the command line.  env and
            // defines are inline tables, so they only exist in y.toml.
            let wkey = wkv[:eq];
            let wval = wkv[eq + 1:];
            let why = pkg.pk_web_problem(wkey, wval);
            if (why == "" && (wkey == "env" || wkey == "defines")) {
                why = "'" + wkey + "' is an inline table in y.toml";
            };
            if (why != "") {
                eprint("ycc: --web: " + why + "\n");
                exit(1);
            };
            // the list outlives this compile's region (build_key reads it)
            heap { web_kv_list = pkg.pk_web_set(web_kv_list, wkey, wval); };
        } else if (a == "run" && !project) {
            run = true;
        } else if (a == "--time") {
            timing = true;
        } else if (a == "-g" || a == "--debug") {
            debug = true;
        } else if (a.starts_with("--std-pack=")) {
            std_pack = a[11:];
            if (len(std_pack) == 0) { eprint("ycc: --std-pack needs a path\n"); exit(1); };
        } else if (a == "--help" || a == "-h") {
            usage();
        } else if (a == "--version" || a == "-V") {
            print("ycc " + ver.version() + "\n");
            exit(0);
        } else if (a == "--" && run) {
            // Everything after `--` is the program's own argv, verbatim:
            // `ycc run p.y -- -x foo` hands the program ["-x", "foo"], so a
            // test can drive argv without the driver reading the program's
            // flags as its own. Without `run`, `--` stays an unknown flag.
            i++;
            while (i < n) {
                prog += argv[i];
                i++;
            };
        } else if (a == "-D" || a == "--define") {
            if (i + 1 >= n) {
                eprint("ycc: " + a + " wants NAME or NAME=VALUE\n");
                exit(1);
            };
            i++;
            defines += parse_define(argv[i], true, "-D");
        } else if (a.starts_with("-D") && len(a) > 2) {
            defines += parse_define(a[2:], true, "-D");
        } else if (a.starts_with("--define=")) {
            defines += parse_define(a[9:], true, "-D");
        } else if (a == "-U" || a == "--undef") {
            if (i + 1 >= n) {
                eprint("ycc: " + a + " wants NAME\n");
                exit(1);
            };
            i++;
            defines += parse_define(argv[i], false, "-U");
        } else if (a.starts_with("-U") && len(a) > 2) {
            defines += parse_define(a[2:], false, "-U");
        } else if (a.starts_with("--undef=")) {
            defines += parse_define(a[8:], false, "-U");
        } else if (a.starts_with("--one=")) {
            if (!project) { eprint("ycc: --one is only for ycc build\n"); exit(1); };
            one = a[6:];
            if (len(one) == 0) { eprint("ycc: --one needs a package name\n"); exit(1); };
        } else if a.starts_with("-") {
            if !presentation_flag(a) { eprintln("ycc: unknown flag '", a, "' (see ycc -h)"); exit(1) }
        } else {
            files += a;
        };
        i++;
    };
    if !diagnostic_json {
        if cli_terminal || cli_diagnostics != "" || cli_color != "" {
            let prefs = cfg.preferences();
            diagnostic_configure(prefs);
            if cli_terminal && !cli_stats { cli_stats = prefs["output.stats"] ?? "summary" }
        }
        if cli_diagnostics != "" { diagnostic_set_mode(cli_diagnostics) }
        if cli_color != "" { diagnostic_set_color(cli_color) }
    }
    let dir = len(files) == 0 ? "." : files[0];
    if (project || ((project_check || run) && len(files) <= 1 && fs.is_dir(dir))) &&
        fs.is_file(pkg.pk_join(dir, "y.toml")) {
        let defaults = pkg.pk_manifest(dir).build;
        let target = target_set ? res_target : (defaults["target"] ?? "host");
        // Matrix children and package workers already have a resolved pair.
        // Web has no --arch flag; never expand its manifest axes again.
        let arch = if arch_set { res_arch }
            else if (matrix_build || one != "") && target_set { "auto" }
            else { defaults["arch"] ?? "auto" };
        if target.contains(",") || arch.contains(",") {
            let pairs = build_pair_list(target, arch);
            if !len(pairs) { eprintln("error: no compatible target and architecture combinations"); exit(1) }
            let p = pairs[0];
            if len(pairs) > 1 && run {
                for candidate in pairs {
                    if candidate.target == hostos.os_name() && candidate.arch == hostos.arch() { p = candidate; break }
                }
                if p.target != hostos.os_name() || p.arch != hostos.arch() {
                    eprintln("ycc: project run requires a host executable"); exit(1)
                }
                matrix_build = true;
            } else if len(pairs) > 1 { matrix_pairs = pairs }
            parse_target(p.target);
            res_arch = p.arch;
            arch_set = p.target != "web";
        } else {
            if !target_set && target != "host" { parse_target(target) }
            if !arch_set && arch != "auto" { parse_arch(arch); arch_set = true }
        }
        if selected_goal == "" { pick_optimize(defaults["optimize"] ?? "speed", "") }
        if !project_check && (defaults["debug"] ?? "") == "true" { debug = true }
        if !warning_set {
            let ws = pick_warnings(defaults["warnings"] ?? "default");
            nowarn = ws.nowarn;
            wlevel = ws.wlevel
        }
    }
    asm_only = emit == "asm";
    dump = emit == "source";
    if (fix) { nowarn = false; if (wlevel < 2) { wlevel = 2; }; };
    if !arch_set { res_arch = build_pair_arch(res_target, "auto") }
    if (res_target == "web") {
        if (arch_set) { eprint("ycc: --target=web is wasm32 (--arch does not apply)\n"); exit(1); };
    } else if (target_is_macos()) {
        if (res_arch != "aarch64") { eprint("ycc: --target=macos is aarch64 only\n"); exit(1); }
        if (run) { eprint("ycc: --target=macos writes a project; link and run it on a Mac\n"); exit(1); }
        if (debug || pack || obf.mode() != "off") {
            eprint("ycc: -g, --pack and --ob are not available for --target=macos\n"); exit(1);
        }
    } else if (res_target == "win" || res_target == "kernel") {
        if (res_arch != "x64") {
            eprint("ycc: --target=" + res_target + " is x64 only\n");
            exit(1);
        };
    };
    if (emit == "wat" || emit == "wasm") {
        if (!target_is_web()) {
            eprint("ycc: --emit=" + emit + " is only for --target=web\n");
            exit(1);
        };
    };
    if (dump_stage != "") {
        if (emit != "") {
            eprint("ycc: choose --dump or --emit, not both\n");
            exit(1);
        };
        if (run) {
            eprint("ycc: --dump writes no executable, so it cannot run one\n");
            exit(1);
        };
        if (fix) {
            eprint("ycc: --dump and --warnings=fix do not combine (one reads, one edits)\n");
            exit(1);
        };
        if (pack) {
            eprint("ycc: --dump writes no executable, so it cannot pack one\n");
            exit(1);
        };
        if (len(out) > 0) {
            eprint("ycc: --dump writes to stdout; -o does not apply\n");
            exit(1);
        };
        if (obf.mode() != "off") {
            eprint("ycc: --dump shows the stages before obfuscation; it cannot combine with --ob\n");
            exit(1);
        };
    };
    if (target_is_web()) {
        if (obf.mode() != "off") {
            eprint("ycc: --ob is not available for --target=web\n");
            exit(1);
        };
        if (pack) {
            eprint("ycc: --pack requires Linux ELF or Windows PE (--target=web writes a wasm module)\n");
            exit(1);
        };
        if nativelib.strip_assert_source {
            eprintln("ycc: --strip-assert-source requires a native target"); exit(1)
        }
    };
    pick_hardening("");
    if cli_header != "" && !cli_shared { eprintln("ycc: --header requires --shared"); exit(1) }
    if cli_shared {
        if !(res_target in ["linux", "win"]) { eprintln("ycc: --shared requires --target=linux or --target=win"); exit(1) }
        if project || run || emit != "" || pack || fix || std_pack != "" || obf.mode() != "off" {
            eprintln("ycc: --shared builds a native library from one entry file; incompatible with build, run, --emit, --pack, --ob or --std-pack");
            exit(1)
        }
        if hard.enabled(hard.MDWE | hard.NODUMP) {
            eprintln("ycc: --shared cannot change the host's process hardening policy"); exit(1)
        }
    }
    { out: out, files: files, asm_only: asm_only, timing: timing, debug: debug, nowarn: nowarn, wlevel: wlevel, std_src: std_src, std_pack: std_pack, run: run, dump: dump, dump_stage: dump_stage, prog: prog, fix: fix, pack: pack, pack_method: pack_method, one: one, defines: defines, emit: emit }
};

// --target=OS: the one place a target name becomes the global every other
// place reads (src/y/target.y).  A bad name is a driver failure with the
// accepted spellings, not a silently-defaulted build: a program compiled for
// the wrong OS is worse than one that did not compile.
def parse_target(name: str) -> void {
    if (target_known(name)) {
        res_target = name;
        if (name == "kernel") { nativelib.set_gc_mode(2); };
    }
    else {
        eprint("ycc: unknown target '" + name + "' (" + target_names() + ")\n");
        exit(1);
    };
};

// --arch=ARCH: the instruction set, independent of the target.
def parse_arch(name: str) -> void {
    if (name != "x64" && name != "aarch64") {
        eprint("ycc: unknown arch '" + name + "' (x64, aarch64)\n");
        exit(1);
    };
    res_arch = name;
};
// ── the std pack ─────────────────────────────────────────────────────────
// The build attaches to ycc its std units, compiled (native.y std_pack):
// the binary ends with [pack][the pack's length, 8 digits][YCCPACK1].

def pack_magic() -> str {
    "YCCPACK1"
};

// The pack attached to this binary, or "" when there is none. Read once: the
// driver hands it to the meta pass before the resolve and to std_units after.
let self_pack_text = "";
let self_pack_done = false;

def self_pack() -> str {
    if (!self_pack_done) {
        self_pack_text = self_pack_read();
        self_pack_done = true;
    };
    self_pack_text
};

def read_file_exact(f: fs.File, n: long) -> [byte]? {
    let data = nativelib.zero_bytes(n);
    let got = 0;
    while (got >= 0 && got < n) {
        let r = f.read_into(data, got, n - got);
        if (r <= 0) { got = -1; } else { got += r; };
    };
    if (got == n) { some(data) } else { none }
};

def open_self_file() -> fs.File? {
    // Linux can execute a packed compiler from an anonymous memfd. The
    // proc link opens it; the readlink text "/memfd:… (deleted)" does not.
    let exe = hostos.is_windows() ? self_exe() : "/proc/self/exe";
    match fs.open(exe) {
        { value: f } => some(f),
        { error: _ } => none
    }
};

def self_pack_read() -> str {
    let fopt = open_self_file();
    if (fopt == none) { return ""; };
    let f = fopt!;
    let pack = "";
    let size = match f.seek(0, fs.END) { { value: s } => s, { error: _ } => -1 };
    if (size >= 16) {
        if let { value: _ } = f.seek(size - 16, fs.START) {
            if let some(buf) = read_file_exact(f, 16) {
                let tail = from_bytes(buf[0:16]);
                let nopt = tail[:8] to long;
                if (nopt != none && tail[8:] == pack_magic() && nopt ! > 0 && nopt ! <= size - 16) {
                    let n = nopt !;
                    if let { value: _ } = f.seek(size - 16 - n, fs.START) {
                        if let some(data) = read_file_exact(f, n) {
                            pack = from_bytes(data);
                        };
                    };
                };
            };
        };
    };
    f.close();
    pack
};

// --std-pack FILE: every std unit, compiled from source, framed for
// attaching (see self_pack).
def write_std_pack(path: str) -> void {
    // The base and target variants in a distributed standard library
    // must be identical whichever host happened to build the pack.
    let saved_target = res_target;
    let saved_arch = res_arch;
    res_target = "linux";
    res_arch = "x64";
    let pack = nativelib.std_pack(nativelib.std_units(nativelib.std_unit_names(), "", none));
    res_target = saved_target;
    res_arch = saved_arch;
    let nd = len(pack) as str;
    while (len(nd) < 8) { nd = "0" + nd; };
    if (len(nd) > 8) {
        eprint("error: the std pack is too large (" + nd + " bytes)\n");
        exit(1);
    }
    if (!(match (fs.write_text(path, pack + nd + pack_magic())) { { value: _ } => true, { error: _ } => false })) {
        eprint("error: writing '" + path + "' failed\n");
        exit(1);
    }
};

// ── --pack: a self-decompressing binary ──────────────────────────────────

def pack2_magic() -> str {
    "YCCPACK2"
};

def stub_magic() -> str {
    "YCCSTUB1"
};

// n as eight decimal digits, zero padded (the pack trailer's shape).
def pad8(n: long) -> str {
    let s = n as str;
    while (len(s) < 8) { s = "0" + s; };
    s
};

// n as four bytes, least significant first.
def pack_le32(n: long) -> str {
    chr(n & 255) + chr((n >> 8) & 255) + chr((n >> 16) & 255) + chr((n >> 24) & 255)
};

// The method byte in the BODY frame; the stub's decode_payload switches on
// these values.
def method_code(name: str) -> long {
    if (name == "store") { 0 } else if (name == "dynamic") { 1 } else if (name == "fixed") { 2 } else { 3 }
};

// The attached stub, or "" when this compiler has none. Read once, like
// self_pack: it sits in the 16 bytes before the std pack's own frame.
let self_stub_text = "";
let self_stub_done = false;

def self_stub() -> str {
    if (!self_stub_done) {
        self_stub_text = self_stub_read();
        self_stub_done = true;
    };
    self_stub_text
};

def self_stub_read() -> str {
    let fopt = open_self_file();
    if (fopt == none) { return ""; };
    let f = fopt!;
    let stub = "";
    let size = match f.seek(0, fs.END) { { value: s } => s, { error: _ } => -1 };
    if (size >= 32) {
        if let { value: _ } = f.seek(size - 16, fs.START) {
            if let some(buf) = read_file_exact(f, 16) {
                let tail = from_bytes(buf[0:16]);
                let nopt = tail[:8] to long;
                if (nopt != none && tail[8:] == pack_magic() && nopt ! > 0 && nopt ! <= size - 32) {
                    // the std pack's start; the stub's frame ends just before it
                    let ps = size - 16 - nopt !;
                    if let { value: _ } = f.seek(ps - 16, fs.START) {
                        if let some(sb) = read_file_exact(f, 16) {
                            let st = from_bytes(sb[0:16]);
                            let mopt = st[:8] to long;
                            if (mopt != none && st[8:] == stub_magic() && mopt ! > 0 && mopt ! <= ps - 16) {
                                let m = mopt !;
                                if let { value: _ } = f.seek(ps - 16 - m, fs.START) {
                                    if let some(data) = read_file_exact(f, m) {
                                        stub = from_bytes(data);
                                    };
                                };
                            };
                        };
                    };
                };
            };
        };
    };
    f.close();
    stub
};

// Where src/y/packstub.y is, when this compiler carries no stub: the working
// tree, then beside the binary (std_lib_path's candidate shape).
def stub_source_path() -> str {
    let cands: [str] = ["src/y/packstub.y", "packstub.y"];
    let exe = self_exe();
    if (len(exe) > 0) {
        let sl = last_index_of(exe, "/");
        if (sl >= 0) {
            let d = exe[:sl];
            cands += d + "/packstub.y";
            cands += d + "/src/y/packstub.y";
            cands += d + "/../src/y/packstub.y";
        };
    };
    let out = "";
    let i = 0;
    while (len(out) == 0 && i < len(cands)) {
        if (fs.exists(cands[i])) { out = cands[i]; };
        i = i + 1;
    };
    out
};

// Compile the stub in this process, the way `ycc build` compiles package
// after package: resolve, tokenize, parse, link the std units, emit, assemble.
embed STUB_SOURCE from "packstub.y";
embed PE_STUB_SOURCE from "pe_packstub.y";
embed STUB_CODEC from "packstub_lz.y";
def compile_stub(path: str) -> [byte] {
    let src = "";
    if (target_is_windows() || hard.enabled(hard.NX | hard.PIE | hard.CET)) {
        // A packed compiler can build a matching launcher without a source tree.
        src = target_is_windows() ? PE_STUB_SOURCE : STUB_SOURCE.replace("import hostos from \"./host_linux.y\";", "")
            .replace("hostos.is_arm()", target_is_aarch64() ? "true" : "false");
        src = src.replace("import { frame_size, decode_body } from \"./packstub_lz.y\";", STUB_CODEC);
    } else { src = (match (fs.read_text(path)) { { value: v } => some(v), { error: _ } => none }) ?? ""; }
    if (len(src) == 0) { return []; }
    obf.suspend();
    let policy = hard.mask;
    hard.select(policy & (hard.NX | hard.PIE | hard.CET | hard.NO_SEH));
    nativelib.set_allow_raw(true);
    let saved_gc = nativelib.gc_mode;
    nativelib.set_gc_mode(2);
    meta.meta_begin();
    let nr = nativelib.native_resolve_x(src, pkg.pk_dir_of(path), 0, path);
    let su = nativelib.std_units(std_order(nr.std), self_pack(), none);
    let r = nativelib.emit_program(nativelib.parse_resolved(lexer.tokenize(nr.src), nr), nr, false, 0, su, [], false, false, none);
    nativelib.set_gc_mode(saved_gc);
    nativelib.set_allow_raw(allow_raw_flag);
    if (!r.ok) {
        hard.select(policy);
        obf.resume();
        print_native_errors(r.errors, nr.origin, true);
        return [];
    };
    let ab = nasm.ycc_assemble(r.asm, false);
    hard.select(policy);
    obf.resume();
    if (!ab.ok) {
        eprint("error: assembling the pack stub: " + ab.error + "\n");
        return [];
    };
    ab.bytes
};

// The stub's bytes: the attached one, else compiled from source.
def pack_stub() -> [byte] {
    if (target_is_windows()) { return compile_stub("pe_packstub.y"); }
    if (hard.enabled(hard.NX | hard.PIE | hard.CET)) { return compile_stub("packstub.y"); }
    let s = self_stub();
    if (s[:8] == "YCCSTB2!") {
        let n = s[8:16] to long;
        if (n != none && n! > 0 && n! <= len(s) - 16) {
            s = if (target_is_aarch64()) { s[16 + n!:] } else { s[16:16 + n!] };
        } else { s = ""; };
    };
    if (len(s) >= 20 && s[18] == (if (target_is_aarch64()) { 183 } else { 62 }) && s[19] == 0) { return bytes(s); };
    let p = stub_source_path();
    if (len(p) == 0) { return []; };
    compile_stub(p)
};

def pack_plain_if_ycc(payload: str) -> str {
    if (len(payload) < 16) { return payload; };
    let tail = payload[len(payload) - 16:len(payload)];
    if (tail[8:] != pack_magic()) { return payload; };
    let nopt = tail[:8] to long;
    if (nopt == none || nopt ! <= 0 || nopt ! > len(payload) - 16) { return payload; };
    let n = nopt !;
    let at = len(payload) - 16 - n;
    let t = nativelib.pack_plain_frame(payload[at:at + n]);
    if (len(t) == 0) { return payload; };
    payload[:at] + t + pad8(len(t)) + pack_magic()
};

// The BODY frame for `raw`: the method byte, the decoded length and the data.
def pack_frame(method: str, raw: str) -> str {
    let n = len(raw);
    let data = "";
    if (method == "store") {
        data = raw;
    } else if (method == "fixed") {
        data = nativelib.deflate_pack(raw, 24);
    } else if (method == "lz") {
        data = nativelib.lz_encode(raw);
    } else {
        data = nativelib.deflate_dynamic(raw, 256);
    };
    chr(method_code(method)) + pack_le32(n) + data
};

// Return the subsystem for an x64 PE32+ executable, not a DLL, object or
// driver. Check section bounds and require a file-backed executable entry.
def pack_pe_subsystem(b: [byte]) -> long {
    if len(b) < 64 { return 0 }
    let nt = struct.le32(b, 60);
    if nt < 64 || nt + 24 > len(b) || struct.le32(b, nt) != 0x4550 ||
        struct.le16(b, nt + 4) != 0x8664 || (struct.le16(b, nt + 22) & 0x2002) != 2 { return 0 }
    let count = struct.le16(b, nt + 6);
    let opt = nt + 24;
    let sections = opt + struct.le16(b, nt + 20);
    if sections < opt + 112 || sections + 40 * count > len(b) || struct.le16(b, opt) != 0x20b { return 0 }
    let subsystem = struct.le16(b, opt + 68);
    let entry = struct.le32(b, opt + 16);
    if !(subsystem in [2, 3]) || !entry { return 0 }
    let executable = false;
    for i in 0..count {
        let section = sections + 40 * i;
        let start = struct.le32(b, section + 12);
        let size = struct.le32(b, section + 16);
        let offset = struct.le32(b, section + 20);
        if size && (offset < sections + 40 * count || offset + size > len(b)) { return 0 }
        if entry >= start && entry < start + size && (struct.le32(b, section + 36) & 0x20000000) {
            executable = true
        }
    }
    executable ? subsystem : 0
}

// Publish only the finished file. A partial write never truncates a previous
// output (or follows an output symlink back into the input).
def publish_packed(path: str, data: [byte]) -> bool {
    let temp = path + ".tmp." + clock_us() as str;
    let { value: f } = fs.create_new(temp, 0o755) else { return false };
    let wrote = f.write_all(data) is Ok<long>;
    let closed = f.close() is Ok<void>;
    if wrote && closed && fs.rename(temp, path) is Ok<void> { return true }
    fs.remove_file(temp);
    false
}

// An existing executable selects its own launcher, regardless of host.
def write_packed(payload: str, method: str, out_path: str) -> bool {
    let windows = payload.starts_with("MZ");
    let subsystem = 0;
    if windows {
        subsystem = pack_pe_subsystem(bytes(payload));
        if !subsystem {
            eprintln("error: --pack needs a Windows x86-64 PE32+ executable");
            return false
        }
        if len(payload) > 99999999 {
            eprintln("error: --pack Windows payload exceeds 99999999 bytes");
            return false
        }
    } else if (len(payload) < 32 || payload[4] != 2 || payload[5] != 1 || payload[19] != 0
        || payload[24:32] == "\x00\x00\x00\x00\x00\x00\x00\x00"
        || (payload[18] != 62 && payload[18] != 183)) {
        eprint("error: --pack needs a Linux x86-64 or AArch64 ELF64 executable\n");
        return false;
    };
    let saved_target = res_target;
    let saved_arch = res_arch;
    let saved_subsystem = res_subsystem;
    let saved_goal = optim.goal();
    res_target = windows ? "win" : "linux";
    res_arch = !windows && payload[18] == 183 ? "aarch64" : "x64";
    res_subsystem = subsystem;
    if windows { optim.set_goal("size") }
    let stub = pack_stub();
    optim.set_goal(saved_goal);
    res_subsystem = saved_subsystem;
    res_target = saved_target;
    res_arch = saved_arch;
    if !len(stub) {
        if windows {
            eprintln("error: --pack: cannot build the Windows launcher");
        } else {
            eprint("error: --pack: this compiler carries no pack stub and src/y/packstub.y is not beside it\n");
        }
        exit(1)
    }
    // Preserve every PE byte, including overlays. The CRC precedes the
    // standard body, so the length and all four codec formats stay unchanged.
    let raw = windows ? payload : pack_plain_if_ycc(payload);
    let body = pack_frame(method, raw);
    if len(body) > 99999999 {
        eprintln("error: --pack body exceeds the eight-digit trailer length");
        return false
    }
    if windows { stub += struct.u32le(zlib.crc32(bytes(raw))) }
    stub += bytes(body + pad8(len(body)) + pack2_magic());
    if windows { pe.pe_seal(stub); }
    publish_packed(out_path, stub)
};

// Whether `s` starts with the ELF magic: --pack treats such a file as the
// payload itself (how `ycc --pack ./ycc` works) rather than as Y source.
def is_elf(s: str) -> bool {
    len(s) >= 4 && s[0] == 127 && s[1] == 69 && s[2] == 76 && s[3] == 70
};

// ── phase reporting (--time) ─────────────────────────────────────────────
// Everything goes to stderr via eprint. stdout carries program output and
// `--emit=asm` assembly, and must stay clean enough to diff.

def padr(s: str, w: long) -> str {
    let r = s;
    while (len(r) < w) { r = r + " "; };
    r
};

def padl(s: str, w: long) -> str {
    let r = s;
    while (len(r) < w) { r = " " + r; };
    r
};

def fmt_ms(us: long) -> str {
    let ms = us / 1000;
    let fs = (us % 1000) as str;
    while (len(fs) < 3) { fs = "0" + fs; };
    ms as str + "." + fs
};

def fmt_kb(b: long) -> str {
    (b / 1024) as str
};

def print_phase_rows(all: [Timing]) -> void {
    all.foreach((e) => {
        eprint("  " + padr(e.name, 12) + padl(fmt_ms(e.us), 12) + " ms" + padl(fmt_kb(e.heap), 12) + " KB\n");
    });
};

def print_counter(name: str, v: long) -> void {
    eprint("  " + padr(name, 12) + padl(v as str, 12) + "\n");
};

// ── main ─────────────────────────────────────────────────────────────────

def print_native_errors(all: [Diag], origin: Origin, bare: bool) -> void {
    let seen = parser.nameix_new(64);
    let render = diagnostic_enabled();
    if render { diagnostic_begin() }
    all.foreach((e) => {
        let at = nativelib.origin_at(origin, e.line, bare) + ":" + e.col as str;
        if (parser.nameix_get(seen, at) < 0) {
            parser.nameix_put(seen, at, 1);
            if (diagnostic_json) {
                let pos = origin_position(origin, e.line);
                diagnostic_json_line(e.code, "error", e.msg, pos.file, pos.line, e.col);
            } else if render {
                let pos = origin_position(origin, e.line);
                diagnostic_add(e.code, "error", e.msg, pos.file, pos.line, e.col, nativelib.origin_at(origin, e.line, bare))
            } else { eprint(at + ": error: " + e.msg + "\n"); }
        }
    });
    if render { diagnostic_flush() }
};

def warning_text(warnings: [Diag], origin: Origin, bare: bool) -> str {
    // An append in place: a closure's capture would copy the text per warning,
    // which the strict-heap report's thousands make quadratic.
    let out = "";
    foreach (w in warnings) {
        out += nativelib.origin_at(origin, w.line, bare) + ":" + w.col as str + ": warning: " + w.msg + "\n";
    };
    out
};

def print_native_warnings(warnings: [Diag], origin: Origin, bare: bool) -> void {
    if (diagnostic_json) {
        foreach (w in warnings) {
            let pos = origin_position(origin, w.line);
            diagnostic_json_line(w.code, "warning", w.msg, pos.file, pos.line, w.col);
        };
        return;
    };
    if !len(warnings) { return }
    if !diagnostic_enabled() { eprint(warning_text(warnings, origin, bare)); return }
    diagnostic_begin();
    for w in warnings {
        let pos = origin_position(origin, w.line);
        diagnostic_add(w.code, "warning", w.msg, pos.file, pos.line, w.col, nativelib.origin_at(origin, w.line, bare))
    }
    diagnostic_flush()
};

// ── ycc build / ycc vendor (see pkg.y) ───────────────────────────────────

// A random seed for a build that did not name one. It is deterministic only
// when --ob-seed is given, which every test does.
def random_obf_seed() -> long {
    let pid = syscall(hostos.nr(39));
    (clock_us() ^ (pid << 32) ^ heap_used())
};

def validate_obf(debug: bool, pack: bool, asm_only: bool, dump: bool,
        fix: bool, std_pack: str) -> void {
    if (obf.mode() == "off") {
        if (len(obf_map_path) > 0) {
            eprint("ycc: --ob-map needs --ob\n");
            exit(1);
        };
        if (obf.seed_set()) {
            eprint("ycc: --ob-seed needs --ob\n");
            exit(1);
        };
        if (obf_key_fd_flag >= 0) {
            eprint("ycc: --ob-key-fd needs --ob\n");
            exit(1);
        };
        return;
    };
    // There is one obfuscation level: full, with every layer at its strongest.
    // Lazy page touches in a cached object depend on the original literal size.
    if nativelib.strip_assert_source {
        eprintln("ycc: --strip-assert-source cannot combine with --ob"); exit(1)
    }
    if (debug) {
        eprint("ycc: -g cannot combine with --ob (symbols and line tables expose the layout)\n");
        exit(1);
    };
    if (target_is_kernel()) {
        eprint("ycc: --ob is not supported with --target=kernel\n");
        exit(1);
    };
    if (obf.seal_on() && pack) {
        eprint("ycc: --pack cannot combine with --ob\n");
        exit(1);
    };
    if (obf.seal_on() && asm_only) {
        eprint("ycc: --emit=asm cannot combine with --ob (no plaintext listing)\n");
        exit(1);
    };
    if (obf.seal_on() && dump) {
        eprint("ycc: --emit=source cannot combine with --ob\n");
        exit(1);
    };
    if (dump || fix || len(std_pack) > 0) {
        eprint("ycc: --ob applies to executable generation only\n");
        exit(1);
    };
    if (target_is_windows() && (len(obf_key_file_path) > 0 || obf_key_fd_flag >= 0)) {
        eprint("ycc: a PE seal uses the embedded key only (no --ob-key on --target=win)\n");
        exit(1);
    };
    if (obf_key_fd_flag >= 0 && len(obf_key_file_path) == 0) {
        eprint("ycc: --ob-key-fd needs --ob-key=PATH\n");
        exit(1);
    };
    if (len(obf_key_file_path) > 0) {
        let kt = (match (fs.read_text(obf_key_file_path)) { { value: v } => some(v), { error: _ } => none });
        let kb: [byte] = [];
        if (kt != none) { kb = bytes(kt!); };
        if (len(kb) < 16) {
            eprint("ycc: --ob-key: cannot read 16 bytes from '" + obf_key_file_path + "'\n");
            exit(1);
        };
        obf.set_external_key(seal.key_from_bytes(kb), obf_key_file_path);
    } else {
        obf.set_external_key(0, "");
    };
    obf.set_no_anti_debug(false);
    obf.set_key_fd(obf_key_fd_flag);
    obf.set_anti_debug(obf.mode() == "full");
    if (!obf.seed_set()) { obf.set_seed(random_obf_seed()); };
};

def build_args(cl: [str]) -> { dir: str, debug: bool, nowarn: bool, wlevel: long, std_src: bool, one: str, defines: [Define] } {
    let args = parse_cli_args([cl[0]] + cl[2:], true);
    if (diagnostic_json) { eprint("ycc: --diagnostics=json requires ycc check\n"); exit(1); };
    validate_obf(args.debug, args.pack, args.asm_only, args.dump, args.fix,
        args.std_pack);
    nasm.asm_map_enable(len(obf_map_path) > 0);
    if (len(args.out) > 0 || args.asm_only || args.dump || len(args.dump_stage) > 0
        || args.run || args.fix || len(args.emit) > 0
        || args.pack || len(args.std_pack) > 0 || args.timing) {
        eprint("ycc: " + cl[1] + " accepts executable build options only (see ycc --help)\n");
        exit(1);
    };
    if (len(args.files) > 1) {
        eprint("error: ycc " + cl[1] + " takes one project directory\n"); exit(1);
    };
    if (package_plan && (cl[1] != "build" || args.one != "")) {
        eprint("error: --build-plan requires a full project build\n"); exit(1);
    };
    let dir = if (len(args.files) == 0) { "." } else { args.files[0] };
    { dir: dir, debug: args.debug, nowarn: args.nowarn, wlevel: args.wlevel,
        std_src: args.std_src, one: args.one, defines: args.defines }
};

// One unit's text, resolved: its bare imports may name the packages
// `pkgs` and look in the source roots `roots` (native_resolve_pk).
def build_resolve(path: str, pkgs: [str], roots: [str], slot: str, cid: str, name: str) -> Resolved {
    let src = (match (fs.read_text(path)) { { value: v } => some(v), { error: _ } => none });
    if (src == none) {
        let msg = "cannot read file '" + path + "'";
        diagnostic_fatal("Y106", msg, "error: " + msg, path)
    }
    // A meta pass per unit: a block in package A cannot see package B, so each
    // unit gets its own generator.
    meta.meta_begin();
    nativelib.resolve_cached(src!, pkg.pk_dir_of(path), path, pkgs, roots, slot, cid, package_plan, name)
};

// The std units among `names`, in link order.
def std_order(names: [str]) -> [str] {
    // A program that links a library unit links what that unit imports too: a
    // unit is compiled and linked against the units before it (std_lib_deps),
    // and std_unit_names is already dependency-first. `names` is copied first --
    // arrays are references, and `+=` would grow the caller's resolution.
    let want: [str] = [];
    names.foreach((e) => {
        want += e;
    });
    let i = 0;
    while (i < len(want)) {
        let ds = nativelib.std_lib_deps(want[i]);
        ds.foreach((d) => {
            if (!pkg.pk_has(want, d)) { want += d; };
        });
        i = i + 1;
    };
    let all = nativelib.std_unit_names();
    let out: [str] = [];
    all.foreach((e) => {
        let nm: str = e;
        if (pkg.pk_has(want, nm)) { out += nm; }
    });
    out
};

// Origin coordinates are nonnegative 32-bit values. Feed the words directly
// rather than formatting and joining two decimal strings per source line.
def hash_coordinates(h: PkHash, xs: [long]) -> void {
    pkg.pk_mix(h, len(xs));
    for x in xs { pkg.pk_mix(h, x) }
};

// A dependency's factory can expose a type defined one or more levels
// below it. Follow the dependency-first graph backwards before loading
// objects in link order, including in a parallel worker.
def build_dependencies(direct: [str], pkgs: [PkNode]) -> [str] {
    let want = direct[:];
    let k = len(pkgs);
    while (k > 0) {
        k--;
        if (pkg.pk_has(want, pkgs[k].name)) { want += pkgs[k].deps; };
    };
    want
};

// Compile and hash the same canonical dependency closure in both the
// parent and the worker. Siblings must not add methods or type aliases.
def package_inputs(nr: Resolved, pkgs: [PkNode], units: [Unit], su: [Unit], imports: {str => [str]}) -> { std: [Unit], deps: [Unit] } {
    let reach = build_dependencies(nr.pkgs, pkgs);
    let needs = nr.std[:];
    let deps: [Unit] = [];
    for u in units {
        if u.name in reach {
            deps += u
            needs += imports[u.name]!
        }
    }
    let names = std_order(needs);
    let std: [Unit] = [];
    for u in su { if u.name in names { std += u } }
    { std, deps }
}

def build_key(cid: str, name: str, base: long, nr: Resolved, units: [Unit], ds: Defs, su: [Unit], wlevel: long, pack: str) -> str {
    let h = pkg.pk_hash_new();
    pkg.pk_hash_str(h, cid);
    pkg.pk_hash_str(h, name);
    pkg.pk_hash_str(h, base as str);
    pkg.pk_hash_str(h, wintgt.target_os());
    pkg.pk_hash_str(h, wintgt.target_arch());
    pkg.pk_hash_str(h, nativelib.gc_mode as str);
    pkg.pk_hash_str(h, hard.mask as str);
    pkg.pk_hash_str(h, nativelib.gc_stress as str);
    if nativelib.poison_enabled() { pkg.pk_hash_str(h, "poison") }
    pkg.pk_hash_str(h, allow_raw_flag as str);
    // The build's inputs are part of the key: a define or a meta argument
    // that changes must recompile even when the source text is the same.
    ds.names.foreach((n) => {
        pkg.pk_hash_str(h, n);
    });
    ds.values.foreach((v) => {
        pkg.pk_hash_str(h, v);
    });
    // The web stack changes the module's layout; the [web] files and defines
    // change what the bundle carries.
    if (target_is_web()) {
        pkg.pk_hash_str(h, "web-stack=" + web_stack_bytes as str);
        pkg.pk_hash_str(h, "web-files=" + web_get(web_cfg, "files", ""));
        pkg.pk_hash_str(h, "web-defines=" + web_get(web_cfg, "defines", ""));
    };
    pkg.pk_hash_str(h, nr.src);
    pkg.pk_hash_str(h, join(nr.imports, "\x00"));
    pkg.pk_mix(h, len(nr.ogen));
    for flag in nr.ogen { pkg.pk_mix(h, flag ? 1 : 0) }
    let o = nr.origin;
    pkg.pk_hash_str(h, o.nuser as str);
    hash_coordinates(h, o.scope.owners);
    for template in o.scope.templates { pkg.pk_hash_str(h, template) }
    pkg.pk_hash_str(h, join(o.files, "\n"));
    // Import directives disappear from the spliced text, but changing a
    // selection, alias or export list can change the resulting interface.
    pkg.pk_hash_str(h, join(o.mods, "\n"));
    foreach (b in o.scope.bindings) {
        pkg.pk_hash_str(h, b.owner as str + ":" + b.target as str + ":" + b.module + ":" + b.member + ":" + b.local);
        hash_coordinates(h, [b.line, b.col, b.member_col, b.file, b.source_line, b.alias ? 1 : 0]);
    };
    foreach (names in o.scope.public) { pkg.pk_hash_str(h, len(names) as str + ":" + join(names, ",")); };
    foreach (issue in o.scope.issues) { pkg.pk_hash_str(h, issue.msg); };
    hash_coordinates(h, o.file);
    hash_coordinates(h, o.line);
    pkg.pk_hash_str(h, join(nr.std, ","));
    let ps = nr.pkgs;
    pkg.pk_hash_str(h, join(ps, ","));
    pkg.pk_hash_str(h, "warn=" + wlevel as str);
    pkg.pk_hash_str(h, nativelib.std_generic_digest(nr.std, pack));
    for u in su {
        pkg.pk_hash_str(h, u.name)
        pkg.pk_hash_str(h, nativelib.unit_iface(u))
    }
    for u in units {
        if u.name in ps || u.exports.some(x => parser.method_key(x.name) != "" || parser.ctor_key(x.name) != "") {
            pkg.pk_hash_str(h, u.name)
            pkg.pk_hash_str(h, nativelib.unit_iface(u))
        }
    }
    pkg.pk_hash_text(h)
};

// Only the bundled std ties all runtime and library bytes to the compiler
// identity. Source builds, obfuscation and kernel IRQ state are not reusable.
def cache_eligible(pack: str) -> bool {
    use_cache && !cli_shared && pack != "" && obf.mode() == "off" && !target_is_kernel() && !target_is_web() && !target_is_macos()
};

def entry_fingerprint(cid: str, nr: Resolved, ds: Defs, debug: bool, wlevel: long, pack: str, deps: [Unit], std: [str]) -> str {
    let h = pkg.pk_hash_new();
    pkg.pk_hash_str(h, build_key(cid, "", 0, nr, [], ds, [], wlevel, pack));
    pkg.pk_hash_str(h, debug as str);
    if nativelib.strip_assert_source { pkg.pk_hash_str(h, "strip-assert-source") }
    pkg.pk_hash_str(h, optim.goal());
    pkg.pk_hash_str(h, res_subsystem as str);
    pkg.pk_hash_str(h, join(std, ","));
    // compile_entry observes even indirect initializers and whether a
    // dependency requires argv/environment initialization in _start.
    for u in deps {
        pkg.pk_hash_str(h, u.name);
        pkg.pk_hash_str(h, u.init);
        pkg.pk_hash_str(h, nativelib.unit_iface(u));
        pkg.pk_hash_str(h, nativelib.unit_argv(u) as str);
    }
    pkg.pk_hash_text(h)
};

def cached_image(path: str, key: str, nr: Resolved, nowarn: bool, bare: bool, name: str) -> { image: [byte], stats: str } {
    let text = match fs.read_text(path) { { value: v } => v, { error: _ } => "" };
    let hit = nativelib.image_unobj(text, key);
    if package_plan { eprint("plan " + name + " image " + (len(hit.image) > 0 ? "hit " : "miss ") + key + "\n") }
    if !nowarn && len(hit.warnings) > 0 { print_native_warnings(hit.warnings, nr.origin, bare) }
    { image: hit.image, stats: hit.stats }
};

def write_executable(path: str, image: [byte], cached: bool = false) -> void {
    // Preserve the output timestamp on a no-op build, but restore a deleted,
    // modified or non-executable destination from the validated image.
    if cached {
        let mode = match fs.mode(path, false) { { value: m } => m, { error: _ } => 0 };
        if (mode & 0o170777) == 0o100755 {
            if let { value: data } = fs.read(path, len(image)) {
                if data == image { return }
            }
        }
    }
    if fs.write(path, image, 493) is Err<io.Error> {
        eprint("error: writing '" + path + "' failed\n");
        exit(1);
    }
};

def run_native(file: str, image: [byte], prog: [str]) -> void {
    let av: [str] = [file];
    av += prog;
    let rr = meta.run_image(image, av, env.entries(), false);
    if !rr.ok { eprint("error: " + rr.err + "\n"); exit(1) }
    exit(rr.sig > 0 ? 128 + rr.sig : rr.status);
};

def plan_input(name: str, nr: Resolved, units: [Unit], deps: [str]) -> void {
    let origin = nr.origin;
    foreach (f in origin.files) { eprint("plan " + name + " source " + f + "\n"); };
    let std = nr.std;
    eprint("plan " + name + " std " + join(std, ",") + "\n");
    foreach (u in units) {
        if (pkg.pk_has(deps, u.name)) {
            let hash = pkg.pk_hash_new();
            pkg.pk_hash_str(hash, nativelib.unit_iface(u));
            eprint("plan " + name + " interface " + u.name + " " + pkg.pk_hash_text(hash) + "\n");
        };
    };
};

// Which of the packages `pkgs` (each after its dependencies) a unit
// importing `direct` links: those, and every package they import.
def build_reach(direct: [str], pkgs: [PkNode], nrs: [Resolved]) -> [bool] {
    let want: [str] = [];
    want += direct;
    let reach: [bool] = [];
    let k = 0;
    while (k < len(pkgs)) {
        reach += false;
        k++;
    };
    k = len(pkgs) - 1;
    while (k >= 0) {
        if (pkg.pk_has(want, pkgs[k].name)) {
            reach[k] = true;
            want += nrs[k].pkgs;
        }
        k--;
    };
    reach
};

// ── `ycc build`: compiling a ready level of packages in parallel ─────────
let BUILD_JOBS = 4;
// `s` quoted for sh (pkg.y's pk_q, which is not exported, does the same).
def build_q(s: str) -> str {
    "'" + join(split(s, "'"), "'\\''") + "'"
};

// This compiler's own path, resolved via the OS primitive (readlinkat on Linux,
// GetModuleFileNameW on Windows) rather than argv[0].
def self_exe() -> str {
    hostos.exe_path()
};

// Isolate compiler state per platform. Existing CLI overrides agree with
// every expanded pair, so forward all arguments (including option values).
def matrix_run_pairs(cmdline: [str]) -> void {
    let exe = self_exe();
    if (len(exe) == 0) {
        eprint("ycc: cannot locate the compiler executable for a build matrix\n");
        exit(1);
    };
    for p in matrix_pairs {
        let flags = [cmdline[1], "--matrix", "--target=" + p.target];
        if p.target != "web" { flags += "--arch=" + p.arch }
        match process.command(exe, flags + cmdline[2:]).run() {
            { value: st } => {
                if (st.signal > 0) { exit(128 + st.signal); };
                if (st.code != 0) { exit(if st.code < 0 { 1 } else { st.code }); };
            },
            { error: _ } => {
                eprint("ycc: cannot start a child compiler for " + p.target + "/" + p.arch + "\n");
                exit(1);
            }
        };
    };
};

// The flags a child needs to compile its package exactly as this run would.
def build_child_flags(debug: bool, nowarn: bool, wlevel: long, defines: [Define]) -> str {
    let out = " --optimize=" + optim.goal();
    if nativelib.strip_assert_source { out += " --strip-assert-source" }
    let gcm = if (nativelib.gc_stress) { "stress" }
        else if (nativelib.poison_enabled()) { "poison" }
        else if (nativelib.gc_mode == 0) { "auto" }
        else if (nativelib.gc_mode == 1) { "always" } else { "never" };
    out += " --gc=" + gcm;
    if (len(cli_harden) > 0) { out += " --harden=" + cli_harden; }
    if (package_locked) { out += " --locked"; };
    if (package_offline) { out += " --offline"; };
    if (!allow_raw_flag) { out += " --no-raw"; }
    else if (!allow_meta_flag) { out += " --no-meta"; };
    if (matrix_build) { out += " --matrix"; };
    out += " --target=" + res_target;
    if res_target == "linux" { out += " --arch=" + res_arch }
    if cli_diagnostics != "" { out += " --diagnostics=" + cli_diagnostics }
    if cli_color != "" { out += " --color=" + cli_color }
    // A child re-reads the manifest; the command line's --web (a stack
    // included) must travel with it.
    if (target_is_web()) {
        web_kv_list.foreach((kv) => {
            out += " --web " + build_q(kv);
        });
    };
    if (debug) { out += " -g"; };
    if (nowarn) { out += " --warnings=none"; }
    else { out += " --warnings=" + (wlevel == 0 ? "default" : wlevel == 1 ? "extra" : wlevel == 3 ? "heap" : "all") }
    // The child re-reads the manifest's [defines]; forwarding the command
    // line in its own order makes its precedence the same as this run's.
    defines.foreach((d) => {
        if (d.on) { out += " -D " + build_q(d.name + "=" + d.value); }
        else { out += " -U " + build_q(d.name); };
    });
    out
};

// Where `name` sits in the package order, or -1.
def pkg_index(pkgs: [PkNode], name: str) -> long {
    let at = -1;
    pkgs.foreach((e, i) => {
        if (e.name == name) { at = i; };
    });
    at
};

// Where a project's build output goes: DIR/build for Linux x64, and a
// target/arch directory for every other build, whose package objects are not
// the Linux x64 ones.  A multi-pair build keeps every pair under
// DIR/build/<target>-<arch>/, including the Linux x64 pair.
def build_dir(dir: str) -> str {
    let b = pkg.pk_join(dir, "build");
    if (matrix_build) { b + "/" + res_target + "-" + res_arch }
    else if (res_target != "linux") { b + "/" + res_target }
    else if (target_is_aarch64()) { b + "/linux-aarch64" }
    else { b }
};

def build_one(dir: str, one: str, debug: bool, nowarn: bool, wlevel: long, std_src: bool, defines: [Define]) -> void {
    let g = pkg.pk_load(dir, package_locked, package_offline);
    manifest_gc(g.gc);
    pick_hardening(g.harden);
    if (g.subsystem == "gui") { res_subsystem = 2; };
    heap { web_cfg = pkg.pk_web_merge(g.web, web_kv_list); };
    if (target_is_web()) { web_apply_stack(web_cfg); };
    let ds = defs_resolve(web_manifest_defines(g.defines, web_cfg), defines);
    set_meta_build("", "", ds, debug);
    let pkgs = g.pkgs;
    let odir = build_dir(dir) + "/obj";
    let target = pkg_index(pkgs, one);
    if (target < 0) {
        eprint("error: no package '" + one + "' in " + dir + "\n");
        exit(1);
    };
    let cid = pkg.pk_self_id();
    let pack = "";
    if (!std_src) { pack = self_pack(); };
    let want = build_dependencies(pkgs[target].deps, pkgs);
    let needs: [str] = [];
    let units: [Unit] = [];
    let imports: {str => [str]} = {};
    let resolved: {str => Resolved} = {};
    for k in 0..target + 1 {
        let p = pkgs[k];
        if k == target || p.name in want {
            let slot = cache_eligible(pack) ? odir + "/" + p.name : "";
            let dep = build_resolve(p.lib, p.deps, p.roots, slot, cid, p.name);
            resolved[p.name] = dep
            imports[p.name] = dep.std
            needs += dep.std
        }
    }
    let shelf: UnitShelf? = none;
    if cache_eligible(pack) { shelf = some(nativelib.unit_shelf(odir + "/units.ym", cid)) }
    let su = nativelib.std_units(std_order(needs), pack, shelf);
    for k in 0..target {
        let p = pkgs[k];
        if p.name in want {
            let dep = resolved[p.name]!;
            let inputs = package_inputs(dep, pkgs, units, su, imports);
            let key = build_key(cid, p.name, 5000000000 + k * 1000000000, dep, inputs.deps, ds, inputs.std, wlevel, pack);
            let ot = (match (fs.read_text(odir + "/" + p.name + ".yo")) { { value: v } => some(v), { error: _ } => none });
            if (ot == none) {
                eprint("error: package '" + p.name + "' was not compiled first\n");
                exit(1);
            };
            let uo = nativelib.unit_unobj(unwrap(ot), key, shelf);
            if (!uo.ok) {
                eprint("error: package '" + p.name + "' has no current object\n");
                exit(1);
            };
            units += uo.unit;
        };
    };
    let p = pkgs[target];
    let nr = resolved[p.name]!;
    let base = 5000000000 + target * 1000000000;
    let inputs = package_inputs(nr, pkgs, units, su, imports);
    let key = build_key(cid, p.name, base, nr, inputs.deps, ds, inputs.std, wlevel, pack);
    let build: FnBuild? = none;
    if shelf != none { build = some({ slot: odir + "/" + p.name, cid, name: p.name, plan: false }) }
    let r = nativelib.compile_package(nativelib.parse_resolved(lexer.tokenize(nr.src), nr), nr, p.name, base, wlevel, inputs.std, inputs.deps, build);
    if (!r.ok) {
        print_native_errors(r.errors, nr.origin, false);
        exit(1);
    };
    let op = odir + "/" + p.name + ".yo";
    if (!pkg.pk_publish(op, nativelib.unit_obj(r.unit, key, r.warnings, none))) {
        eprint("error: writing '" + op + "' failed\n");
        exit(1);
    };
};

def build_dispatch_level(dir: str, pkgs: [PkNode], odir: str, lo: long, hi: long, debug: bool, nowarn: bool, wlevel: long, std_src: bool, defines: [Define]) -> void {
    let n = 0;
    // --std=source has no pack, so a child would compile the std units from
    // source before its own package: far more than the package costs.
    if (use_cache && !std_src && hi - lo > 1) {
        let exe = self_exe();
        if (len(exe) > 0) {
            let flags = build_child_flags(debug, nowarn, wlevel, defines);
            let dirarg = "";
            if (dir != ".") { dirarg = " " + build_q(dir); };
            let wave: [str] = [];
            for k in lo..hi {
                let name = pkgs[k].name;
                if (!fs.exists(odir + "/" + name + ".yo")) { wave += name; };
            };
            let w = 0;
            while (w < len(wave)) {
                let take = len(wave) - w;
                if (take > BUILD_JOBS) { take = BUILD_JOBS; };
                let cmd = "";
                for c in 0..take {
                    let nm = wave[w + c];
                    if show_progress() { eprint("compiling " + nm + "\n") }
                    // quote the two paths, not the whole command: the flags and
                    // the directory are already quoted
                    cmd = cmd + build_q(exe) + " build --one " + build_q(nm) + flags + dirarg + " & ";
                    n++;
                };
                process.run(process.shell(cmd + "wait"));
                w += take;
            };
        };
    };
    n
};
def report_build(name: str, out: str, dir: str, started: long, total: long, encoded: str, fresh: bool,
        sources: [Resolved], entry: long, reach: [bool], hits: [bool]) -> void {
    if cli_quiet { return }
    // Redirected builds keep the stable progress log unless explicitly asked.
    if cli_stats == "" { eprintln("built ", out); return }
    let files: [str] = [];
    let compiled = fresh ? 0 : 1;
    let cached = fresh ? 1 : 0;
    if cli_stats == "breakdown" || cli_stats == "full" {
        files += sources[entry].origin.files;
        for i in 0..len(reach) {
            if !reach[i] { continue }
            files += sources[i].origin.files;
            if hits[i] { cached++ } else { compiled++ }
        }
    }
    let counts = stats.bs_source_counts(files);
    let s = stats.bs_decode(encoded, total);
    eprint(stats.bs_render(name, out, s, cli_stats, fresh, (clock_us() - started) / 1000,
        counts.files, counts.lines, compiled, cached, dir, dr_color_on(), dr_links_on(), DR_EDITOR))
}

def show_progress() -> bool {
    !cli_quiet && !project_check && (cli_verbose || (!cli_terminal && cli_stats == ""))
}

def build_project(dir: str, debug: bool, nowarn: bool, wlevel: long, std_src: bool, defines: [Define], run: bool, prog: [str]) -> void {
    let started = clock_us();
    let g = pkg.pk_load(dir, package_locked, package_offline, project_check);
    manifest_gc(g.gc);
    pick_hardening(g.harden);
    heap { web_cfg = pkg.pk_web_merge(g.web, web_kv_list); };
    if (target_is_web()) { web_apply_stack(web_cfg); };
    let ds = defs_resolve(web_manifest_defines(g.defines, web_cfg), defines);
    // Every unit this run resolves sees the same build: the manifest's
    // defines, then the command line (S15).
    set_meta_build("", "", ds, debug);
    // The manifest's obfuscation settings, unless the command line chose a
    // mode. `-g` would expose exactly the layout the mode hides.
    if (len(g.obf) > 0 && obf.mode() == "off") {
        if (debug) {
            eprint("error: -g cannot combine with obfuscation (symbols and line tables expose the layout)\n");
            exit(1);
        };
        pick_obf_mode(g.obf);
        if (len(g.obf_seed) > 0 && !obf.seed_set()) {
            let sv = g.obf_seed to long;
            if (sv == none) {
                eprint("error: y.toml: obfuscate_seed '" + g.obf_seed + "' is not a number\n");
                exit(1);
            };
            obf.set_seed(sv!);
        };
        if (len(obf_map_path) == 0 && len(g.obf_map) > 0) {
            obf_map_path = pkg.pk_join(dir, g.obf_map);
        };
        nasm.asm_map_enable(len(obf_map_path) > 0);
    } else if (len(g.obf) == 0 && len(g.obf_map) > 0) {
        eprint("error: y.toml: obfuscate_map needs obfuscate\n");
        exit(1);
    };
    hard.validate(obf.mode() != "off");
    // the manifest's `subsystem`
    if (res_subsystem == 0 && g.subsystem == "gui") { res_subsystem = 2; }
    let bins = g.bins;
    let pkgs = g.pkgs;
    if run {
        if res_target != hostos.os_name() || res_arch != hostos.arch() {
            eprintln("ycc: project run requires a host executable"); exit(1)
        }
        if len(bins) != 1 { bins = bins.filter(b => b.name == g.name) }
        if len(bins) != 1 { eprintln("ycc: run needs a single binary or one named ", g.name); exit(1) }
    }
    if (len(bins) == 0 && len(g.lib) == 0) {
        let file = pkg.pk_join(dir, "y.toml");
        let msg = "has no [bin] and no lib: nothing to build";
        diagnostic_fatal("Y106", msg, "error: " + file + " " + msg, file, 1, 1)
    }
    let bdir = build_dir(dir);
    let odir = bdir + "/obj";
    if !project_check {
        pkg.pk_mkdir(pkg.pk_join(dir, "build"));
        pkg.pk_mkdir(bdir);
        if use_cache { pkg.pk_mkdir(odir) }
    }
    let pack = std_src ? "" : self_pack();
    let cid = use_cache || package_plan ? pkg.pk_self_id() : "";
    let reuse = cache_eligible(pack);
    // every unit's text: the packages' (each importing its own
    // dependencies), then the bins' (the project's, and its lib)
    let nrs: [Resolved] = [];
    let imports: {str => [str]} = {};
    let k = 0;
    while (k < len(pkgs)) {
        let p = pkgs[k];
        nrs += build_resolve(p.lib, p.deps, p.roots, reuse ? odir + "/" + p.name : "", cid, p.name);
        imports[p.name] = nrs[k].std;
        k++;
    };
    let bdeps: [str] = [];
    bdeps += g.deps;
    if (len(g.lib) > 0) { bdeps += g.name; }
    let b = 0;
    while (b < len(bins)) {
        let name = bins[b].name;
        nrs += build_resolve(bins[b].path, bdeps, g.roots, reuse ? odir + "/" + name + ".yi" : "", cid, name);
        b++;
    };
    let needs: [str] = [];
    k = 0;
    while (k < len(nrs)) {
        needs += nrs[k].std;
        k++;
    };
    let shelf: UnitShelf? = none;
    if reuse { shelf = some(nativelib.unit_shelf(odir + "/units.ym", cid)) }
    let su = nativelib.std_units(std_order(needs), pack, shelf);
    if (package_plan) {
        eprint("plan compiler " + cid + "\n");
        eprint("plan target " + wintgt.target_os() + "/" + wintgt.target_arch() + "\n");
        let names = ds.names;
        eprint("plan meta defines " + join(names, ",") + "\n");
    };
    let units: [Unit] = [];
    let object_keys: [str] = [];
    let hits: [bool] = [];
    k = 0;
    while (k < len(pkgs)) {
        // A level: the longest run of packages from k that depend only on what
        // is already compiled (every dependency has the lower index). A level
        // wider than one package goes out to child compilers, and the loop
        // below then reads their objects (build_dispatch_level).
        let hi = k;
        let scanning = true;
        while (scanning && hi < len(pkgs)) {
            let deps = pkgs[hi].deps;
            let d = 0;
            let ready = true;
            while (d < len(deps)) {
                if (pkg_index(pkgs, deps[d]) >= k) { ready = false; };
                d++;
            };
            if (ready) { hi = hi + 1; } else { scanning = false; };
        };
        let existing: [bool] = [];
        let wave_start = k;
        if package_plan || (use_cache && (cli_stats == "breakdown" || cli_stats == "full")) {
            for i in k..hi { existing += fs.exists(odir + "/" + pkgs[i].name + ".yo"); };
        };
        build_dispatch_level(dir, pkgs, odir, k, hi, debug, nowarn, wlevel, std_src, defines);
        while (k < hi) {
            let p = pkgs[k];
            let nr = nrs[k];
            let base = 5000000000 + k * 1000000000;
            let inputs = package_inputs(nr, pkgs, units, su, imports);
            let key = use_cache ? build_key(cid, p.name, base, nr, inputs.deps, ds, inputs.std, wlevel, pack) : "";
            object_keys += key;
            let opath = odir + "/" + p.name + ".yo";
            let hit = false;
            let ot: str? = none;
            if use_cache { ot = match fs.read_text(opath) { { value: v } => some(v), { error: _ } => none } }
            if (ot != none) {
                let uo = nativelib.unit_unobj(unwrap(ot), key, shelf);
                if uo.ok {
                    units += uo.unit
                    hit = true
                    if !nowarn { print_native_warnings(uo.warnings, nr.origin, false) }
                }
            };
            if (package_plan) {
                let deps = nr.pkgs;
                plan_input(p.name, nr, units, deps);
                let pin = p.pin;
                if (pin.tree != "") { eprint("plan " + p.name + " git " + pin.commit + " " + pin.tree + "\n"); };
                let decision = if !use_cache { "disabled" } else if (hit) { if (existing[k - wave_start]) { "hit" } else { "built by worker" } }
                    else if (ot == none) { "miss (no object)" } else { "miss (incompatible or invalid object)" };
                eprint("plan " + p.name + " cache " + decision + " " + key + "\n");
            };
            hits += hit && (!len(existing) || existing[k - wave_start]);
            if !hit {
                if show_progress() { eprint("compiling " + p.name + "\n") }
                let build: FnBuild? = none;
                if reuse { build = some({ slot: odir + "/" + p.name, cid, name: p.name, plan: package_plan }) }
                let ast = nativelib.parse_resolved(lexer.tokenize(nr.src), nr);
                let r = if project_check {
                    nativelib.check_package(ast, nr, p.name, base, wlevel, inputs.std, inputs.deps)
                } else { nativelib.compile_package(ast, nr, p.name, base, wlevel, inputs.std, inputs.deps, build) };
                if (!r.ok) {
                    print_native_errors(r.errors, nr.origin, false);
                    exit(1);
                };
                if (!nowarn) {
                    print_native_warnings(r.warnings, nr.origin, false);
                };
                if (use_cache && !pkg.pk_publish(opath, nativelib.unit_obj(r.unit, key, r.warnings, shelf))) {
                    eprint("error: writing '" + opath + "' failed\n");
                    exit(1);
                };
                units += r.unit;
            };
            k++;
        };
    };
    if let some(table) = shelf { nativelib.unit_save(table) }
    b = 0;
    while (b < len(bins)) {
        let bn = bins[b];
        let nr = nrs[len(pkgs) + b];
        let reach = build_reach(nr.pkgs, pkgs, nrs);
        let linked: [Unit] = [];
        let linked_keys: [str] = [];
        let lneeds: [str] = [];
        lneeds += nr.std;
        k = 0;
        while (k < len(pkgs)) {
            if (reach[k]) {
                linked += units[k];
                linked_keys += object_keys[k];
                lneeds += nrs[k].std;
            }
            k++;
        };
        let lstd = std_order(lneeds);
        if (package_plan) {
            let deps: [str] = [];
            foreach (u in linked) { deps += u.name; };
            plan_input(bn.name, nr, linked, deps);
            eprint("plan " + bn.name + " link std " + join(lstd, ",") + "\n");
        };
        let bstd: [Unit] = [];
        k = 0;
        while (k < len(su)) {
            let su1 = su[k];
            if (pkg.pk_has(lstd, su1.name)) { bstd += su1; }
            k++;
        };
        if project_check {
            let ast = nativelib.parse_resolved(lexer.tokenize(nr.src), nr);
            let checked = nativelib.emit_program(ast, nr, false, wlevel, bstd, linked, true, false, none);
            if !checked.ok { print_native_errors(checked.errors, nr.origin, false); exit(1) }
            if !nowarn { print_native_warnings(checked.warnings, nr.origin, false) }
            b++;
            continue
        }
        let outp = bdir + "/" + bn.name;
        if target_is_windows() { outp += ".exe" }
        let slot = odir + "/" + bn.name;
        let entry_key = "";
        let image_key = "";
        let saved = "";
        if cache_eligible(nativelib.arch_pack) {
            let fingerprint = entry_fingerprint(cid, nr, ds, debug, wlevel, pack, linked, lstd);
            // A private body change can reuse the entry IR but must relink.
            image_key = fingerprint + ":" + join(linked_keys, ",");
            let cached = cached_image(slot + ".yi", image_key, nr, nowarn, false, bn.name);
            let image = cached.image;
            if len(image) > 0 {
                if package_plan {
                    let deferred = bstd.all(u => u.pending != none) && linked.all(u => u.pending != none);
                    eprintln("plan ", bn.name, " materialize ", deferred ? "skipped" : "already loaded")
                }
                write_executable(outp, image, true);
                if run { run_native(outp, image, prog) }
                report_build(bn.name, outp, dir, started, len(image), cached.stats, true, nrs, len(pkgs) + b, reach, hits);
                b++;
                continue;
            }
            // Without separately compiled dependencies there is no relink
            // case: the complete image covers every reusable entry.
            if len(linked) > 0 {
                entry_key = fingerprint;
                saved = match fs.read_text(slot + ".ye") { { value: v } => v, { error: _ } => "" };
            }
        } else if package_plan { eprint("plan " + bn.name + " image disabled\n") }
        nativelib.unit_materialize(bstd);
        nativelib.unit_materialize(linked);
        let build: FnBuild? = none;
        if image_key != "" { build = some({ slot: slot + ".yi", cid, name: bn.name, plan: package_plan }) }
        let publish: [str] = [];
        // Preserve zero-byte source markers through relaxation for ELF size
        // attribution. The assembler still writes debug sections only for -g.
        let locations = debug || (res_target == "linux" && obf.mode() == "off");
        let r = nativelib.project_entry(nr, locations, wlevel, bstd, linked, entry_key, saved, publish, build);
        if entry_key != "" && package_plan {
            eprint("plan " + bn.name + " entry " + (len(publish) == 0 && r.ok ? "hit" : "miss") + "\n");
        }
        if (!r.ok) {
            print_native_errors(r.errors, nr.origin, false);
            exit(1);
        }
        if (!nowarn) {
            print_native_warnings(r.warnings, nr.origin, false);
        };
        print_obf_report();
        if target_is_macos() {
            write_macos_project(outp, r.asm);
            if !cli_quiet { eprintln("built ", outp) }
            b++;
            continue;
        }
        nasm.asm_collect_stats(locations);
        let ab = assemble_for_target(r.asm, debug, r.seal);
        if (!ab.ok) {
            eprint("error: assemble: " + ab.error + "\n");
            exit(1);
        }
        write_obf_map();
        let encoded = target_is_web() ? "" : nasm.asm_size_stats();
        if image_key != "" {
            if len(publish) > 0 { pkg.pk_publish(slot + ".ye", publish[0]); }
            pkg.pk_publish(slot + ".yi", nativelib.image_obj(ab.bytes, image_key, r.warnings, encoded));
        }
        if (target_is_web()) {
            // D10: build/web/NAME/ is the site, build/web/bin/NAME the Bun
            // launcher, and [web] single = "true" adds build/web/NAME.html.
            let site = outp;
            if (!write_web_page(site, bn.name, g.name, ab.bytes, web_cfg, dir)) { exit(1); };
            if (!write_web_launcher(bdir + "/bin/" + bn.name, bn.name)) {
                eprint("error: writing '" + bdir + "/bin/" + bn.name + "' failed\n");
                exit(1);
            };
            if (web_get(web_cfg, "single", "false") == "true") {
                let hp = bdir + "/" + bn.name + ".html";
                if (!write_web_html(hp, bn.name, g.name, ab.bytes, web_cfg, dir)) { exit(1); };
            };
        } else {
            write_executable(outp, ab.bytes);
            if run { run_native(outp, ab.bytes, prog) }
        };
        report_build(bn.name, outp, dir, started, len(ab.bytes), encoded, false, nrs, len(pkgs) + b, reach, hits);
        b++;
    };
    if project_check && !cli_quiet && !diagnostic_json {
        eprintln("  Checked ", g.name, " · ", len(nrs), len(nrs) == 1 ? " unit" : " units", " · ", (clock_us() - started) / 1000, "ms")
    }
};

def dump_source(src: str, origin: Origin, stds: [str]) -> void {
    foreach (m in stds) {
        if (!(m in ["prelude", "str", "rt"])) { print("import std." + m + ";\n"); };
    };
    let lines = split(src, "\n");
    let prev = "\x01none";
    lines.foreach((l, i) => {
        let at = nativelib.origin_at(origin, i + 1, false);
        if (at == prev) {
            print(l + "\n");
        } else {
            print(l + "\t// " + at + "\n");
            prev = at;
        };
    });
};

def write_obf_map() -> void {
    if (len(obf_map_path) == 0) { return; };
    let h = "# ycc obfuscation map\n" +
        "build=" + obf.build_id() as str + "\n" +
        "mode=" + obf.mode() + "\n" +
        "seed=" + obf.seed_value() as str + "\n" +
        nasm.asm_map_text();
    if (!(match (fs.write_text(obf_map_path, h)) { { value: _ } => true, { error: _ } => false })) {
        eprint("error: writing '" + obf_map_path + "' failed\n");
        exit(1);
    };
};

def print_obf_report() -> void {
    if (obf_report_flag) {
        obf.report().foreach((l) => {
            eprint(l + "\n");
        });
    };
};


// ── the writer seam (S1) ─────────────────────────────────────────────────
// The Apple SDK and linker stay on the Mac. Emit a self-contained directory
// so cross-compilation does not require Xcode, a second ycc or a checkout.
def write_macos_project(dir: str, parts: [nasm.LinkPart]) -> void {
    let listing = nasm.a64_listing(parts, false);
    if !listing.ok { eprintln("error: assemble: " + listing.error); exit(1); }
    if (fs.make_dirs(dir) is Err<io.Error>) && !fs.is_dir(dir) {
        eprintln("error: creating '" + dir + "' failed"); exit(1);
    }
    if fs.write_text(dir + "/program.s", listing.text) is Err<io.Error> {
        eprintln("error: writing '" + dir + "/program.s' failed"); exit(1);
    }
    for name in nativelib.macos_asset_names() {
        let path = "c/" + name;
        let text = nativelib.pack_entry(nativelib.arch_pack, path);
        if text == "" { text = match fs.read_text("src/" + path) { { value: v } => v, { error: _ } => "" }; }
        if text == "" || fs.write_text(dir + "/" + name, text) is Err<io.Error> {
            eprintln("error: cannot install macOS host '" + name + "' in " + dir); exit(1);
        }
    }
}

def assemble_for_target(parts: [nasm.LinkPart], debug: bool, seal_key: long) -> AsmOutI {
    if (target_is_web()) {
        // The writer's tables live for the compile (module-level state), so
        // its allocations are process-lifetime, not an arena's.
        let wr: AsmOutI = { ok: false, bytes: [], error: "web writer did not run", times: [], items: 0 };
        heap {
            wr = wasmlink.wasm_assemble(parts, debug, web_stack_bytes, false);
        };
        wr
    } else {
        let r = nasm.ycc_assemble(parts, debug, seal_key);
        { ok: r.ok, bytes: r.bytes, error: r.error, times: r.times, items: r.items }
    }
};

// The directory of the web host's files when they are on disk: $YHOST names
// its yhost.js, else the checkout, else beside the compiler. "" when they are
// not, which is how an installed compiler runs: its std pack carries them.
def web_asset_dir() -> str {
    if let some(host) = env.get("YHOST") { return web_dir_of(host); };
    if (fs.exists("src/web/yhost.js")) { return "src/web"; };
    let exe = self_exe();
    if (len(exe) > 0) {
        let dir = web_dir_of(exe);
        if (fs.exists(dir + "/src/web/yhost.js")) { return dir + "/src/web"; };
        if (fs.exists(dir + "/yhost.js")) { return dir; };
    };
    ""
};

def web_dir_of(path: str) -> str {
    if (path == "") { return ""; };
    let cut = last_index_of(path, "/");
    if (cut < 0) { "." } else { path[:cut] }
};

// The host file `name`, or none. An empty $YHOST is a compiler with no host
// at all, for the tests of the messages that says so.
def web_asset(name: str) -> str? {
    let dir = web_asset_dir();
    if (dir != "") { return (match (fs.read_text(dir + "/" + name)) { { value: v } => some(v), { error: _ } => none }); };
    if (env.get("YHOST") != none) { return none; };
    let text = nativelib.pack_entry(self_pack(), "web/" + name);
    if (text == "") { none } else { some(text) }
};

// execve needs a path. Bun is often installed in a per-user bin directory.
def web_bun_path() -> str {
    let name = env.get("BUN") ?? "bun";
    if !len(name) { return "" }
    let dirs = name.contains("/") ? [""] : (env.get("PATH") ?? "/usr/local/bin:/usr/bin:/bin").split(":");
    for dir in dirs {
        let file = len(dir) ? dir + "/" + name : name;
        if fs.is_file(file) {
            if let { value: mode } = fs.mode(file) {
                if mode & 0o111 { return file }
            }
        }
    }
    ""
};

// The current environment, as the NUL-separated strings execve takes.
def web_environ() -> [[byte]] {
    let out: [[byte]] = [];
    let text = (match (fs.read_text("/proc/self/environ")) { { value: v } => some(v), { error: _ } => none });
    if (text != none) {
        let t = unwrap(text);
        let parts = split(t, "\x00");
        let i = 0;
        while (i < len(parts)) {
            let p = parts[i];
            if (len(p) > 0) {
                let b = bytes(p);
                b += 0;
                out += [b];
            };
            i++;
        };
    };
    out
};

def web_cstrs(items: [[byte]]) -> [long] {
    let ps: [long] = [];
    let i = 0;
    while (i < len(items)) {
        let it = items[i];
        ps += ptr_addr(&it[0]);
        i++;
    };
    ps += 0;
    ps
};

// ycc run --target=web: write the module into a temporary directory and run
// Bun on the host (D10); the child inherits our stdio and environment.
def run_web_module(module: [byte], prog: [str]) -> long {
    let bun = web_bun_path();
    if bun == "" {
        eprint("ycc: running a web program needs Bun (set BUN=/path/to/bun)\n");
        return 1;
    }
    if web_asset("yhost.js") == none {
        eprint("ycc: cannot find src/web/yhost.js to run the program\n");
        return 1;
    };
    let code = 0;
    let tmp = "/tmp";
    let te = env.get("TMPDIR");
    if (te != none) { if (len(unwrap(te)) > 0) { tmp = unwrap(te); }; };
    let pid = syscall(hostos.nr(39));
    let dir = tmp + "/yccweb-" + pid as str;
    if ((fs.make_dir(dir, 448) is Err<io.Error>)) {
        eprint("ycc: cannot make a temporary directory for the web run ('" + dir + "')\n");
        return 1;
    };
    let wpath = dir + "/prog.wasm";
    // Bun reads its modules from files: the ones on disk, or the pack's
    let host = web_asset_dir();
    let copied = host != "";
    if (!copied) { host = dir + "/host"; copied = web_copy_bun_host(host); };
    host += "/yhost.js";
    if (!copied || !(match (fs.write(wpath, module, 420)) { { value: _ } => true, { error: _ } => false })) {
        eprint("ycc: writing '" + dir + "' failed\n");
        fs.remove_all(dir);
        return 1;
    };
    region {
    let av: [[byte]] = [];
    let args: [str] = [bun, host, "run", wpath];
    args += prog;
    let i = 0;
    while (i < len(args)) {
        let b: [byte] = [];
        let k = 0;
        while (k < len(args[i])) { b += args[i][k]; k++; };
        b += 0;
        av += [b];
        i++;
    };
    let envs = web_environ();
    let pid2 = syscall(hostos.nr(57), 17, 0, 0, 0, 0);
    if (pid2 == 0) {
        let ap = web_cstrs(av);
        let ep = web_cstrs(envs);
        syscall(hostos.nr(59), &av[0][0], &ap[0], &ep[0]);
        exit(127);
    };
    let ws: [byte; 8] = [0; 8];
    syscall(hostos.nr(61), pid2, &ws[0], 0, 0, 0);
    let status = ws[0] | (ws[1] << 8);
    let low = status % 128;
    if (low == 0) { code = (status / 256) % 256; } else { code = 128 + low; };
    };
    fs.remove_all(dir);
    code
};

// ── the web site (D10, S13, W5) ─────────────────────────────────────────
// One module plus the host files, a config JSON the page reads, the [web]
// files as files.bin (Appendix C), and either index.html from src/web/page.html
// or one self-contained .html.  The template's four placeholders are
// {{TITLE}}, {{CONFIG}}, {{HOST}} and {{MODULE}}.

type WebJs = { names: [str], texts: [str] };

def web_get(cfg: [str], key: str, dflt: str) -> str {
    let v = pkg.pk_web_get(cfg, key);
    if (v == none) { dflt } else { unwrap(v) }
};

// [web] stack and --web=stack: the command line wins over the manifest.
// [defines], then [web] defines when the target is web (S15's middle rung).
def web_manifest_defines(base: [str], cfg: [str]) -> [str] {
    let out: [str] = [];
    foreach (d in base) { out += d; };
    if (target_is_web()) {
        let wd = pkg.pk_web_get(cfg, "defines");
        if (wd != none) {
            foreach (p in pkg.pk_web_items(unwrap(wd))) { out += p; };
        };
    };
    out
};

def web_apply_stack(cfg: [str]) -> void {
    let v = pkg.pk_web_get(cfg, "stack");
    if (v == none) { return; };
    let n = pkg.pk_web_size(unwrap(v));
    if (n > 0) { web_stack_bytes = n; };
};

def web_hex4(c: long) -> str {
    let d = "0123456789abcdef";
    chr(d[(c >> 12) & 15]) + chr(d[(c >> 8) & 15]) + chr(d[(c >> 4) & 15]) + chr(d[c & 15])
};

// A JSON string literal.  <, > and & are escaped too, so a value can never
// close the page's <script type="application/json"> element.
def web_json_str(s: str) -> str {
    let parts: [str] = [];
    for i in 0..len(s) {
        let c = s[i];
        if (c == 34) { parts += "\\\""; }
        else if (c == 92) { parts += "\\\\"; }
        else if (c == 10) { parts += "\\n"; }
        else if (c == 9) { parts += "\\t"; }
        else if (c == 13) { parts += "\\r"; }
        else if (c < 32 || c == 60 || c == 62 || c == 38) { parts += "\\u" + web_hex4(c); }
        else { parts += chr(c); };
    };
    "\"" + join(parts, "") + "\""
};

def web_json_arr(xs: [str]) -> str {
    let parts: [str] = [];
    foreach (x in xs) { parts += web_json_str(x); };
    "[" + join(parts, ",") + "]"
};

// "K=V" pairs (env, defines) as a JSON object.
def web_json_obj(pairs: [str]) -> str {
    let parts: [str] = [];
    foreach (p in pairs) {
        let eq = index_of(p, "=");
        if (eq > 0) { parts += web_json_str(p[:eq]) + ":" + web_json_str(p[eq + 1:]); };
    };
    "{" + join(parts, ",") + "}"
};

// The page's config: every S13 key with its default, then the three the
// writer supplies (the module URL, the bundle URL and the program's name).
def web_config_json(cfg: [str], name: str, id: str, module_url: str, files_bin: str, module_b64: str, files_b64: str) -> str {
    let files = pkg.pk_web_items(web_get(cfg, "files", ""));
    let args = pkg.pk_web_items(web_get(cfg, "args", ""));
    let envs = pkg.pk_web_items(web_get(cfg, "env", ""));
    let defs = pkg.pk_web_items(web_get(cfg, "defines", ""));
    "{\"title\":" + web_json_str(web_get(cfg, "title", name))
        + ",\"id\":" + web_json_str(web_get(cfg, "id", id))
        + ",\"start\":" + web_json_str(web_get(cfg, "start", "auto"))
        + ",\"canvas\":" + web_json_str(web_get(cfg, "canvas", "fixed"))
        + ",\"zoom\":" + web_json_str(web_get(cfg, "zoom", "1"))
        + ",\"smooth\":" + web_json_str(web_get(cfg, "smooth", "false"))
        + ",\"console\":" + web_json_str(web_get(cfg, "console", "auto"))
        + ",\"persist\":" + web_json_str(web_get(cfg, "persist", "home"))
        + ",\"files\":" + web_json_arr(files)
        + ",\"args\":" + web_json_arr(args)
        + ",\"url_args\":" + web_json_str(web_get(cfg, "url_args", "true"))
        + ",\"env\":" + web_json_obj(envs)
        + ",\"stack\":" + web_json_str(web_get(cfg, "stack", web_stack_bytes as str))
        + ",\"pause_hidden\":" + web_json_str(web_get(cfg, "pause_hidden", "true"))
        + ",\"single\":" + web_json_str(web_get(cfg, "single", "false"))
        + ",\"template\":" + web_json_str(web_get(cfg, "template", ""))
        + ",\"defines\":" + web_json_obj(defs)
        + ",\"name\":" + web_json_str(name)
        + ",\"module\":" + web_json_str(module_url)
        + ",\"files_bin\":" + web_json_str(files_bin)
        + ",\"module_base64\":" + web_json_str(module_b64)
        + ",\"files_base64\":" + web_json_str(files_b64)
        + "}"
};

def web_template_text(cfg: [str], base: str) -> str? {
    // [web] template first, then $YWEB_PAGE, then the host's own page.html
    let t = web_get(cfg, "template", "");
    let p = t;
    if (len(t) > 0 && t[:1] != "/") { p = pkg.pk_join(base, t); };
    let page = env.get("YWEB_PAGE");
    if (len(t) == 0 && page != none) { p = unwrap(page); };
    if (len(p) == 0) {
        let own = if (page == none) { web_asset("page.html") } else { none };
        if (own == none) { eprint("ycc: cannot find src/web/page.html to write the page\n"); };
        return own;
    };
    let text = (match (fs.read_text(p)) { { value: v } => some(v), { error: _ } => none });
    if (text == none) {
        eprint("ycc: cannot read the page template '" + p + "'\n");
        return none;
    };
    text
};

// The browser entry the page loads: page.js, unless $YWEB_ENTRY names another.
def web_entry() -> str {
    if let some(e) = env.get("YWEB_ENTRY") { if (e != "") { return e; }; };
    "page.js"
};

// Host-side filesystem helpers for the site writer.
def web_ext(p: str) -> str {
    let b = p;
    let cut = last_index_of(b, "/");
    if (cut >= 0) { b = b[cut + 1:]; };
    let dot = last_index_of(b, ".");
    if (dot <= 0) { "" } else { b[dot + 1:] }
};

def web_mode(path: str) -> long {
    let st: [byte; 160] = [0; 160];
    let r = syscall(hostos.nr(262), -100, path, &st[0], 0);
    if (r != 0) { -1 } else {
        let at = if (hostos.is_arm()) { 16 } else { 24 };
        st[at] | (st[at + 1] << 8) | (st[at + 2] << 16) | (st[at + 3] << 24)
    }
};

def web_read_bytes(path: str) -> [byte]? {
    (match (fs.read(path)) { { value: v } => some(v), { error: _ } => none })
};

// The names in a directory, sorted, or none.  Linux's struct linux_dirent64:
// u64 ino, u64 off, u16 reclen, u8 type, name at 19.
def web_list_dir(path: str) -> [str]? {
    let fd = syscall(hostos.nr(257), -100, path, 65536, 0);
    if (fd < 0) { return none; };
    let buf: [byte; 32768] = [0; 32768];
    let names: [str] = [];
    let go = true;
    while (go) {
        let n = syscall(hostos.nr(217), fd, &buf[0], 32768);
        if (n <= 0) { go = false; } else {
            let off = 0;
            while (off + 19 <= n) {
                let reclen = buf[off + 16] | (buf[off + 17] << 8);
                if (reclen <= 0) { off = n; } else {
                    let e = off + 19;
                    while (e < off + reclen && buf[e] != 0) { e++; };
                    let nm = from_bytes(buf[off + 19:e]);
                    if (nm != "." && nm != "..") { names += nm; };
                    off += reclen;
                };
            };
        };
    };
    syscall(hostos.nr(3), fd);
    some(web_sort(names))
};

def web_sort(xs: [str]) -> [str] {
    let out: [str] = [];
    foreach (x in xs) {
        let j = len(out);
        out += "";
        while (j > 0 && x < out[j - 1]) {
            out[j] = out[j - 1];
            j--;
        };
        out[j] = x;
    };
    out
};

// Every regular file under one [web] files entry, as a path relative to the
// package directory.  Directories are recursive; symlinks are followed.
def web_walk(abs: str, rel: str, out: [str]) -> void {
    if (fs.is_dir(abs)) {
        let names = web_list_dir(abs);
        if (names == none) {
            eprint("ycc: [web] files: cannot read the directory '" + abs + "'\n");
            exit(1);
        };
        foreach (n in unwrap(names)) { web_walk(abs + "/" + n, rel + "/" + n, out); };
    } else if (fs.is_file(abs)) {
        out += rel;
    } else {
        eprint("ycc: [web] files: '" + abs + "' is not a file or a directory\n");
        exit(1);
    };
};

def web_collect_files(cfg: [str], base: str) -> [str] {
    let out: [str] = [];
    foreach (p in pkg.pk_web_items(web_get(cfg, "files", ""))) {
        let rel = pkg.pk_clean(p);
        web_walk(pkg.pk_join(base, rel), rel, out);
    };
    web_sort(out)
};

def web_put_u32(b: [byte], v: long) -> [byte] {
    let out = b;
    for i in 0..4 { out += ((v >> (i * 8)) & 255) as byte; };
    out
};

def web_put_u64(b: [byte], v: long) -> [byte] {
    let out = b;
    for i in 0..8 { out += ((v >> (i * 8)) & 255) as byte; };
    out
};

// Appendix C: "YWFS1\n", count u32, then path_len u32, path, mode u32,
// size u64, bytes.  Sorted by path, so the archive is deterministic.
def web_bundle_bytes(files: [str], base: str) -> [byte] {
    let out: [byte] = bytes("YWFS1\n");
    out = web_put_u32(out, len(files));
    foreach (rel in files) {
        let path = pkg.pk_join(base, rel);
        let data = web_read_bytes(path);
        if (data == none) {
            eprint("ycc: [web] files: cannot read '" + path + "'\n");
            exit(1);
        };
        let d = unwrap(data);
        let pb = bytes(rel);
        out = web_put_u32(out, len(pb));
        out += pb;
        let m = web_mode(path);
        if (m < 0) { m = 420; };
        out = web_put_u32(out, m & 4095);
        out = web_put_u64(out, len(d));
        out += d;
    };
    out
};

// RFC 4648 base64 with padding: a single-file page embeds the module and the
// bundle as data: URLs.
def web_b64(b: [byte]) -> str {
    let tab = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let parts: [str] = [];
    let chunk = "";
    let i = 0;
    while (i + 2 < len(b)) {
        let n = b[i] * 65536 + b[i + 1] * 256 + b[i + 2];
        chunk += chr(tab[(n >> 18) & 63]) + chr(tab[(n >> 12) & 63])
            + chr(tab[(n >> 6) & 63]) + chr(tab[n & 63]);
        if (len(chunk) >= 4096) { parts += chunk; chunk = ""; };
        i += 3;
    };
    let r = len(b) - i;
    if (r == 1) {
        let n = b[i] * 65536;
        chunk += chr(tab[(n >> 18) & 63]) + chr(tab[(n >> 12) & 63]) + "==";
    } else if (r == 2) {
        let n = b[i] * 65536 + b[i + 1] * 256;
        chunk += chr(tab[(n >> 18) & 63]) + chr(tab[(n >> 12) & 63])
            + chr(tab[(n >> 6) & 63]) + "=";
    };
    parts += chunk;
    join(parts, "")
};

// The host's ES modules, each with its sibling imports rewritten to the
// import-map names the inline page creates (yweb:NAME).
def web_host_js() -> WebJs {
    let names: [str] = [];
    let texts: [str] = [];
    foreach (n in nativelib.web_asset_names()) {
        if (web_ext(n) == "js") { names += n; };
    };
    foreach (n in names) {
        let text = web_asset(n) ?? "";
        foreach (dep in names) {
            text = text.replace("\"./" + dep + "\"", "\"yweb:" + dep + "\"");
            text = text.replace("'./" + dep + "'", "'yweb:" + dep + "'");
        };
        texts += text;
    };
    { names: names, texts: texts }
};

// The inline host: a classic script makes one Blob URL per module and adds
// the import map, then a module script imports the entry.  Blob URLs keep one
// instance per module, so the host's state is shared as in the site.
def web_inline_host(entry: str) -> str {
    let js = web_host_js();
    let parts: [str] = [];
    parts += "<script>\nconst YWEB_SRC = {";
    for i in 0..len(js.names) {
        parts += web_json_str(js.names[i]) + ":" + web_json_str(web_b64(bytes(js.texts[i]))) + ",";
    };
    parts += "};\n";
    parts += "const YWEB_URLS = {};\n";
    parts += "for (const name in YWEB_SRC) {\n";
    parts += "  const bin = atob(YWEB_SRC[name]);\n";
    parts += "  const bytes = new Uint8Array(bin.length);\n";
    parts += "  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);\n";
    parts += "  YWEB_URLS['yweb:' + name] = URL.createObjectURL(new Blob([bytes], {type: 'text/javascript'}));\n";
    parts += "}\n";
    parts += "const im = document.createElement('script');\n";
    parts += "im.type = 'importmap';\n";
    parts += "im.textContent = JSON.stringify({imports: YWEB_URLS});\n";
    parts += "document.head.appendChild(im);\n";
    parts += "</script>\n";
    parts += "<script type=\"module\">import \"yweb:" + entry + "\";</script>";
    join(parts, "")
};

def web_html_escape(s: str) -> str {
    let t = s;
    t = t.replace("&", "&amp;");
    t = t.replace("<", "&lt;");
    t = t.replace(">", "&gt;");
    t = t.replace("\"", "&quot;");
    t
};

// The four placeholders.  HOST and MODULE go first, so a user value that
// happens to contain a placeholder is never rescanned.
def web_fill(t: str, title: str, cfg: str, host: str, module_url: str) -> str {
    let h = t;
    h = h.replace("{{HOST}}", host);
    h = h.replace("{{MODULE}}", web_html_escape(module_url));
    h = h.replace("{{TITLE}}", title);
    h = h.replace("{{CONFIG}}", cfg);
    h
};

// A single-file page has no sibling page.css: put it in a <style> where the
// template links it.
def web_inline_css(html: str) -> str {
    let css = web_asset("page.css");
    let pos = last_index_of(html, "page.css");
    if (css == none || pos < 0) { return html; };
    let s = pos;
    while (s > 0 && html[s:s + 5] != "<link") { s--; };
    if (html[s:s + 5] != "<link") { return html; };
    let e = index_of(html[pos:], ">");
    if (e < 0) { return html; };
    e += pos;
    html[:s] + "<style>\n" + unwrap(css) + "\n</style>" + html[e + 1:]
};

// The Bun launcher's host: yhost.js and the modules it imports, in one
// private directory.  The browser site no longer needs them; they are here
// only so build/web/bin/NAME is self-contained.
def web_copy_bun_host(dir: str) -> bool {
    if ((fs.make_dirs(dir) is Err<io.Error>) && !fs.is_dir(dir)) { return false; };
    let ok = true;
    foreach (n in nativelib.web_asset_names()) {
        if (web_ext(n) == "js") {
            let text = web_asset(n);
            ok = ok && text != none && (match (fs.write_text(dir + "/" + n, text ?? "")) { { value: _ } => true, { error: _ } => false });
        };
    };
    ok = ok && (match (fs.write_text(dir + "/package.json", "{\"type\":\"module\"}\n")) { { value: _ } => true, { error: _ } => false });
    ok
};

// Remove the files an earlier site writer left beside the page (the host
// modules were siblings before they became one inline module, and page.css
// used to be a sibling too).  A rebuild must not leave them looking live.
def web_clean_site(dir: str) -> void {
    foreach (n in ["abi.js", "audio.js", "bytes.js", "core.js", "gui.js", "memfs.js",
            "page.js", "sched.js", "store.js", "vfs.js", "web.js", "yhost.js",
            "package.json", "page.css", "files.bin"]) {
        fs.remove_file(dir + "/" + n);
    };
};

// A web compile writes the site: the page and the module.  The host is inline in
// index.html (one file, no eleven sibling modules) and the page's stylesheet
// is inline too; NAME.wasm and an optional files.bin are the only siblings.
def write_web_page(dir: str, name: str, id: str, module: [byte], cfg: [str], base: str) -> bool {
    if (web_asset("yhost.js") == none) {
        eprint("ycc: cannot find src/web/yhost.js to write the page\n");
        return false;
    };
    let tmpl = web_template_text(cfg, base);
    if (tmpl == none) { return false; };
    if ((fs.make_dirs(dir) is Err<io.Error>) && !fs.is_dir(dir)) {
        eprint("ycc: cannot make the page directory '" + dir + "'\n");
        return false;
    };
    web_clean_site(dir);
    let ok = (match (fs.write(dir + "/" + name + ".wasm", module, 420)) { { value: _ } => true, { error: _ } => false });
    let files = web_collect_files(cfg, base);
    let bundle_url = "";
    if (files.length > 0) {
        ok = ok && (match (fs.write(dir + "/files.bin", web_bundle_bytes(files, base), 420)) { { value: _ } => true, { error: _ } => false });
        bundle_url = "files.bin";
    };
    let module_url = name + ".wasm";
    let entry = web_entry();
    let cfgj = web_config_json(cfg, name, id, module_url, bundle_url, "", "");
    let html = web_fill(unwrap(tmpl), web_html_escape(web_get(cfg, "title", name)), cfgj, entry, module_url);
    let tag = "<script type=\"module\" src=\"" + entry + "\"></script>";
    let host = web_inline_host(entry);
    if (html.contains(tag)) {
        html = html.replace(tag, host);
    } else {
        html = html.replace("</body>", host + "</body>");
    };
    html = web_inline_css(html);
    ok = ok && (match (fs.write_text(dir + "/index.html", html)) { { value: _ } => true, { error: _ } => false });
    if (!ok) { eprint("ycc: writing the page under '" + dir + "' failed\n"); };
    ok
};

// --web=single=true: one self-contained file.  The module and the bundle are
// data: URLs; the host is inline as in the site.
def write_web_html(path: str, name: str, id: str, module: [byte], cfg: [str], base: str) -> bool {
    if (web_asset("yhost.js") == none) {
        eprint("ycc: cannot find src/web/yhost.js to write the page\n");
        return false;
    };
    let tmpl = web_template_text(cfg, base);
    if (tmpl == none) { return false; };
    let files = web_collect_files(cfg, base);
    let files_b64 = "";
    if (files.length > 0) {
        files_b64 = web_b64(web_bundle_bytes(files, base));
    };
    let module_url = name + ".wasm";
    let module_b64 = web_b64(module);
    let entry = web_entry();
    let cfgj = web_config_json(cfg, name, id, module_url, "", module_b64, files_b64);
    let html = web_fill(unwrap(tmpl), web_html_escape(web_get(cfg, "title", name)), cfgj, entry, module_url);
    let tag = "<script type=\"module\" src=\"" + entry + "\"></script>";
    let host = web_inline_host(entry);
    if (html.contains(tag)) {
        html = html.replace(tag, host);
    } else {
        html = html.replace("</body>", host + "</body>");
    };
    html = web_inline_css(html);
    if (!(match (fs.write_text(path, html)) { { value: _ } => true, { error: _ } => false })) {
        eprint("ycc: writing '" + path + "' failed\n");
        return false;
    };
    true
};

// build/web/bin/NAME: W5's Bun launcher for the site beside it.
def write_web_launcher(path: str, name: str) -> bool {
    let d = pkg.pk_dir_of(path);
    if ((fs.make_dirs(d) is Err<io.Error>) && !fs.is_dir(d)) { return false; };
    if (!web_copy_bun_host(d + "/host")) { return false; };
    let js = "#!/usr/bin/env bun\n" +
        "import { runBun } from './host/yhost.js';\n" +
        "const wasm = import.meta.dir + '/../" + name + "/" + name + ".wasm';\n" +
        "process.exitCode = (await runBun(wasm, Bun.argv.slice(2))) & 255;\n";
    (match (fs.write_text(path, js, 493)) { { value: _ } => true, { error: _ } => false })
};

// Compare the input, image and header as paths on the compiler's host,
// not the output target. Resolve relative names before removing . and ..
// and repeated separators.
def library_path(path: str) -> str {
    let cwd = match env.cwd() { { value } => value, _ => "." };
    if !hostos.is_windows() { return pkg.pk_join(cwd, path) }
    let p = path.replace("\\", "/").lower();
    cwd = cwd.replace("\\", "/").lower();
    if len(p) >= 3 && p[1:3] == ":/" { return pkg.pk_clean(p) }
    if p.starts_with("/") && !p.starts_with("//") && len(cwd) >= 2 && cwd[1] == ':' {
        return pkg.pk_clean(cwd[:2] + p)
    }
    pkg.pk_join(cwd, p)
}

def setup_command(action: str, args: [str]) -> long {
    let dir = cfg.cwd();
    let mode = "both";
    if action == "init" {
        let interactive = false;
        let target = "";
        for arg in args {
            if arg == "-i" || arg == "--interactive" { interactive = true }
            else if arg == "-h" || arg == "--help" { println("Usage: ycc init [-i] [DIR]"); return 0 }
            else if target != "" || arg.starts_with("-") || !arg { eprintln("Usage: ycc init [-i] [DIR]"); return 1 }
            else { target = arg }
        }
        if target != "" { dir = pkg.pk_join(dir, target) }
        cfg.init(dir);
        if !interactive { return 0 }
        mode = "project"
    } else {
        if len(args) && (args[0] == "-u" || args[0] == "--user" || args[0] == "--global") {
            mode = "user"; args = args[1:]
        } else if len(args) && (args[0] == "-p" || args[0] == "--project") {
            mode = "project"; args = args[1:]
        }
        if len(args) {
            let here = mode != "user" && fs.is_file("y.toml");
            return cfg.command(args, mode, here ? dir : "")
        }
    }
    let parent = mode == "user" || fs.is_file(pkg.pk_join(dir, "y.toml")) ? "" : cfg.parent_project(dir);
    config_ui.config_main(mode, dir, parent)
}

def main(cmdline: [str]) -> long {
    if len(cmdline) > 1 && cmdline[1] == "test" {
        let compiler = hostos.exe_path();
        runner.test_run(cmdline[2:], compiler == "" ? cmdline[0] : compiler);
        return 0
    }
    if len(cmdline) > 1 && cmdline[1] in ["init", "config"] { return setup_command(cmdline[1], cmdline[2:]) }
    if len(cmdline) > 1 && cmdline[1] == "cache" { return cache.manage(cmdline[2:]) }
    if len(cmdline) > 1 && cmdline[1] == "clean" { return cache.clean_project(cmdline[2:]) }
    if (len(cmdline) > 1 && cmdline[1] == "fmt") { return formatter.format_main(cmdline[2:]); };
    if (len(cmdline) > 1 && cmdline[1] == "upgrade") { return upgrader.upgrade_main(cmdline[2:]); };
    if (len(cmdline) > 1 && cmdline[1] == "lsp") {
        return editor.serve_main(cmdline[2:], self_pack());
    };
    cli_terminal = tui.is_tty(2);
    if (len(cmdline) > 1 && (cmdline[1] == "build" || cmdline[1] == "vendor")) {
        let ba = build_args(cmdline);
        // a meta block's generator links the std units too (meta_compile_gen)
        if (!ba.std_src) { nativelib.set_meta_pack(self_pack()); };
        if (cmdline[1] == "build" && len(ba.one) == 0) {
            if (len(matrix_pairs) > 1) {
                matrix_run_pairs(cmdline);
                exit(0);
            };
            build_project(ba.dir, ba.debug, ba.nowarn, ba.wlevel, ba.std_src, ba.defines, false, []);
        } else if (cmdline[1] == "build") {
            if (len(matrix_pairs) > 1) {
                eprint("error: --one needs a single target and architecture in [build]\n");
                exit(1);
            };
            build_one(ba.dir, ba.one, ba.debug, ba.nowarn, ba.wlevel, ba.std_src, ba.defines);
        } else {
            pkg.pk_vendor(ba.dir, package_locked, package_offline);
        };
        exit(0);
    }
    let check_only = len(cmdline) > 1 && cmdline[1] == "check";
    project_check = check_only;
    let args = parse_cli_args(if (check_only) { [cmdline[0]] + cmdline[2:] } else { cmdline });
    if (diagnostic_json && !check_only) { eprint("ycc: --diagnostics=json requires ycc check\n"); exit(1); };
    if (check_only && (args.out != "" || cli_header != "" || args.run || args.emit != "" || args.dump_stage != ""
        || args.pack || args.std_pack != "" || args.fix || args.timing || args.debug || obf.mode() != "off")) {
        eprint("ycc: check accepts source checking options only (see ycc --help)\n");
        exit(1);
    };
    if (check_only || args.run) && (!len(args.files) || (len(args.files) == 1 && fs.is_dir(args.files[0]))) {
        let dir = len(args.files) ? args.files[0] : ".";
        if args.run && (args.out != "" || args.emit != "" || args.pack || args.fix || args.timing || args.std_pack != "") {
            eprintln("ycc: run needs executable output"); return 1
        }
        if check_only { use_cache = false }
        if !args.std_src { nativelib.set_meta_pack(self_pack()) }
        if (len(matrix_pairs) > 1) {
            matrix_run_pairs(cmdline);
            return 0
        };
        build_project(dir, args.debug, args.nowarn, args.wlevel, args.std_src, args.defines, args.run, args.prog);
        return 0
    }
    // A single-file web compile's page config is its --web list; a build
    // merges the manifest in build_project/build_one instead.
    if (target_is_web()) { heap { web_cfg = web_kv_list; }; web_apply_stack(web_cfg); };
    validate_obf(args.debug, args.pack, args.asm_only, args.dump, args.fix,
        args.std_pack);
    if (web_forms_flag) {
        // A test hook (ytest's web-forms): lower one instance of every IR
        // form and print the verdict, so a form with no web lowering is
        // named here rather than in a user's compile.
        print(wasmlink.wasm_form_probe());
        exit(0);
    };
    nasm.asm_map_enable(len(obf_map_path) > 0);
    if (args.run && (args.asm_only || args.dump || len(args.dump_stage) > 0 || args.fix)) {
        eprint("ycc: run needs executable output\n"); exit(1);
    };
    // --pack writes a self-decompressing binary: a stub, a codec and a
    // trailer around the finished image. The flags that write no image, or
    // another format, are refused by name rather than silently ignored.
    if (args.pack) {
        if (args.asm_only) { eprint("ycc: --pack does not combine with --emit=asm\n"); exit(1); };
        if (args.dump) { eprint("ycc: --pack does not combine with --emit=source\n"); exit(1); };
        if (args.run) { eprint("ycc: --pack does not combine with run\n"); exit(1); };
        if (args.fix) { eprint("ycc: --pack does not combine with --warnings=fix\n"); exit(1); };
        if (len(args.std_pack) > 0) { eprint("ycc: --pack does not combine with --std-pack\n"); exit(1); };
        if (target_is_kernel()) {
            eprint("ycc: --pack requires Linux ELF or Windows PE (--target=kernel is not packed)\n");
            exit(1);
        };
    };
    if (target_is_kernel() && args.debug) {
        // -g is ELF64/DWARF64 and the kernel image is an ELF32 Multiboot
        // payload: a line table there is a feature nobody has needed yet,
        // and half of one would be worse than none.
        eprint("ycc: -g is not supported with --target=kernel\n");
        exit(1);
    };
    if (target_is_kernel() && args.run) {
        // `ycc run` forks and execs the image it just wrote; an ELF32
        // Multiboot payload is entered by a boot loader in 32-bit protected
        // mode, which execve cannot do.  qemu -kernel is the way to run one.
        eprint("ycc: --target=kernel cannot run its image (boot it with 'qemu-system-x86_64 -kernel')\n");
        exit(1);
    };
    let out = args.out;
    let files = args.files;

    if (len(args.std_pack) > 0) {
        write_std_pack(args.std_pack);
        exit(0);
        0
    } else if (len(files) == 0) {
        eprint("error: no input file (see ycc -h)\n");
        exit(1);
        1
    } else if (len(files) > 1) {
        eprint("error: ycc compiles one program; use imports to combine files\n");
        exit(1);
        1
    } else {
        let file = files[0];
        if cli_shared && !check_only {
            if out == "" {
                let base = file[last_index_of(file, "/")+1:];
                base = base[last_index_of(base, "\\")+1:];
                if base.ends_with(".y") { base = base[:len(base)-2] }
                out = target_is_windows() ? base + ".dll" : "lib" + base + ".so"
            }
            let input = library_path(file);
            let image = library_path(out);
            if input == image || (cli_header != "" && library_path(cli_header) in [input, image]) {
                eprintln("ycc: input, library and header must be different files"); exit(1)
            }
        }
        if (args.pack) {
            // Accept an already-built executable as well as source. An MZ
            // prefix alone can also be the start of a Y identifier.
            let op = out == "" ? "a.out" : out;
            if library_path(file) == library_path(op) {
                eprintln("ycc: --pack input and output must be different files"); exit(1)
            }
            let rb = (match (fs.read_text(file)) { { value: v } => some(v), { error: _ } => none });
            if rb != none && (is_elf(rb!) || (rb!.starts_with("MZ") && (!file.ends_with(".y") || rb!.contains("\x00")))) {
                if nativelib.strip_assert_source {
                    eprintln("ycc: --strip-assert-source requires source input, not a linked executable"); exit(1)
                }
                if (!write_packed(rb!, args.pack_method, op)) {
                    eprint("error: writing '" + op + "' failed\n");
                    exit(1);
                };
                exit(0);
            };
        };
        if let some(src) = (match (fs.read_text(file)) { { value: v } => some(v), { error: _ } => none }) {

            // src is str? (read_file returns none on missing file); the
            // none case exited above, so unwrap here (loud on none).
            let src2 = src;
            if test_events_path != "" {
                scopes.configure_worker(file.starts_with("./") ? file[2:] : file, test_events_path, test_selection, implicit_test_file);
                if test_inventory_path != "" { cov.coverage_configure_worker(test_inventory_path) }
            }
            // The build a generator sees (YCC): the command line, the target
            // and the defines, fixed before anything resolves.
            let ds = defs_resolve([], args.defines);
            set_meta_build(file, out, ds, args.debug);
            // One meta pass per program: the pass is ON for the program's own
            // resolve and OFF for the generator's (meta_compile_gen), so
            // meta_begin here and nothing else -- resolve_unit's meta_prepare
            // is what runs the generator.
            meta.meta_begin();
            // A meta block's generator is compiled during the resolve below and
            // links the std units as the program does: from this binary's pack
            // (none under --std=source, so from source).
            let pack = "";
            if (!args.std_src) { pack = self_pack(); nativelib.set_meta_pack(pack); }
            // get base dir from file path (use last slash, like C compiler's strrchr)
            let last_slash = last_index_of(file, "/");
            let base_dir = ".";
            if (last_slash >= 0) {
                base_dir = file[0:last_slash];
            }

            // splice imports, tokenize, parse, compile to assembly
            let t0 = clock_us();
            let h0 = heap_used();
            let tstart = t0;
            let hstart = h0;
            let dt: [Timing] = [];
            let slot = "";
            if cache_eligible(pack) && !check_only && !args.asm_only && !args.fix &&
                !args.timing && !args.pack && args.dump_stage == "" && args.emit == "" && !args.dump {
                slot = cache.standalone_slot(file, res_target, res_arch);
            }
            let cid = slot == "" ? "" : pkg.pk_self_id();
            let nr = nativelib.resolve_cached(src2, base_dir, file, [], [], slot, cid, package_plan, file);
            let ph = nativelib.phase_end(dt, "resolve", t0, h0);
            dt = ph.times; t0 = ph.t; h0 = ph.h;
            let nrsrc = nr.src;
            let nrorigin = nr.origin;
            if (args.dump) {
                dump_source(nrsrc, nrorigin, nr.std);
                exit(0);
            };
            let key = "";
            if slot != "" {
                key = entry_fingerprint(cid, nr, ds, args.debug, args.wlevel, pack, [], nr.std);
                let image = cached_image(slot, key, nr, args.nowarn, true, file).image;
                if len(image) > 0 {
                    if args.run { run_native(file, image, args.prog) }
                    write_executable(out == "" ? "a.out" : out, image, true);
                    return 0;
                }
            } else if package_plan { eprint("plan " + file + " image disabled\n") }
            let toks = lexer.tokenize(nrsrc);
            ph = nativelib.phase_end(dt, "tokenize", t0, h0);
            dt = ph.times; t0 = ph.t; h0 = ph.h;
            if args.dump_stage in ["tokens", "ast", "renamed", "owned"] {
                dumper.dump_origin(nrorigin.files, nrorigin.file, nrorigin.line)
            }
            if (args.dump_stage == "tokens") {
                dumper.dump_tokens(toks);
                exit(0);
            };
            parser.test_mode(test_events_path != "");
            let plan = parser.body_plan();
            let ast = if args.dump_stage == "" && test_events_path == "" {
                nativelib.parse_resolved(toks, nr, plan)
            } else { nativelib.parse_resolved(toks, nr) };
            parser.test_mode(false);
            ph = nativelib.phase_end(dt, "parse", t0, h0);
            dt = ph.times; t0 = ph.t; h0 = ph.h;
            if (args.dump_stage == "ast") {
                dumper.dump_ast(ast);
                exit(0);
            };
            // The std units the program links (native_resolve_x picked
            // them): the ones attached to ycc, compiled when it was built,
            // or (--std=source, or a ycc with none) compiled from their sources
            // on disk.
            let nrstd = nr.std;
            let su = nativelib.std_units(std_order(nrstd), pack, none);
            ph = nativelib.phase_end(dt, "std", t0, h0);
            dt = ph.times; t0 = ph.t; h0 = ph.h;
            if (len(args.dump_stage) > 0) { nativelib.set_dump_stage(args.dump_stage); };
            let build: FnBuild? = none;
            if slot != "" { build = some({ slot, cid, name: file, plan: package_plan }) }
            foreign.configure(cli_shared, out);
            if test_events_path != "" { nativelib.enable_tests() }
            let r = nativelib.emit_program(ast, nr, args.debug, args.wlevel, su, [], check_only, false, build, plan);
            // emit_program reports its own sub-phases (strip_ns, rename,
            // typecheck, lint, emit_fns, emit_start, asm_text); splice them in.
            r.times.foreach((se) => {
                dt += se;
            });
            if (r.ok && !args.nowarn) {
                print_native_warnings(r.warnings, nrorigin, true);
            };
            // --warnings=fix: the linter named the shortenings; write each one's file
            // back with them applied, then stop (nothing downstream reads a
            // source file, and the caller wants the tree, not a binary).
            if (r.ok && args.fix) {
                let fixes = lint.lint_fixes_get();
                let fids = lint.lint_fix_ids(fixes, nrorigin.file);
                for fi in 0..len(fids) {
                    let fid = fids[fi];
                    if (fid >= 0 && fid < len(nrorigin.files)) {
                        let rd = (match (fs.read_text(nrorigin.files[fid])) { { value: v } => some(v), { error: _ } => none });
                        if (rd != none) {
                            fs.write_text(nrorigin.files[fid], lint.lint_fix_text(fid, fixes, nrorigin.file, nrorigin.line, unwrap(rd)));
                        };
                    };
                };
                exit(0);
            };
            if (check_only) {
                if (!r.ok) { print_native_errors(r.errors, nrorigin, true); };
                exit(if (r.ok) { 0 } else { 1 });
            };
            print_obf_report();
            t0 = clock_us();
            h0 = heap_used();
            if (!r.ok) {
                print_native_errors(r.errors, nrorigin, true);
                exit(1);
                1
            } else if (target_is_macos() && !args.asm_only) {
                write_macos_project(out == "" ? "a.macos" : out, r.asm);
                0
            } else if (args.asm_only) {
                let rasm = "";
                if (target_is_aarch64()) {
                    let listing = nasm.a64_listing(r.asm, args.debug);
                    if (!listing.ok) { eprint("error: assemble: " + listing.error + "\n"); exit(1); };
                    rasm = listing.text;
                } else { rasm = nativelib.link_text(r.asm); };
                let wrote = true;
                if (len(out) == 0) {
                    print(rasm);
                } else {
                    // Checked, like the executable path below: silently
                    // exiting 0 after a failed write hid bad -o paths.
                    wrote = (match (fs.write_text(out, rasm)) { { value: _ } => true, { error: _ } => false });
                };
                ph = nativelib.phase_end(dt, "write", t0, h0);
                dt = ph.times;
                if (args.timing) {
                    eprint("ycc --time: " + file + "\n");
                    print_phase_rows(dt);
                    eprint("  " + padr("TOTAL", 12) + padl(fmt_ms(clock_us() - tstart), 12) + " ms" + padl(fmt_kb(heap_used() - hstart), 12) + " KB\n");
                    print_counter("src_bytes", len(nrsrc));
                    print_counter("tokens", len(toks));
                    print_counter("asm_bytes", len(rasm));
                }
                if (!(wrote)) {
                    eprint("error: writing '" + out + "' failed\n");
                    exit(1);
                    1
                } else {
                    0
                }
            } else {
                // Assemble to a [byte] buffer in-process (no as/ld/cc) and write the
                // executable DIRECTLY with fs.write_bytes
                // (binary-safe open/write/chmod, tinycc-style — NULs pass
                // through as array elements, no shell, no exec/printf).
                let ab = assemble_for_target(r.asm, args.debug, r.seal);
                // The assembly text itself is not built on this path any more
                // (the assembler reads the emitter's items), so the size
                // counter here is the item count; -S still reports asm_bytes.
                let abitems = ab.items;
                ph = nativelib.phase_end(dt, "assemble", t0, h0);
                dt = ph.times; t0 = ph.t; h0 = ph.h;
                // ycc_assemble reports its own sub-phases: a:split,
                // a:encode, a:link, then l:labmap, l:patch, l:elf.
                ab.times.foreach((ae) => {
                    dt += ae;
                });
                if (!ab.ok) {
                    eprint("error: assemble: " + ab.error + "\n");
                    exit(1);
                    1
                } else {
                    write_obf_map();
                    if slot != "" && nativelib.arch_pack != "" {
                        pkg.pk_publish(slot, nativelib.image_obj(ab.bytes, key, r.warnings));
                    }
                    if (args.run) {
                        if (target_is_web()) { exit(run_web_module(ab.bytes, args.prog)); };
                        run_native(file, ab.bytes, args.prog);
                    };
                    let out_path = out;
                    let nm = file;
                    let sl = last_index_of(nm, "/");
                    if (sl >= 0) { nm = nm[sl + 1:]; };
                    let dot = last_index_of(nm, ".");
                    if (dot > 0) { nm = nm[0:dot]; };
                    let web_single = target_is_web() && web_get(web_cfg, "single", "false") == "true";
                    if (len(out_path) == 0) {
                        if (target_is_web()) {
                            if (args.emit == "wasm") { out_path = "a.wasm"; }
                            else if (web_single) { out_path = nm + ".html"; }
                            else { out_path = "."; };
                        } else { out_path = "a.out"; };
                    };
                    let abbytes = ab.bytes;
                    // 493 = 0755 executable (chmod applied by write_bytes).
                    // --pack wraps the assembled image instead of writing it.
                    // A web compile writes the site (or one HTML file), unless
                    // --emit asks for the module or its listing alone.
                    let ok = false;
                    if (args.emit == "wat") {
                        let wt = wasmlink.wasm_wat(abbytes);
                        if (len(out) == 0) {
                            print(wt);
                            ok = true;
                        } else {
                            ok = (match (fs.write_text(out_path, wt)) { { value: _ } => true, { error: _ } => false });
                        };
                    } else if (args.emit == "wasm") {
                        ok = (match (fs.write(out_path, abbytes, 420)) { { value: _ } => true, { error: _ } => false });
                    } else if (target_is_web()) {
                        if (web_single) {
                            ok = write_web_html(out_path, nm, nm, abbytes, web_cfg, ".");
                        } else {
                            ok = write_web_page(out_path, nm, nm, abbytes, web_cfg, ".");
                        };
                    } else if (args.pack) {
                        ok = write_packed(from_bytes(abbytes), args.pack_method, out_path);
                    } else if cli_shared {
                        // Do not truncate pages a host may still have mapped.
                        // Publish a complete image via a same-directory rename.
                        ok = pkg.pk_publish(out_path, from_bytes(abbytes));
                    } else {
                        ok = (match (fs.write(out_path, abbytes, 493)) { { value: _ } => true, { error: _ } => false });
                    };
                    ph = nativelib.phase_end(dt, "write", t0, h0);
                    dt = ph.times;
                    if (args.timing) {
                        eprint("ycc --time: " + file + "\n");
                        print_phase_rows(dt);
                        eprint("  " + padr("TOTAL", 12) + padl(fmt_ms(clock_us() - tstart), 12) + " ms" + padl(fmt_kb(heap_used() - hstart), 12) + " KB\n");
                        print_counter("src_bytes", len(nrsrc));
                        print_counter("tokens", len(toks));
                        print_counter("asm_items", abitems);
                        print_counter("out_bytes", len(abbytes));
                    }
                    if ok && cli_header != "" && !pkg.pk_publish(cli_header, foreign.header()) {
                        eprintln("error: writing '", cli_header, "' failed"); exit(1)
                    }
                    if (!ok) {
                        eprint("error: writing '" + out_path + "' failed\n");
                        exit(1);
                        1
                    } else {
                        0
                    }
                }
            }

        } else {

            let msg = "cannot read file '" + file + "'";
            diagnostic_fatal("Y106", msg, "error: " + msg, file);
            1

        }
    }
};

// Shared pass state (including globals) lives until exit. Keep temporary
// collections in shorter regions so later passes can reuse their memory.
region { exit(main(argv())); }
