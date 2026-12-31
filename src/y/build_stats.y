// build_stats.y — final executable size attribution and compact build output.
//
// Sizes come from the actual bytes the assembler wrote: code items are owned by
// the `.loc` file that precedes them; data items are owned by the source file
// whose code references the rodata label (shared labels stay runtime).  Every
// other final byte (headers, padding, debug sections, the runtime prelude) is
// counted as runtime/overhead, so the displayed total is the file size.
import fs;
import render from "./diag_render.y";

export { BsFile, BsStats, BsCounts, bs_make, bs_unavailable, bs_encode, bs_decode,
    bs_mode_ok, bs_mode, bs_human_size, bs_source_counts, bs_summary_line,
    bs_breakdown_lines, bs_full_lines, bs_render };

type BsFile = { path: str, code: long, data: long };
type BsStats = { total: long, code: long, data: long, supported: bool, files: [BsFile] };
type BsCounts = { files: long, lines: long };

const BS_RESET = "\x1b[0m";
const BS_CYAN = "\x1b[36m";
const BS_GREEN = "\x1b[1;32m";
const BS_DIM = "\x1b[2m";

def bs_mode_ok(m: str) -> bool {
    m in ["summary", "breakdown", "full", "none"]
};

def bs_mode(cli: str, pref: str) -> str {
    if bs_mode_ok(cli) { return cli; }
    if bs_mode_ok(pref) { return pref; }
    "summary"
};

def bs_unavailable(total: long) -> BsStats {
    { total: total, code: 0, data: 0, supported: false, files: [] }
};

def bs_merge(files: [BsFile]) -> [BsFile] {
    let out: [BsFile] = [];
    let at: {str => long} = {};
    for f in files {
        if let some(i) = at[f.path] {
            let old = out[i];
            out[i] = { path: old.path, code: old.code + f.code, data: old.data + f.data };
        } else {
            at[f.path] = len(out);
            out += f;
        };
    };
    out
};

def bs_make(total: long, code: long, data: long, supported: bool, files: [BsFile]) -> BsStats {
    let t = total;
    if t < 0 { t = 0; };
    { total: t, code: code, data: data, supported: supported, files: bs_merge(files) }
};

def bs_encode(s: BsStats) -> str {
    let out = "bs-stats 1\n";
    out += "total " + s.total as str + "\n";
    out += "code " + s.code as str + "\n";
    out += "data " + s.data as str + "\n";
    out += "supported " + (if s.supported { "1" } else { "0" }) + "\n";
    for f in s.files {
        out += "file " + f.code as str + " " + f.data as str + " " + f.path + "\n";
    };
    out
};

def bs_parse_long(s: str) -> long {
    let v = s to long;
    v ?? 0
};

def bs_decode(text: str, total: long) -> BsStats {
    if !text.starts_with("bs-stats 1\n") { return bs_unavailable(total) }
    let lines = text.split("\n");
    let t = total;
    let code = 0;
    let data = 0;
    let supported = true;
    let files: [BsFile] = [];
    for i in 1..len(lines) {
        let line = lines[i];
        if line == "" { continue; };
        let sp = index_of(line, " ");
        let key = line;
        let rest = "";
        if sp >= 0 {
            key = line[:sp];
            rest = line[sp + 1:];
        };
        if key == "total" {
            let n = bs_parse_long(rest);
            if t <= 0 { t = n; };
        } else if key == "code" {
            code = bs_parse_long(rest);
        } else if key == "data" {
            data = bs_parse_long(rest);
        } else if key == "supported" {
            supported = rest == "1";
        } else if key == "file" {
            let s1 = index_of(rest, " ");
            if s1 < 0 { continue; };
            let c = bs_parse_long(rest[:s1]);
            let rest2 = rest[s1 + 1:];
            let s2 = index_of(rest2, " ");
            if s2 < 0 { continue; };
            let d = bs_parse_long(rest2[:s2]);
            files += { path: rest2[s2 + 1:], code: c, data: d };
        };
    };
    if !supported { return bs_unavailable(t) }
    bs_make(t, code, data, true, files)
};

def bs_tenths(t: long) -> str {
    let v = t;
    if v < 0 { v = 0; };
    (v / 10) as str + "." + (v % 10) as str
};

def bs_human_size(b: long) -> str {
    let v = b;
    if v < 0 { v = 0; };
    if v < 1024 { return v as str + " B" }
    if v < 1048576 { return bs_tenths((v * 10 + 512) / 1024) + " KiB" }
    if v < 1073741824 { return bs_tenths((v * 10 + 524288) / 1048576) + " MiB" }
    bs_tenths((v * 10 + 536870912) / 1073741824) + " GiB"
};

def bs_time(ms: long) -> str {
    let v = ms;
    if v < 0 { v = 0; };
    if v < 1000 { return v as str + "ms" }
    bs_tenths((v + 50) / 100) + "s"
};

def bs_commas(n: long) -> str {
    let v = n;
    if v < 0 { v = 0; };
    let s = v as str;
    if len(s) <= 3 { return s }
    let first = len(s) % 3;
    if first == 0 { first = 3; };
    let out = s[:first];
    let i = first;
    while i < len(s) {
        out += ",";
        out += s[i:i + 3];
        i += 3;
    };
    out
};

def bs_pad_right(s: str, w: long) -> str {
    let r = s;
    while len(r) < w { r += " "; };
    r
};

def bs_pad_left(s: str, w: long) -> str {
    let r = s;
    while len(r) < w { r = " " + r; };
    r
};

def bs_sgr(code: str, text: str, on: bool) -> str {
    if on { code + text + BS_RESET } else { text }
};

def bs_base(path: str) -> str {
    let i = last_index_of(path, "/");
    if i < 0 { path } else { path[i + 1:] }
};

def bs_rel(path: str, root: str) -> str {
    let p = path;
    let r = root;
    while len(r) > 1 && r.ends_with("/") { r = r[:len(r) - 1]; };
    if r != "" && r != "." {
        if p.starts_with(r + "/") { p = p[len(r) + 1:]; };
    };
    while p.starts_with("./") { p = p[2:]; };
    p
};

def bs_runtime_path(path: str, root: str) -> bool {
    let p = bs_rel(path, root);
    if p.starts_with("std/") || p.starts_with("src/y/std/") { return true; }
    if path.starts_with("/std/") || path.contains("/src/y/std/") { return true; };
    false
};

def bs_uri(path: str, editor: str) -> str {
    let abs = render.dr_abs_path(path).replace("\\", "/");
    let prefix = editor == "vscode" ? "vscode://file" : "file://";
    prefix + (abs.starts_with("/") ? "" : "/") + render.dr_uri_path(abs)
}

def bs_label(text: str, path: str, links: bool, editor: str, color: bool) -> str {
    let t = bs_sgr(BS_CYAN, text, color);
    links ? render.dr_link(t, bs_uri(path, editor), true) : t
};

def bs_file_total(f: BsFile) -> long { f.code + f.data };

def bs_before(a: BsFile, b: BsFile) -> bool {
    let ta = bs_file_total(a);
    let tb = bs_file_total(b);
    if ta != tb { return ta > tb }
    a.path < b.path
};

def bs_user_files(s: BsStats, root: str) -> [BsFile] {
    let xs: [BsFile] = [];
    for f in s.files {
        if bs_file_total(f) > 0 && !bs_runtime_path(f.path, root) { xs += f; };
    };
    let i = 1;
    while i < len(xs) {
        let cur = xs[i];
        let j = i - 1;
        while j >= 0 && bs_before(cur, xs[j]) {
            xs[j + 1] = xs[j];
            j -= 1;
        };
        xs[j + 1] = cur;
        i += 1;
    };
    xs
};

def bs_pct(bytes: long, total: long) -> long {
    if total <= 0 { return 0 }
    let t = (bytes * 1000 + total / 2) / total;
    if t < 0 { 0 } else { if t > 1000 { 1000 } else { t } }
};

def bs_pct_int(bytes: long, total: long) -> long {
    if total <= 0 { return 0 }
    let t = (bytes * 100 + total / 2) / total;
    if t < 0 { 0 } else { if t > 100 { 100 } else { t } }
};

def bs_sum_los(xs: [BsFile], lo: long) -> long {
    let sum = 0;
    for i in lo..len(xs) { sum += bs_file_total(xs[i]); };
    sum
};

def bs_summary_line(s: BsStats, root: str, color: bool, links: bool, editor: str) -> str {
    if !s.supported { return "" }
    let xs = bs_user_files(s, root);
    if len(xs) == 0 { return "" }
    let names: {str => long} = {};
    for f in xs {
        let base = bs_base(f.path);
        names[base] = (names[base] ?? 0) + 1
    }
    let top = 3;
    if len(xs) < top { top = len(xs); };
    let parts: [str] = [];
    let shown = 0;
    for i in 0..top {
        let p = bs_pct_int(bs_file_total(xs[i]), s.total);
        let path = xs[i].path;
        let base = bs_base(path);
        let label = (names[base] ?? 0) > 1 ? bs_rel(path, root) : base;
        parts += bs_label(label, path, links, editor, color) + " " + (p == 0 ? "<1" : p as str) + "%";
        shown += bs_file_total(xs[i]);
    };
    let other = s.total - shown;
    if other > 0 {
        let op = bs_pct_int(other, s.total);
        parts += "other " + op as str + "%";
    };
    join(parts, " · ")
};

def bs_bar(n: long, w: long, color: bool) -> str {
    let k = n;
    if k < 0 { k = 0; };
    if k > w { k = w; };
    let out = "";
    for i in 0..w {
        if i < k { out += "█" } else { out += " " };
    };
    bs_sgr(BS_CYAN, out, color)
};

def bs_bar_len(bytes: long, total: long) -> long {
    if total <= 0 || bytes <= 0 { return 0 }
    let n = (bytes * 20 + total / 2) / total;
    if n < 1 { 1 } else { if n > 20 { 20 } else { n } }
};

def bs_row(bytes: long, total: long, label: str, color: bool) -> str {
    let size = bs_pad_left(bs_human_size(bytes), 8);
    let bar = bs_bar(bs_bar_len(bytes, total), 20, color);
    size + "  " + bar + "  " + label
};

def bs_breakdown_lines(s: BsStats, root: str, color: bool, links: bool, editor: str) -> [str] {
    let out: [str] = [];
    out += bs_row(s.total, s.total, "total", color);
    if !s.supported {
        out += "size breakdown unavailable for this target";
        return out;
    };
    let xs = bs_user_files(s, root);
    let top = 3;
    if len(xs) < top { top = len(xs); };
    let shown = 0;
    for i in 0..top {
        let f = xs[i];
        let disp = bs_rel(f.path, root);
        out += bs_row(bs_file_total(f), s.total, bs_label(disp, f.path, links, editor, color), color);
        shown += bs_file_total(f);
    };
    let rest_n = len(xs) - top;
    let rest_b = bs_sum_los(xs, top);
    if rest_n > 0 {
        out += bs_row(rest_b, s.total, rest_n as str + (rest_n == 1 ? " other file" : " other files"), color);
    };
    let runtime = s.total - shown - rest_b;
    if runtime < 0 { runtime = 0; };
    out += bs_row(runtime, s.total, "runtime + overhead", color);
    out
};

def bs_full_lines(s: BsStats, root: str, color: bool, links: bool, editor: str) -> [str] {
    if !s.supported { return ["size breakdown unavailable for this target"] };
    let out: [str] = [];
    out += bs_pad_right("Source", 20) + " " + bs_pad_left("Code", 9) + " "
        + bs_pad_left("Data", 9) + " " + bs_pad_left("Total", 9) + " " + bs_pad_left("%", 6);
    let xs = bs_user_files(s, root);
    let user_code = 0;
    let user_data = 0;
    for f in xs {
        let tot = bs_file_total(f);
        let pct = bs_tenths(bs_pct(tot, s.total));
        let disp = bs_rel(f.path, root);
        let name = bs_label(bs_pad_right(disp, 20), f.path, links, editor, color);
        out += name + " " + bs_pad_left(bs_human_size(f.code), 9) + " "
            + bs_pad_left(bs_human_size(f.data), 9) + " " + bs_pad_left(bs_human_size(tot), 9)
            + " " + bs_pad_left(pct, 6);
        user_code += f.code;
        user_data += f.data;
    };
    let rcode = s.code - user_code;
    if rcode < 0 { rcode = 0; };
    let rdata = s.data - user_data;
    if rdata < 0 { rdata = 0; };
    let rtot = rcode + rdata;
    out += bs_pad_right("runtime", 20) + " " + bs_pad_left(bs_human_size(rcode), 9) + " "
        + bs_pad_left(bs_human_size(rdata), 9) + " " + bs_pad_left(bs_human_size(rtot), 9)
        + " " + bs_pad_left(bs_tenths(bs_pct(rtot, s.total)), 6);
    let over = s.total - s.code - s.data;
    if over < 0 { over = 0; };
    out += bs_pad_right("headers + padding", 20) + " " + bs_pad_left("", 9) + " "
        + bs_pad_left("", 9) + " " + bs_pad_left(bs_human_size(over), 9)
        + " " + bs_pad_left(bs_tenths(bs_pct(over, s.total)), 6);
    out += bs_pad_right("Total", 20) + " " + bs_pad_left(bs_human_size(s.code), 9) + " "
        + bs_pad_left(bs_human_size(s.data), 9) + " " + bs_pad_left(bs_human_size(s.total), 9)
        + " " + bs_pad_left("100.0", 6);
    out
};

def bs_counts_line(files: long, lines: long, compiled: long, cached_units: long) -> str {
    let parts: [str] = [];
    if files > 0 { parts += bs_commas(files) + (files == 1 ? " file" : " files"); };
    if lines > 0 { parts += bs_commas(lines) + (lines == 1 ? " line" : " lines"); };
    if compiled > 0 { parts += bs_commas(compiled) + " compiled"; };
    if cached_units > 0 { parts += bs_commas(cached_units) + " cached"; };
    join(parts, " · ")
};

def bs_status_left(name: str, out: str, cached: bool, color: bool) -> str {
    if cached { return bs_sgr(BS_GREEN, "Fresh", color) + " " + name }
    bs_sgr(BS_GREEN, "Built", color) + " " + name + " → " + out
};

def bs_render(name: str, out: str, s: BsStats, mode: str, cached: bool, ms: long,
        files: long = 0, lines: long = 0, compiled: long = 0, cached_units: long = 0,
        root: str = "", color: bool = false, links: bool = false, editor: str = "") -> str {
    let m = bs_mode(mode, "");
    let time = bs_time(ms);
    let size = bs_human_size(s.total);
    let left = bs_status_left(name, out, cached, color);
    if m == "none" { return "  " + left + "\n" };
    if m == "summary" {
        if cached { return "  " + left + " · " + size + " · " + time + "\n" };
        let res = "  " + left + " · " + size + " · " + time + "\n";
        let extra = bs_summary_line(s, root, color, links, editor);
        if extra != "" { res += "  " + extra + "\n"; };
        return res;
    };
    let res = "";
    if cached {
        res += "  " + left + " · " + size + " · " + time + "\n";
    } else {
        let plain = bs_status_left(name, out, cached, false);
        res += "  " + left + bs_pad_right(plain, 48)[len(plain):] + " " + time + "\n";
    };
    let counts = bs_counts_line(files, lines, compiled, cached_units);
    if counts != "" { res += "  " + counts + "\n"; };
    res += "\n";
    let body = if m == "full" { bs_full_lines(s, root, color, links, editor) }
        else { bs_breakdown_lines(s, root, color, links, editor) };
    for line in body { res += "  " + line + "\n"; };
    res
};

def bs_source_counts(paths: [str]) -> BsCounts {
    let seen: {str => bool} = {};
    let count = 0;
    let lines = 0;
    for p in paths {
        if p in seen { continue; };
        seen[p] = true;
        count += 1;
        match fs.read_text(p) {
            { value: text } => {
                if text != "" {
                    lines += text.count("\n") + (text.ends_with("\n") ? 0 : 1);
                };
            },
            { error: _ } => {}
        }
    };
    { files: count, lines: lines }
};
