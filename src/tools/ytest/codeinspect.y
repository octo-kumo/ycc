// codeinspect.y -- static code and pass evidence for two staged compilers.
//
// Build with both compilers under the same GC mode. Keep the timed builds
// untouched: the symbol table and pass diagnostics require a separate build.
//
// Rows:
//   text_bytes              ELF .text section bytes
//   functions               FUNC symbols in .text
//   function_bytes          sum of those function sizes
//   changed_function_bytes  sum of differing functions' sizes, base vs new
//   fn:<name>               byte sizes for functions with different machine code
//   asm_instructions        generated-code instruction lines
//   asm_alloc_sites         direct calls to y_alloc / y_alloc_pf
//   asm_alloc_helpers       calls to known allocating runtime helpers
//   asm_bounds_checks       branches to y_oob
//   asm_copies              copy primitive/helper calls and inline movs
//   asm_calls               all calls, plus asm_calls_direct/asm_calls_indirect
//   pass:<phase>:us         --time latency in microseconds
//   pass:<phase>:kb         --time heap delta in KiB
//
// Generated code means first yfn_ (or _start) through the end of .text; the
// runtime prelude is excluded so indicators describe the program, not runtime.
import yt;
import measure;

export { inspect };

let CACHE_OFF = ["XDG_CACHE_HOME=/dev/null/0"];
let ALLOC_DIRECT = ["y_alloc", "y_alloc_pf"];
let ALLOC_EXTRA = ["y_long_tostr", "y_float_tostr", "y_fmt_f", "y_fmt_s",
    "y_range", "y_argv", "y_str_chr"];
let COPY_TARGETS = ["y_mem_copy", "y_copy_fwd", "ysc_copy", "y_own_copy",
    "y_own_hold", "y_kcopy"];
let COPY_HELPERS = ["y_arr_cat", "y_arr_prepend", "y_arr_push", "y_arr_extend",
    "y_arr_insert", "y_arr_setslice", "y_arr_slice", "y_str_cat", "y_str_app",
    "y_str_join", "y_str_slice", "y_str_split", "y_str_trim", "y_str_trim_start",
    "y_str_trim_end", "y_str_replace", "y_str_repeat", "y_str_lines", "y_str_lower",
    "y_str_upper", "y_str_center", "y_str_pad_left", "y_str_pad_right",
    "y_str_to_bytes", "y_bytes_to_str"];

type ElfInfo = { ok: bool, text_bytes: long, functions: {str => str} };
type PassStats = { ok: bool, us: {str => long}, kb: {str => long } };
type Metrics = { ok: bool, instructions: long, alloc_sites: long,
    alloc_helpers: long, bounds_checks: long, copies: long, calls: long,
    calls_direct: long, calls_indirect: long };

def clean(s: str) -> str { s.replace("\t", "_").replace("\n", "_").replace("\r", "_").replace(" ", "_") };
def str_less(a: str, b: str) -> long { a < b ? -1 : a > b ? 1 : 0 };

// "12.345" -> 12345 us; -1 if malformed.
def ms_to_us(s: str) -> long {
    let p = s.split(".");
    let whole = yt.num(p[0], -1);
    if whole < 0 { return -1; };
    let frac = 0;
    if p.length > 1 {
        let f = (p[1] + "000")[:3];
        frac = yt.num(f, -1);
        if frac < 0 { return -1; };
    };
    whole * 1000 + frac
};

def parse_time(err: str) -> PassStats {
    let us: {str => long} = {};
    let kb: {str => long} = {};
    foreach (raw in err.split("\n")) {
        let ws = yt.words(raw);
        if ws.length == 5 && ws[2] == "ms" && ws[4] == "KB" {
            let usv = ms_to_us(ws[1]);
            if usv >= 0 {
                let name = clean(ws[0] == "TOTAL" ? "total" : ws[0]);
                us[name] = usv;
                kb[name] = yt.num(ws[3], -1);
            };
        };
    };
    { ok: "total" in us, us, kb }
};

// A NUL-terminated string at index idx of table [off, off + sz).
def cstr_at(b: [byte], off: long, sz: long, idx: long) -> str {
    if idx < 0 || idx >= sz || off < 0 || off + idx >= b.length { return ""; };
    let p = off + idx;
    let lim = off + sz;
    if lim > b.length { lim = b.length; };
    let end = p;
    while (end < lim && b[end] != 0) { end += 1; };
    from_bytes(b[p:end])
};


// Read .text size and -g FUNC symbols from a static ELF64 image.
def elf_info(b: [byte]) -> ElfInfo {
    let bad: ElfInfo = { ok: false, text_bytes: 0, functions: {} };
    if b.length < 64 || b[0] != 127 || b[1] != 69 || b[2] != 76 || b[3] != 70 { return bad; };
    if b[4] != 2 || b[5] != 1 { return bad; };
    let shoff = yt.le(b, 40, 8);
    let shent = yt.le(b, 58, 2);
    let shnum = yt.le(b, 60, 2);
    let shstr = yt.le(b, 62, 2);
    if shent < 64 || shnum <= 0 || shstr >= shnum || shoff <= 0 { return bad; };
    if shoff + shnum * shent > b.length { return bad; };
    let ss = shoff + shstr * shent;
    let shstr_off = yt.le(b, ss + 24, 8);
    let shstr_sz = yt.le(b, ss + 32, 8);
    if shstr_off < 0 || shstr_sz < 0 || shstr_off + shstr_sz > b.length { return bad; };
    let offs: [long] = [];
    let sizes: [long] = [];
    let types: [long] = [];
    let links: [long] = [];
    let names: [str] = [];
    for i in 0..shnum {
        let p = shoff + i * shent;
        offs += yt.le(b, p + 24, 8);
        sizes += yt.le(b, p + 32, 8);
        types += yt.le(b, p + 4, 4);
        links += yt.le(b, p + 40, 4);
        names += cstr_at(b, shstr_off, shstr_sz, yt.le(b, p, 4));
    };
    let text_idx = -1;
    let sym_idx = -1;
    for i in 0..shnum {
        if names[i] == ".text" { text_idx = i; };
        if types[i] == 2 && names[i] == ".symtab" { sym_idx = i; };
    };
    if text_idx < 0 || sym_idx < 0 { return bad; };
    let str_idx = links[sym_idx];
    if str_idx < 0 || str_idx >= shnum { return bad; };
    let sym_off = offs[sym_idx];
    let sym_sz = sizes[sym_idx];
    let str_off = offs[str_idx];
    let str_sz = sizes[str_idx];
    if sym_off < 0 || sym_sz < 0 || sym_off + sym_sz > b.length { return bad; };
    if str_off < 0 || str_sz < 0 || str_off + str_sz > b.length { return bad; };
    let text_address = yt.le(b, shoff + text_idx * shent + 16, 8);
    let functions: {str => str} = {};
    let counts: {str => long} = {};
    for i in 0..(sym_sz / 24) {
        let p = sym_off + i * 24;
        if p + 24 > b.length { return bad; };
        let info = b[p + 4] as long;
        if (info & 15) == 2 && yt.le(b, p + 16, 8) > 0 && yt.le(b, p + 6, 2) == text_idx {
            let name = clean(cstr_at(b, str_off, str_sz, yt.le(b, p, 4)));
            let offset = yt.le(b, p + 8, 8) - text_address;
            let size = yt.le(b, p + 16, 8);
            let start = offs[text_idx] + offset;
            if offset < 0 || size > sizes[text_idx] - offset || start < 0 || size > len(b) - start { return bad }
            let count = counts[name] ?? 0;
            counts[name] = count + 1;
            functions[count == 0 ? name : name + "#" + count as str] = from_bytes(b[start:start + size])
        }
    }
    { ok: len(functions) > 0, text_bytes: sizes[text_idx], functions }
}

def changed_fns(r: measure.Report, name: str, a: ElfInfo, b: ElfInfo) -> void {
    let all: {str => bool} = {};
    for k in keys(a.functions) { all[k] = true }
    for k in keys(b.functions) { all[k] = true }
    let total = [0, 0];
    let changed = [0, 0];
    for k in keys(all).sorted(str_less) {
        let before = a.functions[k] ?? "";
        let after = b.functions[k] ?? "";
        total[0] += len(before);
        total[1] += len(after);
        if before != after {
            changed[0] += len(before);
            changed[1] += len(after);
            measure.detail(r, name, "fn:" + k, len(before), len(after))
        }
    }
    measure.detail(r, name, "function_bytes", total[0], total[1]);
    measure.detail(r, name, "changed_function_bytes", changed[0], changed[1])
}

// Static indicators in generated user code from --emit=asm.
def asm_metrics(text: str) -> Metrics {
    let in_gen = false;
    let saw_gen = false;
    let instructions = 0;
    let alloc_sites = 0;
    let alloc_helpers = 0;
    let bounds_checks = 0;
    let copies = 0;
    let calls = 0;
    let calls_direct = 0;
    let calls_indirect = 0;
    foreach (raw in text.split("\n")) {
        if raw.starts_with("yfn_") && raw.contains(":") { in_gen = true; saw_gen = true; }
        else if raw.starts_with("_start:") { in_gen = true; saw_gen = true; };
        let t = raw.trim();
        if t == "" { continue; };
        if in_gen && (t.starts_with(".section") || t.starts_with(".data")
                || t.starts_with(".rodata") || t.starts_with(".bss")) { in_gen = false; continue; };
        if !in_gen || t.starts_with(".") || t.starts_with("#") { continue; };
        let hash = t.index_of("#");
        let line = hash >= 0 ? t[:hash].trim() : t;
        let ws = yt.words(line);
        if ws.length == 0 || line.ends_with(":") || ws[0].ends_with(":") { continue; };
        let mnem = ws[0];
        instructions += 1;
        if mnem == "call" || mnem == "callq" {
            calls += 1;
            if ws.length > 1 && ws[1].starts_with("*") {
                calls_indirect += 1;
            } else if ws.length > 1 {
                let target = ws[1];
                calls_direct += 1;
                if target in ALLOC_DIRECT { alloc_sites += 1; };
                if target in ALLOC_EXTRA || target in COPY_HELPERS
                        || target.starts_with("y_own_") || target.starts_with("y_map_reindex") {
                    alloc_helpers += 1;
                };
                if target in COPY_TARGETS || target in COPY_HELPERS { copies += 1; };
            };
        } else if (mnem == "rep" && ws.length > 1 && ws[1].starts_with("movs"))
                || mnem == "movsb" || mnem == "movsw" || mnem == "movsq" {
            copies += 1;
        } else if mnem.starts_with("j") && ws.length > 1 && ws[1] == "y_oob" {
            bounds_checks += 1;
        };
    };
    { ok: saw_gen && instructions > 0, instructions, alloc_sites, alloc_helpers,
      bounds_checks, copies, calls, calls_direct, calls_indirect }
};

def pass_rows(r: measure.Report, name: str, a: PassStats, b: PassStats) -> void {
    let all: {str => bool} = {};
    for k in keys(a.us) { all[k] = true }
    for k in keys(b.us) { all[k] = true }
    for k in keys(all).sorted(str_less) {
        measure.detail(r, name, "pass:" + k + ":us", a.us[k] ?? -1, b.us[k] ?? -1);
        measure.detail(r, name, "pass:" + k + ":kb", a.kb[k] ?? -1, b.kb[k] ?? -1)
    }
}

// compiler invocation with --no-cache when supported and cache isolation.
def run_cc(cc: str, flags: [str], args: [str]) -> yt.Res {
    let c = yt.raw_cmd([cc] + flags + args);
    c.timeout = 600 * yt.SCALE;
    c.env = CACHE_OFF;
    yt.run(c)
};

/** Compare generated code and pass evidence for base vs new on src under gc. */
def inspect(r: measure.Report, cc: [str], src: str, dir: str, gc: str) -> void {
    let name = measure.name_of(src);
    let times: [PassStats] = [];
    let elf: [ElfInfo] = [];
    let asm: [Metrics] = [];
    for i, compiler in cc {
        let bin = dir + "/debug" + i as str;
        let flags = measure.flags(compiler);
        let build = run_cc(compiler, flags, [gc, "-g", "--time", "-o", bin, src]);
        let pass = parse_time(build.err);
        let image = elf_info(yt.bytes_of(bin));
        if build.code != 0 || !pass.ok || !image.ok {
            measure.problem(r, f"{name}: invalid --time or debug ELF on side {i}: " + yt.clip(build.err, 200));
            return;
        }
        let emitted = run_cc(compiler, flags, [gc, "--emit=asm", src]);
        let counts = asm_metrics(emitted.out);
        if emitted.code != 0 || !counts.ok {
            measure.problem(r, f"{name}: unavailable assembly on side {i}");
            return;
        }
        times += pass;
        elf += image;
        asm += counts
    }
    measure.detail(r, name, "text_bytes", elf[0].text_bytes, elf[1].text_bytes);
    measure.detail(r, name, "functions", len(elf[0].functions), len(elf[1].functions));
    changed_fns(r, name, elf[0], elf[1]);
    let a = asm[0];
    let b = asm[1];
    measure.detail(r, name, "asm_instructions", a.instructions, b.instructions);
    measure.detail(r, name, "asm_alloc_sites", a.alloc_sites, b.alloc_sites);
    measure.detail(r, name, "asm_alloc_helpers", a.alloc_helpers, b.alloc_helpers);
    measure.detail(r, name, "asm_bounds_checks", a.bounds_checks, b.bounds_checks);
    measure.detail(r, name, "asm_copies", a.copies, b.copies);
    measure.detail(r, name, "asm_calls", a.calls, b.calls);
    measure.detail(r, name, "asm_calls_direct", a.calls_direct, b.calls_direct);
    measure.detail(r, name, "asm_calls_indirect", a.calls_indirect, b.calls_indirect);
    pass_rows(r, name, times[0], times[1])
}
