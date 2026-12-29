// bookgen.y — unified Handbook + Reference site & PDF generator for Y.
//
// Reads:
//   - docs/book/SUMMARY.md and docs/book/*.md   (Handbook)
//   - examples/**/*.y and docs/compiler/examples/*.y (Linked project sources)
//   - src/y/std/                                (Public declarations and hover docs)
//   - docs/src/index.tex and docs/src/*.tex     (Formal Reference Manual)
//   - docs/web/{index.html, book.css, book.js}  (Frontend shell & ycc-web.js runtime)
//   - VERSION                                   (Compiler release version)
//
// Writes:
//   - docs/build/site/{index.html, book.css, book.js, book-data.js}
//   - docs/build/handbook.tex                   (Tectonic-ready Handbook PDF source)
//   - optional --extract-examples DIR           (Writes tagged examples by mode)
//   - optional --standalone FILE                (Single self-contained HTML preview)
//   - optional --engine FILE                    (Include a matching ycc-web.js)
//   - optional --previews DIR                   (Embed window and drawing previews)
//
// Run from the checkout root:
//   ./ycc run src/tools/bookgen.y -- --extract-examples DIR

import book_api;
import std.fs;
import std.img;
import std.json;
import std.path;
import std.struct;

type Heading = { id: str, text: str, level: long };
type Example = { id: str, title: str, chapter: str, mode: str, file: str, code: str, input: str, expected: str };
type Chapter = {
    id: str,
    num: str,
    title: str,
    part: str,
    kind: str,
    source: str,
    html: str,
    headings: [Heading]
};
type SummaryItem = { part: str, title: str, file: str };
type MdResult = {
    title: str,
    html: str,
    tex: str,
    headings: [Heading],
    examples: [Example]
};
type TexResult = {
    title: str,
    html: str,
    headings: [Heading]
};

// ── String & escaping helpers ────────────────────────────────────────────────

def html_escape(s: str) -> str {
    let out = s.replace("&", "&amp;");
    out = out.replace("<", "&lt;");
    out = out.replace(">", "&gt;");
    out = out.replace("\"", "&quot;");
    out
};

def json_escape(s: str) -> str {
    // Also safe to embed inside the standalone page's script tag.
    json.escape(s).replace("<", "\\u003c").replace(">", "\\u003e")
};

def tex_escape(s: str) -> str {
    if !s.contains("\\") { return tex_plain(s) }
    let parts = s.split("\\").map(tex_plain)
    if s.ends_with("\\") { parts += "" }
    "\\textbackslash{}".join(parts)
};

def tex_plain(s: str) -> str {
    let out = s.replace("{", "\\{");
    out = out.replace("}", "\\}");
    out = out.replace("#", "\\#");
    out = out.replace("$", "\\$");
    out = out.replace("%", "\\%");
    out = out.replace("&", "\\&");
    out = out.replace("_", "\\_");
    out = out.replace("^", "\\textasciicircum{}");
    out = out.replace("~", "\\textasciitilde{}");
    // Latin Modern needs TeX punctuation here. Never rewrite code listings.
    out.replace("—", "---").replace("“", "``").replace("”", "''")
};

def slugify(s: str) -> str {
    let low = s.lower();
    let out: [str] = [];
    let prev_dash = true;
    let n = len(low);
    for i in 0..n {
        let b = byte_at(low, i);
        let is_alnum = (b >= 97 && b <= 122) || (b >= 48 && b <= 57);
        if (is_alnum) {
            out += low[i:i + 1];
            prev_dash = false;
        } else if (!prev_dash) {
            out += "-";
            prev_dash = true;
        };
    };
    let res = "".join(out);
    if (res.ends_with("-")) {
        res = res[:len(res) - 1];
    };
    if (len(res) == 0) { "section" } else { res }
};

def pad2(n: long) -> str {
    if (n < 10) { "0" + (n as str) } else { n as str }
};

def strip_prefix(s: str, pre: str) -> str {
    if (s.starts_with(pre)) { s[len(pre):] } else { s }
};

def find_from(s: str, needle: str, start: long) -> long {
    if (start >= len(s)) { return -1; };
    s.index_of(needle, start)
};

// ── Markdown inline rendering ────────────────────────────────────────────────

// Only these example trees are included in the offline source reader.
def project_source(url: str) -> str {
    if url.starts_with("../../examples/") { return url[6:] }
    if url.starts_with("../compiler/examples/") { return "docs/" + url[3:] }
    ""
}

// Use a repository link for the PDF and for opening a new tab.
def book_url(url: str) -> str {
    let file = project_source(url)
    if file == "" { return url }
    if !file.ends_with(".y") || file.contains("..") || file.contains("\\") {
        eprintln("bookgen: not an example source ", file)
        exit(1)
    }
    if !fs.is_file(file) {
        eprintln("bookgen: missing example source ", file)
        exit(1)
    }
    "https://github.com/octo-kumo/ycc/blob/master/" + file
}

def md_inline_html(s: str) -> str {
    let out: [str] = [];
    let i = 0;
    let n = len(s);
    while (i < n) {
        let ch = s[i:i + 1];
        // Inline code `...`
        if (ch == "`") {
            let end = find_from(s, "`", i + 1);
            if (end > i) {
                out += "<code>" + html_escape(s[i + 1:end]) + "</code>";
                i = end + 1;
            } else {
                out += "`";
                i += 1;
            };
        }
        // Bold **...**
        else if (i + 1 < n && s[i:i + 2] == "**") {
            let end = find_from(s, "**", i + 2);
            if (end > i + 1) {
                out += "<strong>" + md_inline_html(s[i + 2:end]) + "</strong>";
                i = end + 2;
            } else {
                out += "**";
                i += 2;
            };
        }
        // Link [text](url)
        else if (ch == "[") {
            let rb = find_from(s, "](", i + 1);
            if (rb > i) {
                let rp = find_from(s, ")", rb + 2);
                if (rp > rb + 1) {
                    let label = s[i + 1:rb];
                    let link = s[rb + 2:rp]
                    let url = book_url(link)
                    if (url.ends_with(".md")) {
                        let target = path.stem(url);
                        out += "<a href=\"#chapter/" + html_escape(target) + "\" data-chapter=\"" + html_escape(target) + "\">" + md_inline_html(label) + "</a>";
                    } else {
                        let file = project_source(link)
                        let project = if file != "" {
                            " data-project=\"" + html_escape(file) + "\""
                        } else { "" }
                        out += "<a href=\"" + html_escape(url) + "\"" + project + " target=\"_blank\" rel=\"noopener\">" + md_inline_html(label) + "</a>"
                    };
                    i = rp + 1;
                } else {
                    out += "[";
                    i += 1;
                };
            } else {
                out += "[";
                i += 1;
            };
        }
        // Italic *...*
        else if (ch == "*" && (i + 1 < n && s[i + 1:i + 2] != " ")) {
            let end = find_from(s, "*", i + 1);
            if (end > i) {
                out += "<em>" + md_inline_html(s[i + 1:end]) + "</em>";
                i = end + 1;
            } else {
                out += "*";
                i += 1;
            };
        }
        else {
            let start = i
            i++
            while i < n && s[i] != 96 && s[i] != '*' && s[i] != '[' { i++ }
            out += html_escape(s[start:i])
        };
    };
    "".join(out)
};

def md_inline_tex(s: str) -> str {
    let out: [str] = [];
    let i = 0;
    let n = len(s);
    while (i < n) {
        let ch = s[i:i + 1];
        if (ch == "`") {
            let end = find_from(s, "`", i + 1);
            if (end > i) {
                out += "\\texttt{" + tex_escape(s[i + 1:end]) + "}";
                i = end + 1;
            } else {
                out += "`";
                i += 1;
            };
        }
        else if (i + 1 < n && s[i:i + 2] == "**") {
            let end = find_from(s, "**", i + 2);
            if (end > i + 1) {
                out += "\\textbf{" + md_inline_tex(s[i + 2:end]) + "}";
                i = end + 2;
            } else {
                out += "**";
                i += 2;
            };
        }
        else if (ch == "[") {
            let rb = find_from(s, "](", i + 1);
            if (rb > i) {
                let rp = find_from(s, ")", rb + 2);
                if (rp > rb + 1) {
                    let label = md_inline_tex(s[i + 1:rb])
                    let url = book_url(s[rb + 2:rp])
                    if url.ends_with(".md") {
                        out += "\\hyperref[chapter:" + path.stem(url) + "]{" + label + "}"
                    } else {
                        out += "\\href{" + tex_escape(url) + "}{" + label + "}"
                    }
                    i = rp + 1;
                } else {
                    out += "[";
                    i += 1;
                };
            } else {
                out += "[";
                i += 1;
            };
        }
        else {
            let start = i
            i++
            while i < n && s[i] != 96 && s[i] != '*' && s[i] != '[' { i++ }
            out += tex_escape(s[start:i])
        };
    };
    "".join(out)
};

def is_ordered_item(s: str) -> bool {
    let dot = index_of(s, ". ");
    if (dot <= 0 || dot > 3) { return false; };
    for i in 0..dot {
        let b = byte_at(s, i);
        if (b < 48 || b > 57) { return false; };
    };
    true
};

def ordered_item_body(s: str) -> str {
    let dot = index_of(s, ". ");
    if (dot < 0) { s } else { s[dot + 2:] }
};

def is_table_sep(s: str) -> bool {
    let t = s.trim();
    t.starts_with("|") && t.contains("---")
};

def split_table_row(s: str) -> [str] {
    let t = s.trim();
    if (t.starts_with("|")) { t = t[1:]; };
    if (t.ends_with("|")) { t = t[:len(t) - 1]; };
    let raw = t.split("|");
    let cells: [str] = [];
    foreach (c in raw) {
        cells += c.trim();
    };
    cells
};

def fence_field(meta: str, key: str, fallback: str) -> str {
    let prefix = key + "=\""
    let idx = index_of(meta, prefix);
    if (idx >= 0) {
        let rest = meta[idx + prefix.length:];
        let end = index_of(rest, "\"");
        if (end > 0) { return rest[:end]; };
    };
    fallback
};

// ── Markdown document parser (HTML + LaTeX + runnable snippets) ──────────────

// Use the same descriptions in the printed book, the reader and its
// examples filter. Only runnable examples have an editor in the reader.
def example_mode(mode: str) -> str {
    match mode {
        "runnable" => "Run in browser",
        "native" => "Run locally",
        "project" => "Multi-file lesson",
        "ui" => "Desktop window",
        "image" => "Draw a PNG",
        "check" => "Compile only",
        "web" => "Build for web",
        "kernel" => "Build a kernel",
        "error" => "Intentional error",
        "warning" => "Intentional warning",
        _ => ""
    }
}

// Keep a preview next to the exact program that produced it. The dimensions
// reserve its space even when the reader jumps directly to a later section.
def append_preview(file: str, alt: str, html: [str], tex: [str]) -> void {
    let { value: data } = fs.read(file) else {
        eprintln("bookgen: missing preview ", file)
        exit(1)
    }
    if img.format(data) != "png" {
        eprintln("bookgen: expected PNG preview ", file)
        exit(1)
    }
    let { value: im } = img.decode(data) else {
        eprintln("bookgen: invalid preview ", file)
        exit(1)
    }
    html += "<img class=\"example-preview\" alt=\"" + html_escape(alt) + "\" width=\"" + (im.w as str) +
    "\" height=\"" + (im.h as str) + "\" src=\"data:image/png;base64," + struct.b64_encode(data) + "\">"
    let width = min(400, im.w * 3 / 4)
    tex += "\\par\\noindent\\includegraphics[width=" + (width as str) + "bp]{" + file + "}\\par\n"
}

// Keep each short program with its result or illustration on the printed page.
const LISTING_START = "\\par\\addvspace{\\medskipamount}\\noindent\\begin{minipage}{\\linewidth}\\raggedright\n"
const LISTING_END = "\\end{minipage}\\par\\addvspace{\\medskipamount}\n"

def parse_markdown(md: str, chap_id: str, previews: str) -> MdResult {
    let lines = md.lines();
    let html: [str] = [];
    let tex: [str] = [];
    let headings: [Heading] = [];
    let examples: [Example] = [];
    let title = ""
    let previous = ""

    let i = 0;
    let n = len(lines);
    while (i < n) {
        let raw = lines[i];
        let trimmed = raw.trim();
        if trimmed.starts_with("#") { previous = "" }

        if (len(trimmed) == 0) {
            i += 1;
        }
        // Fenced code block ```
        else if (trimmed.starts_with("```")) {
            let meta = trimmed[3:].trim();
            let buf: [str] = [];
            i += 1;
            while (i < n && !lines[i].trim().starts_with("```")) {
                buf += lines[i];
                i += 1;
            };
            if i == n {
                eprintln("bookgen: unclosed code block in ", chap_id)
                exit(1)
            }
            i++
            let code = "\n".join(buf);

            let space = meta.index_of(" ")
            let mode = if space < 0 { meta } else { meta[:space] }
            let lang = if mode.starts_with("y,") { "y" } else { mode }
            let captioned = mode in ["input", "output", "diagnostic"]
            if lang == "y" || captioned {
                // An adjacent input/output fence extends the preceding box.
                // Intervening prose ends the group and can break normally.
                if captioned && tex.peek() == some(LISTING_END) { tex.pop(); }
                else { tex += LISTING_START }
            }
            let anchor = ""
            if mode.starts_with("y,") && example_mode(mode[2:]) != "" {
                let id = chap_id + "-ex-" + ((examples.length + 1) as str)
                let fallback = if headings.length { headings[headings.length - 1].text } else { title }
                let label = fence_field(meta, "title", fallback)
                let file = id + ".y"
                if mode == "y,project" {
                    file = fence_field(meta, "file", "")
                    if !file.ends_with(".y") || file.length < 3 || file.contains("/") || file.contains("\\")
                    || examples.some(ex => ex.file == file) {
                        eprintln("bookgen: expected a unique project filename in ", chap_id, ": ", file)
                        exit(1)
                    }
                    label = file + " — " + label
                }
                examples += { id, title: label, chapter: chap_id, mode: mode[2:], file, code, input: "", expected: "" }
                anchor = " id=\"" + html_escape(id) + "\""
                if mode == "y,runnable" {
                    html += "<div class=\"runnable-block\" data-example-id=\"" + html_escape(id) + "\" data-title=\"" + html_escape(label) + "\">"
                } else {
                    let context = example_mode(mode[2:])
                    html += "<div class=\"sample-label\">" + context + "</div>"
                    tex += "\\noindent\\textit{" + context + "}\\par\\nopagebreak\n"
                }
            } else if mode == "input" {
                if previous != "y,native" {
                    eprintln("bookgen: input must follow a native example in ", chap_id)
                    exit(1)
                }
                examples.peek()!.input = code + "\n"
            } else if mode == "output" {
                if !(previous in ["y,runnable", "y,native", "y,project", "input"]) {
                    eprintln("bookgen: output must follow a runnable, native or project example in ", chap_id)
                    exit(1)
                }
                examples.peek()!.expected = code + "\n"
            } else if mode == "diagnostic" {
                if !(previous in ["y,error", "y,warning"]) || code == "" {
                    eprintln("bookgen: diagnostic must follow an error or warning example in ", chap_id)
                    exit(1)
                }
                examples.peek()!.expected = code + "\n"
            } else if mode.starts_with("y,") {
                eprintln("bookgen: unknown example mode ", mode, " in ", chap_id)
                exit(1)
            }
            previous = mode
            if captioned {
                let caption = if mode == "input" { "Standard input" }
                else if mode == "output" { "Expected output" }
                else { "Expected diagnostic" }
                html += "<div class=\"sample-label\">" + caption + "</div>"
                tex += "\\noindent\\textbf{" + caption + "}\\par\\nopagebreak\n"
            }
            html += "<pre" + anchor + " class=\"static-code\"><code class=\"lang-" + html_escape(lang) + "\">" + html_escape(code) + "</code></pre>"
            if mode == "y,runnable" { html += "</div>" }
            if lang == "y" {
                tex += "\\begin{lstlisting}\n" + code + "\n\\end{lstlisting}\n"
            } else {
                // Match the type size of the Y listing immediately above.
                tex += "\\begingroup\\small\n\\begin{verbatim}\n" + code + "\n\\end{verbatim}\n\\endgroup\n"
            }
            if mode in ["y,ui", "y,image"] && previews != "" {
                let ex = examples.peek()!
                let alt = fence_field(meta, "alt", ex.title)
                append_preview(path.join(previews, ex.id + ".png"), alt, html, tex)
            }
            if lang == "y" || captioned { tex += LISTING_END }
        }
        // Headings
        else if (trimmed.starts_with("# ")) {
            if title != "" {
                eprintln("bookgen: duplicate title in ", chap_id)
                exit(1)
            }
            title = trimmed[2:].trim();
            tex += "\\section{" + md_inline_tex(title) + "}\\label{chapter:" + chap_id + "}\n"
            i += 1;
        }
        else if (trimmed.starts_with("## ")) {
            let h = trimmed[3:].trim();
            let hid = slugify(h);
            headings += { id: hid, text: h, level: 2 };
            html += "<h2 id=\"" + html_escape(hid) + "\">" + md_inline_html(h) + "</h2>";
            tex += "\\subsection{" + md_inline_tex(h) + "}\n";
            i += 1;
        }
        else if (trimmed.starts_with("### ")) {
            let h = trimmed[4:].trim();
            let hid = slugify(h);
            headings += { id: hid, text: h, level: 3 };
            html += "<h3 id=\"" + html_escape(hid) + "\">" + md_inline_html(h) + "</h3>";
            tex += "\\subsubsection{" + md_inline_tex(h) + "}\n";
            i += 1;
        }
        // Blockquote / callout
        else if (trimmed.starts_with(">")) {
            let q: [str] = [];
            while (i < n && lines[i].trim().starts_with(">")) {
                let ql = lines[i].trim();
                ql = if (ql.starts_with("> ")) { ql[2:] } else { ql[1:] };
                q += ql;
                i += 1;
            };
            let body = " ".join(q);
            html += "<aside class=\"callout\">" + md_inline_html(body) + "</aside>";
            tex += "\\begin{quote}" + md_inline_tex(body) + "\\end{quote}\n";
        }
        // Markdown table
        else if (trimmed.starts_with("|") && i + 1 < n && is_table_sep(lines[i + 1])) {
            let headers = split_table_row(trimmed);
            i += 2;
            let rows: [[str]] = [];
            while (i < n && lines[i].trim().starts_with("|")) {
                rows += split_table_row(lines[i]);
                i += 1;
            };
            html += "<div class=\"table-wrap\"><table><thead><tr>";
            foreach (h in headers) {
                html += "<th>" + md_inline_html(h) + "</th>";
            };
            html += "</tr></thead><tbody>";
            foreach (r in rows) {
                html += "<tr>";
                foreach (c in r) {
                    html += "<td>" + md_inline_html(c) + "</td>";
                };
                html += "</tr>";
            };
            html += "</tbody></table></div>";

            // Compact LaTeX table
            let cols: [str] = [];
            foreach (h in headers) { cols += "l"; };
            tex += "\\begin{tabular}{" + "".join(cols) + "}\n\\hline\n";
            let th_cells: [str] = [];
            foreach (h in headers) { th_cells += "\\textbf{" + md_inline_tex(h) + "}"; };
            tex += " & ".join(th_cells) + " \\\\\n\\hline\n";
            foreach (r in rows) {
                let td_cells: [str] = [];
                foreach (c in r) { td_cells += md_inline_tex(c); };
                tex += " & ".join(td_cells) + " \\\\\n";
            };
            tex += "\\hline\n\\end{tabular}\n\n";
        }
        // Unordered list
        else if (trimmed.starts_with("- ") || trimmed.starts_with("* ")) {
            html += "<ul>";
            tex += "\\begin{itemize}\n";
            while (i < n) {
                let lt = lines[i].trim();
                if (lt.starts_with("- ") || lt.starts_with("* ")) {
                    let body = lt[2:].trim();
                    html += "<li>" + md_inline_html(body) + "</li>";
                    tex += "\\item " + md_inline_tex(body) + "\n";
                    i += 1;
                } else {
                    break;
                };
            };
            html += "</ul>";
            tex += "\\end{itemize}\n";
        }
        // Ordered list
        else if (is_ordered_item(trimmed)) {
            html += "<ol>";
            tex += "\\begin{enumerate}\n";
            while (i < n && is_ordered_item(lines[i].trim())) {
                let body = ordered_item_body(lines[i].trim());
                html += "<li>" + md_inline_html(body) + "</li>";
                tex += "\\item " + md_inline_tex(body) + "\n";
                i += 1;
            };
            html += "</ol>";
            tex += "\\end{enumerate}\n";
        }
        // Paragraph
        else {
            let p: [str] = [];
            while (i < n) {
                let lt = lines[i].trim();
                if (len(lt) == 0 || lt.starts_with("#") || lt.starts_with("```") || lt.starts_with(">") || lt.starts_with("- ") || lt.starts_with("* ") || lt.starts_with("|") || is_ordered_item(lt)) {
                    break;
                };
                p += lt;
                i += 1;
            };
            if p.length == 0 {
                eprintln("bookgen: unsupported markup in ", chap_id, ": ", raw)
                exit(1)
            }
            let para = " ".join(p);
            html += "<p>" + md_inline_html(para) + "</p>";
            tex += md_inline_tex(para) + "\n\n";
        };
    };

    for ex in examples {
        if (ex.mode == "error" || ex.mode == "warning") && ex.expected == "" {
            eprintln("bookgen: missing diagnostic for ", ex.id)
            exit(1)
        }
    }
    { title: title, html: "\n".join(html), tex: "\n".join(tex), headings: headings, examples: examples }
};

// ── LaTeX Reference parser (docs/src/*.tex -> HTML) ──────────────────────────

def strip_tex_comment(line: str) -> str {
    let i = 0;
    let n = len(line);
    while (i < n) {
        if (line[i:i + 1] == "%") {
            if (i == 0 || line[i - 1:i] != "\\") {
                return line[:i];
            };
        };
        i += 1;
    };
    line
};

def find_matching_brace(s: str, open_pos: long) -> long {
    let depth = 0;
    let i = open_pos;
    let n = len(s);
    while (i < n) {
        let ch = s[i:i + 1];
        if (ch == "\\" && i + 1 < n) {
            i += 2;
        } else if (ch == "{") {
            depth += 1;
            i += 1;
        } else if (ch == "}") {
            depth -= 1;
            if (depth == 0) { return i; };
            i += 1;
        } else {
            i += 1;
        };
    };
    -1
};

def expand_tex_inputs(ref_dir: str, text: str, depth: long) -> str {
    if (depth > 8) { return text; };
    let out: [str] = [];
    let lines = text.lines();
    foreach (line in lines) {
        let t = strip_tex_comment(line).trim();
        if (t.starts_with("\\input{") && t.ends_with("}")) {
            let name = t[7:len(t) - 1].trim();
            if (!name.ends_with(".tex")) { name = name + ".tex"; };
            let full = path.join(ref_dir, name);
            out += expand_tex_inputs(ref_dir, must_read(full), depth + 1)
        } else {
            out += line;
        };
    };
    "\n".join(out)
};

// A small vocabulary for the notation used by the manual. Code spans use
// the same escapes but never turn -- or a pair of quotes into punctuation.
const TEX_SYMBOLS = {
    "bs": "\\", "textbackslash": "\\", "textasciitilde": "~", "textasciicircum": "^",
    "ldots": "…", "dots": "…", "mid": "|", "quad": " ", "qquad": " ",
    "times": "×", "cdot": "·", "div": "÷", "bmod": "mod", "in": "∈",
    "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "ne": "≠", "neq": "≠",
    "to": "→", "rightarrow": "→", "equiv": "≡", "lesssim": "≲", "pm": "±",
    "lfloor": "⌊", "rfloor": "⌋", "infty": "∞", "pi": "π", "epsilon": "ε",
    "iota": "ι", "beta": "β", "S": "\xc2\xa7", "LaTeX": "LaTeX"
}

const TEX_BREAKS = ['\\', '$', '~', '{', '}', '^', '_', '-', 96b, 39b]

def tex_inline_html(s: str, mode: str = "text") -> str {
    let out: [str] = []
    let i = 0
    while i < s.length {
        let ch = s[i]
        if ch == '\\' && i + 1 < s.length {
            i++
            let start = i
            while i < s.length {
                let c = s[i]
                if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z') { break }
                i++
            }
            if start == i {
                let c = s[i]
                if c == '\\' { out += "<br>" }
                else if c == ',' || c == ';' { out += " " }
                else if c != '[' && c != ']' && c != '!' { out += html_escape(s[i:i + 1]) }
                i++
                continue
            }
            let cmd = s[start:i]
            if let some(symbol) = TEX_SYMBOLS[cmd] {
                out += symbol
                if symbol == "\\" && i < s.length && s[i] == ' ' { i++ }
            } else if cmd in ["ln", "log", "sin", "cos", "sinh", "cosh", "tanh", "arcsin", "max", "exp"] {
                out += cmd
            } else if cmd == "allowbreak" {
                if i < s.length && s[i] == ' ' { i++ }
                out += "<wbr>"
            } else if i < s.length && s[i] == '{' {
                let close = find_matching_brace(s, i)
                if close < 0 { continue }
                let inner = s[i + 1:close]
                i = close + 1
                if cmd == "ref" {
                    out += "<span class=\"tex-ref\">" + html_escape(inner) + "</span>"
                } else if cmd in ["ic", "y", "ty", "texttt", "code"] {
                    let body = self(inner, "code")
                    out += if mode == "code" { body } else { "<code>" + body + "</code>" }
                } else if cmd == "textbf" {
                    out += "<strong>" + self(inner, mode) + "</strong>"
                } else if cmd == "emph" || cmd == "textit" {
                    out += "<em>" + self(inner, mode) + "</em>"
                } else if cmd == "sqrt" {
                    out += "√(" + self(inner, mode) + ")"
                } else if cmd != "label" && cmd != "texorpdfstring" {
                    out += self(inner, mode)
                }
            }
        } else if ch == '$' {
            let end = find_from(s, "$", i + 1)
            if end > i {
                out += "<span class=\"math\">" + self(s[i + 1:end], "math") + "</span>"
                i = end + 1
            } else {
                out += "$"
                i++
            }
        } else if mode == "math" && (ch == '^' || ch == '_') && i + 1 < s.length {
            let tag = if ch == '^' { "sup" } else { "sub" }
            i++
            let close = if s[i] == '{' { find_matching_brace(s, i) } else { -1 }
            let body = if close > i { self(s[i + 1:close], mode) } else { html_escape(s[i:i + 1]) }
            out += "<" + tag + ">" + body + "</" + tag + ">"
            i = if close > i { close + 1 } else { i + 1 }
        } else if ch == '~' {
            out += " "
            i++
        } else if mode == "text" && i + 2 < s.length && s[i:i + 3] == "---" {
            out += "—"
            i += 3
        } else if mode == "text" && i + 1 < s.length && s[i:i + 2] == "--" {
            out += "–"
            i += 2
        } else if mode == "text" && i + 1 < s.length && s[i:i + 2] == "``" {
            out += "“"
            i += 2
        } else if mode == "text" && i + 1 < s.length && s[i:i + 2] == "''" {
            out += "”"
            i += 2
        } else if ch == '{' || ch == '}' {
            i++
        } else {
            let start = i
            i++
            while i < s.length && !(s[i] in TEX_BREAKS) { i++ }
            out += html_escape(s[start:i])
        }
    }
    "".join(out)
}

// Ampersands escaped inside a Y operator are not alignment points.
def tex_cells(s: str) -> [str] {
    let cells: [str] = []
    let start = 0
    let i = 0
    while i < s.length {
        if s[i] == '\\' { i += 2; continue }
        if s[i] == '&' {
            cells += s[start:i]
            start = i + 1
        }
        i++
    }
    cells += s[start:]
    cells
}

def extract_tex_arg(line: str, cmd: str) -> str {
    let idx = index_of(line, cmd + "{");
    if (idx < 0) { return ""; };
    let open = idx + len(cmd);
    let close = find_matching_brace(line, open);
    if (close > open) { line[open + 1:close] } else { "" }
};

type TexLink = { chapter: str, anchor: str, title: str }
type TexList = { tag: str, item_end: str }

// References can point forward across files. Resolve only after reading labels.
def tex_links(html: str, refs: { str => TexLink }) -> str {
    let marker = "<span class=\"tex-ref\">"
    if !html.contains(marker) { return html }
    let parts = html.split(marker)
    let out = [parts[0]]
    for part in parts[1:] {
        let end = part.index_of("</span>")
        let key = part[:end]
        let some(link) = refs[key] else {
            eprintln("bookgen: missing reference ", key)
            exit(1)
        }
        let url = "#chapter/" + link.chapter
        if link.anchor != "" { url += "/" + link.anchor }
        out += "<a href=\"" + url + "\" data-chapter=\"" + link.chapter + "\" data-anchor=\"" + link.anchor + "\">" + html_escape(link.title) + "</a>"
        out += part[end + 7:]
    }
    "".join(out)
}

def parse_tex_chapter(tex_src: str, chap_id: str, refs: { str => TexLink }) -> TexResult {
    let lines = tex_src.lines();
    let html: [str] = [];
    let headings: [Heading] = [];
    let title = chap_id;

    let i = 0;
    let n = len(lines);
    let lists: [TexList] = []
    let anchors: { str => bool } = {}
    let para: [str] = [];

    let flush_para = def () {
        if (len(para) > 0) {
            let joined = " ".join(para).trim();
            if (len(joined) > 0) {
                html += "<p>" + tex_inline_html(joined) + "</p>";
            };
            para = [];
        };
    };

    let close_item = () => {
        if let some(list) = lists.peek() {
            html += list.item_end
            list.item_end = ""
        }
    }

    while (i < n) {
        let raw = lines[i];
        let clean = strip_tex_comment(raw).trim()
        if clean.starts_with("\\noindent") {
            clean = strip_prefix(clean, "\\noindent").trim()
        }

        if (len(clean) == 0) {
            flush_para();
            i += 1;
        }
        else if (clean.starts_with("\\begin{lstlisting}")) {
            flush_para();
            let buf: [str] = [];
            i += 1;
            while (i < n && !lines[i].trim().starts_with("\\end{lstlisting}")) {
                buf += lines[i];
                i += 1;
            };
            if (i < n) { i += 1; };
            let code = "\n".join(buf)
            let lang = if code.starts_with("$ ") { "console" }
            else if code.starts_with("[package]") { "toml" }
            else { "y" }
            html += "<pre class=\"static-code\"><code class=\"lang-" + lang + "\">" + html_escape(code) + "</code></pre>"
        }
        else if (clean.starts_with("\\begin{verbatim}")) {
            flush_para();
            let buf: [str] = [];
            i += 1;
            while (i < n && !lines[i].trim().starts_with("\\end{verbatim}")) {
                buf += lines[i];
                i += 1;
            };
            if (i < n) { i += 1; };
            html += "<pre class=\"static-code\"><code class=\"lang-text\">" + html_escape("\n".join(buf)) + "</code></pre>";
        }
        else if clean.starts_with("\\begin{align*}") {
            flush_para()
            let grammar: [str] = []
            i++
            while i < n && !lines[i].trim().starts_with("\\end{align*}") {
                grammar += " ".join(tex_cells(strip_tex_comment(lines[i]).trim()))
                i++
            }
            i++
            html += "<div class=\"grammar\">" + tex_inline_html(" ".join(grammar)) + "</div>"
        }
        else if (clean.starts_with("\\begin{tabular}")) {
            flush_para();
            let rows_html: [str] = [];
            i += 1;
            let row_buf: [str] = [];
            while (i < n && !lines[i].trim().starts_with("\\end{tabular}")) {
                let lt = strip_tex_comment(lines[i]).trim();
                if (len(lt) > 0 && !lt.starts_with("\\toprule") && !lt.starts_with("\\midrule") && !lt.starts_with("\\bottomrule") && !lt.starts_with("\\hline")) {
                    row_buf += lt;
                    if (lt.ends_with("\\\\")) {
                        let joined = " ".join(row_buf);
                        joined = joined[:len(joined) - 2].trim();
                        let cells = tex_cells(joined);
                        let tag = if (len(rows_html) == 0) { "th" } else { "td" };
                        let r_out: [str] = ["<tr>"];
                        foreach (c in cells) {
                            r_out += "<" + tag + ">" + tex_inline_html(c.trim()) + "</" + tag + ">";
                        };
                        r_out += "</tr>";
                        rows_html += "".join(r_out);
                        row_buf = [];
                    };
                };
                i += 1;
            };
            if (i < n) { i += 1; };
            if (len(rows_html) > 0) {
                html += "<div class=\"table-wrap\"><table>" + "\n".join(rows_html) + "</table></div>";
            };
        }
        else if clean.starts_with("\\begin{itemize}") || clean.starts_with("\\begin{enumerate}") || clean.starts_with("\\begin{description}") {
            flush_para()
            let tag = if clean.starts_with("\\begin{description}") { "dl" } else if clean.starts_with("\\begin{itemize}") { "ul" } else { "ol" }
            lists += { tag, item_end: "" }
            html += "<" + tag + ">"
            i++
        } else if clean.starts_with("\\end{itemize}") || clean.starts_with("\\end{enumerate}") || clean.starts_with("\\end{description}") {
            flush_para()
            close_item()
            html += "</" + lists.pop()!.tag + ">"
            i++
        } else if clean.starts_with("\\item") {
            flush_para()
            close_item()
            let list = lists.peek()!
            let rest = clean[5:].trim()
            let label = ""
            i++
            if rest.starts_with("[") {
                while !rest.contains("]") && i < n {
                    rest += " " + strip_tex_comment(lines[i]).trim()
                    i++
                }
                let rb = rest.index_of("]")
                label = tex_inline_html(rest[1:rb])
                rest = rest[rb + 1:].trim()
            }
            if list.tag == "dl" {
                html += "<dt>" + label + "</dt><dd>"
                list.item_end = "</dd>"
            } else {
                html += "<li>"
                if label != "" { html += "<strong>" + label + "</strong>" }
                list.item_end = "</li>"
            }
            if rest != "" { para += rest }
        } else if clean.starts_with("\\section{") || clean.starts_with("\\section*{") {
            flush_para()
            let cmd = if clean.starts_with("\\section*{") { "\\section*" } else { "\\section" }
            title = extract_tex_arg(clean, cmd)
            i++
        } else if clean.starts_with("\\subsection") || clean.starts_with("\\subsubsection") || clean.starts_with("\\paragraph{") {
            flush_para()
            let level = if clean.starts_with("\\subsection") { 2 } else { 3 }
            let open = clean.index_of("{")
            let end = find_matching_brace(clean, open)
            let rendered = tex_inline_html(clean[open + 1:end])
            let h = rendered.replace("<code>", "").replace("</code>", "")
            let hid = slugify(h)
            if hid in anchors { hid += "-" + (headings.length as str) }
            anchors[hid] = true
            headings += { id: hid, text: h, level }
            let tag = "h" + (level as str)
            html += "<" + tag + " id=\"" + hid + "\">" + rendered + "</" + tag + ">"
            let rest = clean[end + 1:].trim()
            if rest != "" { para += rest }
            i++
        } else if clean.starts_with("\\label{") {
            let key = extract_tex_arg(clean, "\\label")
            let target: TexLink = { chapter: chap_id, anchor: "", title }
            if let some(h) = headings.peek() {
                target.anchor = h.id
                target.title = h.text
            }
            if key.starts_with("eq:") {
                flush_para()
                target.anchor = slugify(key)
                target.title = key[3:]
                html += "<span id=\"" + target.anchor + "\"></span>"
            }
            refs[key] = target
            i++
        } else if clean.starts_with("\\begin{") || clean.starts_with("\\end{") || clean.starts_with("\\setlength{") || clean in ["\\begingroup", "\\endgroup", "\\medskip", "\\smallskip", "\\bigskip", "\\newpage", "\\clearpage"] {
            flush_para()
            i++
        } else {
            para += clean
            i++
        }
    }

    flush_para()
    { title: title, html: "\n".join(html), headings: headings }
};

// ── SUMMARY.md and index.tex parsers ─────────────────────────────────────────

def parse_summary(text: str) -> [SummaryItem] {
    let items: [SummaryItem] = [];
    let current_part = "Handbook";
    foreach (line in text.lines()) {
        let t = line.trim();
        if (t.starts_with("## ")) {
            current_part = t[3:].trim();
        } else if (t.starts_with("- [")) {
            let rb = index_of(t, "](");
            if (rb > 3) {
                let rp = find_from(t, ")", rb + 2);
                if (rp > rb + 2) {
                    let title = t[3:rb].trim();
                    let file = t[rb + 2:rp].trim();
                    items += { part: current_part, title: title, file: file };
                };
            };
        };
    };
    items
};

def parse_ref_index(text: str) -> [str] {
    let files: [str] = [];
    foreach (line in text.lines()) {
        let t = strip_tex_comment(line).trim();
        if (t.starts_with("\\input{") && t.ends_with("}")) {
            let name = t[7:len(t) - 1].trim();
            if (!name.ends_with(".tex")) { name = name + ".tex"; };
            files += name;
        };
    };
    files
};

// ── JSON serialization ───────────────────────────────────────────────────────

def headings_to_json(hs: [Heading]) -> str {
    let parts: [str] = [];
    foreach (h in hs) {
        parts += "{\"id\":\"" + json_escape(h.id) + "\",\"text\":\"" + json_escape(h.text) + "\",\"level\":" + (h.level as str) + "}";
    };
    "[" + ",".join(parts) + "]"
};

def chapter_to_json(c: Chapter) -> str {
    "{" +
    "\"id\":\"" + json_escape(c.id) + "\"," +
    "\"num\":\"" + json_escape(c.num) + "\"," +
    "\"title\":\"" + json_escape(c.title) + "\"," +
    "\"part\":\"" + json_escape(c.part) + "\"," +
    "\"kind\":\"" + json_escape(c.kind) + "\"," +
    "\"source\":\"" + json_escape(c.source) + "\"," +
    "\"headings\":" + headings_to_json(c.headings) + "," +
    "\"html\":\"" + json_escape(c.html) + "\"" +
    "}"
};

def example_to_json(e: Example) -> str {
    "{" +
    "\"id\":\"" + json_escape(e.id) + "\"," +
    "\"title\":\"" + json_escape(e.title) + "\"," +
    "\"chapter\":\"" + json_escape(e.chapter) + "\"," +
    "\"mode\":\"" + json_escape(e.mode) + "\"," +
    "\"context\":\"" + example_mode(e.mode) + "\"," +
    "\"code\":\"" + json_escape(e.code) + "\"" +
    "}"
};

// ── File I/O helpers ─────────────────────────────────────────────────────────

def must_read(p: str) -> str {
    if let { value: text } = fs.read_text(p) {
        text
    } else {
        eprint("bookgen: cannot read " + p + "\n");
        exit(1);
        ""
    }
};

def must_write(p: str, text: str) {
    let dir = path.dirname(p);
    if (len(dir) > 0 && dir != ".") {
        fs.make_dirs(dir);
    };
    if let { value: _ } = fs.write_text(p, text) {
        // ok
    } else {
        eprint("bookgen: cannot write " + p + "\n");
        exit(1);
    };
};

// Level four entries are search anchors, not hundreds of sidebar items.
def append_api(chapter: MdResult, name: str) -> void {
    let html = ["<h2 id=\"api\">Public API</h2>"]
    let tex = ["\\subsection{Public API}\n"]
    chapter.headings += { id: "api", text: "Public API", level: 2 }
    let groups: { str => [book_api.Entry] } = {}
    for entry in book_api.entries(name) {
        if !(entry.group in groups) { groups[entry.group] = [] }
        let members = groups[entry.group]!
        members += entry
    }
    for group, entries in groups {
        let group_id = "api-" + slugify(group)
        chapter.headings += { id: group_id, text: group, level: 3 }
        html += "<h3 id=\"" + group_id + "\">" + html_escape(group) + "</h3>"
        tex += "\\subsubsection{" + tex_escape(group) + "}\n"
        let counts: { str => long } = {}
        for entry in entries {
            let key = slugify(entry.name)
            let n = (counts[key] ?? 0) + 1
            counts[key] = n
            let id = group_id + "-" + key
            if n > 1 { id += "-" + (n as str) }
            let label = "std." + name + "."
            if group.ends_with(" methods") {
                label += group[:group.length - len(" methods")].split("<")[0] + "."
            }
            label += entry.name
            if group == "Constructors" { label = "new " + label }
            if n > 1 { label += " (overload " + (n as str) + ")" }
            chapter.headings += { id, text: label, level: 4 }
            html += "<pre id=\"" + id + "\" class=\"static-code\"><code class=\"lang-y\">" + html_escape(entry.signature) + "</code></pre>"
            tex += LISTING_START
            tex += "\\begin{lstlisting}\n" + entry.signature + "\n\\end{lstlisting}\n"
            if entry.doc != "" {
                html += "<p>" + md_inline_html(entry.doc) + "</p>"
                tex += md_inline_tex(entry.doc) + "\\par\n"
            }
            tex += LISTING_END
        }
    }
    chapter.html += "\n".join(html)
    chapter.tex += "\n".join(tex)
}

// Work from rendered links, not Markdown-like text in a code block.
def linked_targets(html: str, attr: str) -> [str] {
    let targets: [str] = []
    let key = attr + "=\""
    let pos = html.index_of(key)
    while pos >= 0 {
        let start = pos + key.length
        let end = html.index_of("\"", start)
        targets += html[start:end]
        pos = html.index_of(key, end)
    }
    targets
}

// ── Main entry point ─────────────────────────────────────────────────────────

def main(args: [str]) -> long {
    let book_dir = "docs/book";
    let ref_dir = "docs/src";
    let web_dir = "docs/web";
    let out_dir = "docs/build/site";
    let tex_out = "docs/build/handbook.tex";
    let extract_dir = "";
    let standalone_out = "";
    let engine_file = ""
    let previews = ""

    let i = 1;
    while (i < len(args)) {
        let a = args[i];
        if (a == "--book" && i + 1 < len(args)) { book_dir = args[i + 1]; i += 2; }
        else if (a == "--ref" && i + 1 < len(args)) { ref_dir = args[i + 1]; i += 2; }
        else if (a == "--web" && i + 1 < len(args)) { web_dir = args[i + 1]; i += 2; }
        else if (a == "--out" && i + 1 < len(args)) { out_dir = args[i + 1]; i += 2; }
        else if (a == "--tex" && i + 1 < len(args)) { tex_out = args[i + 1]; i += 2; }
        else if (a == "--extract-examples" && i + 1 < len(args)) { extract_dir = args[i + 1]; i += 2; }
        else if (a == "--standalone" && i + 1 < len(args)) { standalone_out = args[i + 1]; i += 2; }
        else if a == "--engine" && i + 1 < len(args) { engine_file = args[i + 1]; i += 2 }
        else if a == "--previews" && i + 1 < len(args) { previews = args[i + 1]; i += 2 }
        else { eprintln("bookgen: unknown or incomplete option ", a); return 1 }
    };

    let version = "0.1";
    if let { value: vtext } = fs.read_text("VERSION") {
        let vt = vtext.trim();
        if (len(vt) > 0) { version = vt; };
    };

    let chapters: [Chapter] = [];
    let all_examples: [Example] = [];
    let handbook_tex: [str] = [];

    // 1. Parse Handbook from docs/book/SUMMARY.md
    let summary_text = must_read(path.join(book_dir, "SUMMARY.md"));
    let summary = parse_summary(summary_text);
    let h_num = 0;
    let part = ""
    handbook_tex += "\\title{The Y Handbook}\\author{The Y compiler project}\\date{}\\maketitle\\setcounter{tocdepth}{1}\\tableofcontents\n"
    handbook_tex += "\\widowpenalty=10000\\clubpenalty=10000\n"
    foreach (item in summary) {
        h_num += 1;
        let md_path = path.join(book_dir, item.file);
        let md_text = must_read(md_path);
        let cid = path.stem(item.file);
        if chapters.some(c => c.id == cid) {
            eprintln("bookgen: duplicate chapter ", cid)
            return 1
        }
        let parsed = parse_markdown(md_text, cid, previews);
        if parsed.title != item.title {
            eprintln("bookgen: title in ", md_path, " must match SUMMARY.md: ", item.title)
            return 1
        }
        if cid.starts_with("std-") {
            let name = cid[4:]
            let required = "import std." + name + ";"
            if !parsed.examples.some(ex => ex.mode != "error" && ex.code.lines().some(line => line.trim().starts_with(required))) {
                eprintln("bookgen: missing example for std.", name)
                return 1
            }
            append_api(parsed, name)
        }
        let anchors: { str => bool } = {}
        for heading in parsed.headings {
            if heading.id in anchors {
                eprintln("bookgen: duplicate section ", heading.id, " in ", cid)
                return 1
            }
            anchors[heading.id] = true
        }
        if item.part != part {
            part = item.part
            handbook_tex += "\\clearpage\\part*{" + tex_escape(part) + "}\\addcontentsline{toc}{part}{" + tex_escape(part) + "}\n"
        } else {
            handbook_tex += "\\clearpage\n"
        }
        chapters += {
            id: cid,
            num: pad2(h_num),
            title: item.title,
            part: item.part,
            kind: "handbook",
            source: md_path,
            html: parsed.html,
            headings: parsed.headings
        };
        foreach (ex in parsed.examples) {
            all_examples += ex;
        };
        handbook_tex += "% Source: " + md_path + "\n" + parsed.tex;
    };

    let projects: { str => bool } = {}
    for chapter in chapters {
        for target in linked_targets(chapter.html, "data-chapter") {
            if !chapters.some(c => c.id == target) {
                eprintln("bookgen: unknown chapter ", target, " linked from ", chapter.source)
                return 1
            }
        }
        for file in linked_targets(chapter.html, "data-project") { projects[file] = true }
    }
    if book_dir == "docs/book" {
        if let { value: files } = fs.list_dir(book_dir) {
            let metadata = ["PLAN.md", "README.md", "SUMMARY.md"]
            for file in files {
                if !file.ends_with(".md") || file in metadata { continue }
                if !summary.some(item => item.file == file) {
                    eprintln("bookgen: chapter not in SUMMARY.md: ", file)
                    return 1
                }
            }
        } else {
            eprintln("bookgen: cannot enumerate ", book_dir)
            return 1
        }
        let directory = chapters.find(c => c.id == "12-targets-and-stdlib")
        for name in book_api.modules() {
            if !chapters.some(c => c.id == "std-" + name) {
                eprintln("bookgen: missing chapter for std.", name)
                return 1
            }
            if directory == none || !directory!.html.contains("data-chapter=\"std-" + name + "\"") {
                eprintln("bookgen: missing directory link for std.", name)
                return 1
            }
        }
    }

    // Keep portable examples at the root; segregate those needing a host.
    if (len(extract_dir) > 0) {
        fs.make_dirs(extract_dir);
        foreach (ex in all_examples) {
            let dir = if ex.mode == "runnable" { extract_dir } else { path.join(extract_dir, ex.mode) }
            // Sibling imports and embed paths must see the lesson's filenames.
            if ex.mode == "project" { dir = path.join(dir, ex.chapter) }
            let base = path.join(dir, path.stem(ex.file))
            must_write(path.join(dir, ex.file), ex.code + "\n")
            if ex.input != "" { must_write(base + ".input", ex.input) }
            if ex.expected != "" { must_write(base + ".expected", ex.expected) }
        };
        if projects.length {
            must_write(path.join(extract_dir, "projects.txt"), "\n".join(keys(projects)) + "\n")
        }
        println("bookgen: extracted ", len(all_examples), " examples to ", extract_dir);
        return 0;
    };

    // 2. Parse Formal Reference Manual from docs/src/index.tex
    let ref_index_path = path.join(ref_dir, "index.tex");
    if (fs.exists(ref_index_path)) {
        let idx_text = must_read(ref_index_path);
        let ref_files = parse_ref_index(idx_text);
        let r_num = 0
        let refs: { str => TexLink } = {}
        for rf in ref_files {
            let full = path.join(ref_dir, rf)
            let expanded = expand_tex_inputs(ref_dir, must_read(full), 0)
            // One source file can contain several top-level sections.
            for index, part in expanded.split("\n\\section{") {
                let source = if index == 0 { part } else { "\\section{" + part }
                let cid = "ref-" + path.stem(rf)
                if index > 0 { cid += "-" + slugify(extract_tex_arg(source, "\\section")) }
                let parsed = parse_tex_chapter(source, cid, refs)
                r_num++
                chapters += {
                    id: cid, num: "R" + pad2(r_num), title: parsed.title,
                    part: "Language Reference", kind: "reference",
                    source: full, html: parsed.html, headings: parsed.headings
                }
            }
        }
        for chapter in chapters {
            if chapter.kind == "reference" { chapter.html = tex_links(chapter.html, refs) }
        }
    }

    // 3. Emit Tectonic-ready Handbook LaTeX source
    if (len(tex_out) > 0) {
        let tex_doc = "% Generated by src/tools/bookgen.y from docs/book/*.md\n" +
        "% Compile with: cat docs/src/_preamble.tex docs/build/handbook.tex docs/src/_postamble.tex | tectonic --outdir docs/build -\n\n" +
        "\n".join(handbook_tex);
        must_write(tex_out, tex_doc);
    };

    // 4. Emit unified JSON payload (book-data.js)
    let chap_json: [str] = [];
    foreach (c in chapters) { chap_json += chapter_to_json(c); };
    let ex_json: [str] = [];
    foreach (e in all_examples) { ex_json += example_to_json(e); };
    let project_json: [str] = []
    for file, _ in projects {
        project_json += "\"" + json_escape(file) + "\":\"" + json_escape(must_read(file)) + "\""
    }

    let engine = if engine_file == "" { "" } else { must_read(engine_file) }
    let engine_url = if engine == "" { "" } else { "ycc-web.js" }
    let data_js = "window.Y_BOOK_DATA = {\n" +
    "  \"engine\": \"" + engine_url + "\",\n" +
    "  \"version\": \"" + json_escape(version) + "\",\n" +
    "  \"chapters\": [" + ",\n".join(chap_json) + "],\n" +
    "  \"projects\": {" + ",\n".join(project_json) + "},\n" +
    "  \"examples\": [" + ",\n".join(ex_json) + "]\n" +
    "};\n";

    fs.make_dirs(out_dir);
    if engine_url != "" { must_write(path.join(out_dir, engine_url), engine) }
    must_write(path.join(out_dir, "book-data.js"), data_js);

    // 5. Copy web shell assets from docs/web/
    let index_html = must_read(path.join(web_dir, "index.html"));
    let book_css = must_read(path.join(web_dir, "book.css"));
    let book_js = must_read(path.join(web_dir, "book.js"));

    must_write(path.join(out_dir, "index.html"), index_html);
    must_write(path.join(out_dir, "book.css"), book_css);
    must_write(path.join(out_dir, "book.js"), book_js);

    // 6. Optional standalone single-file HTML bundle
    if (len(standalone_out) > 0) {
        // A downloaded book must not contact a font service to render.
        let offline = "\n".join(index_html.lines().filter(line => !line.contains("https://fonts.")))
        let bundled = offline.replace(
            "<link rel=\"stylesheet\" href=\"book.css\">",
            "<style>\n" + book_css + "\n</style>"
        );
        bundled = bundled.replace(
            "<script src=\"book-data.js\"></script>",
            "<script>\n" + data_js + "\n</script>"
        );
        // Keep the engine inert here. The reader will load it in its usual
        // sandboxed frame only when the reader requests a compile.
        let embedded = if engine == "" { "" } else {
            "<script type=\"text/plain\" id=\"ycc-bundle\">" + engine.replace("</script", "<\\/script") + "</script>\n"
        }
        bundled = bundled.replace(
            "<script src=\"book.js\"></script>",
            embedded + "<script>\n" + book_js.replace("</script>", "<\\/script>") + "\n</script>"
        );
        must_write(standalone_out, bundled);
    };

    println("bookgen: built ", len(chapters), " chapters and ", len(all_examples), " examples -> ", out_dir);
    0
};

region { exit(main(argv())); }
