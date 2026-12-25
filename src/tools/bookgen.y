// bookgen.y — unified Handbook + Reference site & PDF generator for Y.
//
// Reads:
//   - docs/book/SUMMARY.md and docs/book/*.md   (Handbook, Parts I–IV)
//   - docs/src/index.tex and docs/src/*.tex     (Formal Reference Manual, Part V)
//   - docs/web/{index.html, book.css, book.js}  (Frontend shell & ycc-web.js runtime)
//   - VERSION                                   (Compiler release version)
//
// Writes:
//   - docs/build/site/{index.html, book.css, book.js, book-data.js}
//   - docs/build/handbook.tex                   (Tectonic-ready Handbook PDF source)
//   - optional --extract-examples DIR           (Writes each runnable snippet as .y)
//   - optional --standalone FILE                (Single self-contained HTML preview)
//
// Compile with:
//   ./ycc --gc=auto -o _check/bookgen src/tools/bookgen.y

import fs;
import io;
import path;

type Heading = { id: str, text: str, level: long };
type Example = { id: str, title: str, chapter: str, code: str };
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
    let out: [str] = [];
    let n = len(s);
    for i in 0..n {
        let ch = s[i:i + 1];
        let b = byte_at(s, i);
        if (b == 92) { out += "\\\\"; }
        else if (b == 34) { out += "\\\""; }
        else if (b == 10) { out += "\\n"; }
        else if (b == 13) { out += "\\r"; }
        else if (b == 9) { out += "\\t"; }
        else if (b == 60) { out += "\\u003c"; }
        else if (b == 62) { out += "\\u003e"; }
        else { out += ch; };
    };
    "".join(out)
};

def tex_escape(s: str) -> str {
    let out = s.replace("\\", "\\textbackslash{}");
    out = out.replace("{", "\\{");
    out = out.replace("}", "\\}");
    out = out.replace("#", "\\#");
    out = out.replace("$", "\\$");
    out = out.replace("%", "\\%");
    out = out.replace("&", "\\&");
    out = out.replace("_", "\\_");
    out = out.replace("^", "\\textasciicircum{}");
    out = out.replace("~", "\\textasciitilde{}");
    out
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
    let idx = index_of(s[start:], needle);
    if (idx < 0) { -1 } else { start + idx }
};

// ── Markdown inline rendering ────────────────────────────────────────────────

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
                    let url = s[rb + 2:rp];
                    if (url.ends_with(".md")) {
                        let target = path.stem(url);
                        out += "<a href=\"#chapter/" + html_escape(target) + "\" data-chapter=\"" + html_escape(target) + "\">" + md_inline_html(label) + "</a>";
                    } else {
                        out += "<a href=\"" + html_escape(url) + "\" target=\"_blank\" rel=\"noopener\">" + md_inline_html(label) + "</a>";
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
            out += html_escape(ch);
            i += 1;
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
                    out += md_inline_tex(s[i + 1:rb]);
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
            out += tex_escape(ch);
            i += 1;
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

def extract_fence_title(meta: str, fallback: str) -> str {
    let idx = index_of(meta, "title=\"");
    if (idx >= 0) {
        let rest = meta[idx + 7:];
        let end = index_of(rest, "\"");
        if (end > 0) { return rest[:end]; };
    };
    fallback
};

// ── Markdown document parser (HTML + LaTeX + runnable snippets) ──────────────

def parse_markdown(md: str, chap_id: str) -> MdResult {
    let lines = md.lines();
    let html: [str] = [];
    let tex: [str] = [];
    let headings: [Heading] = [];
    let examples: [Example] = [];
    let title = chap_id;
    let ex_count = 0;

    let i = 0;
    let n = len(lines);
    while (i < n) {
        let raw = lines[i];
        let trimmed = raw.trim();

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
            if (i < n) { i += 1; };
            let code = "\n".join(buf);

            if (meta.starts_with("y,runnable")) {
                ex_count += 1;
                let ex_id = chap_id + "-ex-" + (ex_count as str);
                let ex_title = extract_fence_title(meta, "Example " + (ex_count as str));
                examples += { id: ex_id, title: ex_title, chapter: chap_id, code: code };
                html += "<div class=\"runnable-block\" data-example-id=\"" + html_escape(ex_id) + "\" data-title=\"" + html_escape(ex_title) + "\">";
                html += "<pre><code class=\"lang-y\">" + html_escape(code) + "</code></pre>";
                html += "</div>";
                tex += "\\begin{lstlisting}\n" + code + "\n\\end{lstlisting}\n";
            } else {
                let lang = "text";
                let sp = index_of(meta, " ");
                if (len(meta) > 0) {
                    lang = if (sp > 0) { meta[:sp] } else { meta };
                };
                if (lang == "sh" || lang == "bash") { lang = "bash"; };
                html += "<pre class=\"static-code\"><code class=\"lang-" + html_escape(lang) + "\">" + html_escape(code) + "</code></pre>";
                if (lang == "y") {
                    tex += "\\begin{lstlisting}\n" + code + "\n\\end{lstlisting}\n";
                } else {
                    tex += "\\begin{verbatim}\n" + code + "\n\\end{verbatim}\n";
                };
            };
        }
        // Headings
        else if (trimmed.starts_with("# ")) {
            title = trimmed[2:].trim();
            tex += "\\section{" + md_inline_tex(title) + "}\n";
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
            let para = " ".join(p);
            html += "<p>" + md_inline_html(para) + "</p>";
            tex += md_inline_tex(para) + "\n\n";
        };
    };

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
            if let { value: sub } = fs.read_text(full) {
                out += expand_tex_inputs(ref_dir, sub, depth + 1);
            } else {
                out += "% missing input: " + name;
            };
        } else {
            out += line;
        };
    };
    "\n".join(out)
};

def tex_unescape_code(s: str) -> str {
    let out = s.replace("\\_", "_");
    out = out.replace("\\{", "{");
    out = out.replace("\\}", "}");
    out = out.replace("\\#", "#");
    out = out.replace("\\%", "%");
    out = out.replace("\\&", "&");
    out = out.replace("\\$", "$");
    out = out.replace("\\bs{}", "\\");
    out = out.replace("\\bs ", "\\");
    out = out.replace("\\bs", "\\");
    out = out.replace("\\textbackslash{}", "\\");
    out = out.replace("\\textasciitilde{}", "~");
    out = out.replace("\\textasciicircum{}", "^");
    out
};

def tex_inline_html(s: str) -> str {
    let out: [str] = [];
    let i = 0;
    let n = len(s);
    while (i < n) {
        let ch = s[i:i + 1];
        if (ch == "\\") {
            if (i + 1 >= n) {
                i += 1;
            } else {
                let nxt = s[i + 1:i + 2];
                // Escaped single punctuation
                if (nxt == "_" || nxt == "{" || nxt == "}" || nxt == "#" || nxt == "%" || nxt == "&" || nxt == "$") {
                    out += html_escape(nxt);
                    i += 2;
                } else if (nxt == "\\") {
                    out += "<br/>";
                    i += 2;
                } else if (nxt == " ") {
                    out += " ";
                    i += 2;
                } else {
                    // Read macro name
                    let j = i + 1;
                    while (j < n) {
                        let b = byte_at(s, j);
                        let is_alpha = (b >= 65 && b <= 90) || (b >= 97 && b <= 122);
                        if (is_alpha) { j += 1; } else { break; };
                    };
                    let cmd = s[i + 1:j];
                    if (cmd == "bs") {
                        if (j + 1 < n && s[j:j + 2] == "{}") { j += 2; };
                        out += "\\";
                        i = j;
                    } else if (cmd == "quad" || cmd == "qquad") {
                        out += " ";
                        i = j;
                    } else if (cmd == "label") {
                        if (j < n && s[j:j + 1] == "{") {
                            let close = find_matching_brace(s, j);
                            if (close > j) { i = close + 1; } else { i = j; };
                        } else { i = j; };
                    } else if (cmd == "ref" || cmd == "hyperref") {
                        if (j < n && s[j:j + 1] == "{") {
                            let close = find_matching_brace(s, j);
                            if (close > j) {
                                let ref_name = s[j + 1:close];
                                out += "<span class=\"tex-ref\">" + html_escape(ref_name) + "</span>";
                                i = close + 1;
                            } else { i = j; };
                        } else { i = j; };
                    } else if (cmd == "ic" || cmd == "y" || cmd == "ty" || cmd == "texttt" || cmd == "code") {
                        if (j < n && s[j:j + 1] == "{") {
                            let close = find_matching_brace(s, j);
                            if (close > j) {
                                let inner = tex_unescape_code(s[j + 1:close]);
                                out += "<code>" + html_escape(inner) + "</code>";
                                i = close + 1;
                            } else { i = j; };
                        } else { i = j; };
                    } else if (cmd == "textbf") {
                        if (j < n && s[j:j + 1] == "{") {
                            let close = find_matching_brace(s, j);
                            if (close > j) {
                                out += "<strong>" + tex_inline_html(s[j + 1:close]) + "</strong>";
                                i = close + 1;
                            } else { i = j; };
                        } else { i = j; };
                    } else if (cmd == "emph" || cmd == "textit") {
                        if (j < n && s[j:j + 1] == "{") {
                            let close = find_matching_brace(s, j);
                            if (close > j) {
                                out += "<em>" + tex_inline_html(s[j + 1:close]) + "</em>";
                                i = close + 1;
                            } else { i = j; };
                        } else { i = j; };
                    } else if (cmd == "textbackslash") {
                        if (j + 1 < n && s[j:j + 2] == "{}") { j += 2; };
                        out += "\\";
                        i = j;
                    } else if (cmd == "textasciitilde") {
                        if (j + 1 < n && s[j:j + 2] == "{}") { j += 2; };
                        out += "~";
                        i = j;
                    } else if (cmd == "textasciicircum") {
                        if (j + 1 < n && s[j:j + 2] == "{}") { j += 2; };
                        out += "^";
                        i = j;
                    } else if (cmd == "ldots" || cmd == "dots") {
                        out += "…";
                        i = j;
                    } else if (cmd == "times") {
                        out += "×";
                        i = j;
                    } else if (cmd == "le" || cmd == "leq") {
                        out += "≤";
                        i = j;
                    } else if (cmd == "ge" || cmd == "geq") {
                        out += "≥";
                        i = j;
                    } else if (cmd == "ne" || cmd == "neq") {
                        out += "≠";
                        i = j;
                    } else if (cmd == "to" || cmd == "rightarrow") {
                        out += "→";
                        i = j;
                    } else {
                        // Unknown macro with {arg}: render its arg cleanly
                        if (j < n && s[j:j + 1] == "{") {
                            let close = find_matching_brace(s, j);
                            if (close > j) {
                                out += tex_inline_html(s[j + 1:close]);
                                i = close + 1;
                            } else { i = j; };
                        } else {
                            i = j;
                        };
                    };
                };
            };
        }
        else if (ch == "~") {
            out += " ";
            i += 1;
        }
        else if (ch == "$") {
            let end = find_from(s, "$", i + 1);
            if (end > i) {
                let inner = s[i + 1:end];
                out += "<span class=\"math\">" + tex_inline_html(inner) + "</span>";
                i = end + 1;
            } else {
                out += "$";
                i += 1;
            };
        }
        else if (i + 2 < n && s[i:i + 3] == "---") {
            out += "—";
            i += 3;
        }
        else if (i + 1 < n && s[i:i + 2] == "--") {
            out += "–";
            i += 2;
        }
        else if (i + 1 < n && s[i:i + 2] == "``") {
            out += "“";
            i += 2;
        }
        else if (i + 1 < n && s[i:i + 2] == "''") {
            out += "”";
            i += 2;
        }
        else if (ch == "{" || ch == "}") {
            i += 1;
        }
        else {
            out += html_escape(ch);
            i += 1;
        };
    };
    "".join(out)
};

def extract_tex_arg(line: str, cmd: str) -> str {
    let idx = index_of(line, cmd + "{");
    if (idx < 0) { return ""; };
    let open = idx + len(cmd);
    let close = find_matching_brace(line, open);
    if (close > open) { line[open + 1:close] } else { "" }
};

def parse_tex_chapter(tex_src: str, chap_id: str) -> TexResult {
    let lines = tex_src.lines();
    let html: [str] = [];
    let headings: [Heading] = [];
    let title = chap_id;

    let i = 0;
    let n = len(lines);
    let list_mode = ""; // "", "ul", "ol", "dl"
    let para: [str] = [];

    let flush_para = def() {
        if (len(para) > 0) {
            let joined = " ".join(para).trim();
            if (len(joined) > 0) {
                html += "<p>" + tex_inline_html(joined) + "</p>";
            };
            para = [];
        };
    };

    let close_list = def() {
        if (list_mode == "ul") { html += "</ul>"; }
        else if (list_mode == "ol") { html += "</ol>"; }
        else if (list_mode == "dl") { html += "</dl>"; };
        list_mode = "";
    };

    while (i < n) {
        let raw = lines[i];
        let clean = strip_tex_comment(raw).trim();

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
            html += "<pre class=\"static-code\"><code class=\"lang-y\">" + html_escape("\n".join(buf)) + "</code></pre>";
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
                        let cells = joined.split("&");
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
        else if (clean.starts_with("\\begin{itemize}")) {
            flush_para();
            close_list();
            list_mode = "ul";
            html += "<ul>";
            i += 1;
        }
        else if (clean.starts_with("\\begin{enumerate}")) {
            flush_para();
            close_list();
            list_mode = "ol";
            html += "<ol>";
            i += 1;
        }
        else if (clean.starts_with("\\begin{description}")) {
            flush_para();
            close_list();
            list_mode = "dl";
            html += "<dl>";
            i += 1;
        }
        else if (clean.starts_with("\\end{itemize}") || clean.starts_with("\\end{enumerate}") || clean.starts_with("\\end{description}")) {
            flush_para();
            close_list();
            i += 1;
        }
        else if (clean.starts_with("\\item")) {
            flush_para();
            let rest = clean[5:].trim();
            if (list_mode == "dl" && rest.starts_with("[")) {
                let rb = index_of(rest, "]");
                if (rb > 0) {
                    let dt = rest[1:rb];
                    let dd = rest[rb + 1:].trim();
                    html += "<dt>" + tex_inline_html(dt) + "</dt><dd>" + tex_inline_html(dd) + "</dd>";
                } else {
                    html += "<dd>" + tex_inline_html(rest) + "</dd>";
                };
            } else {
                if (rest.starts_with("[")) {
                    let rb = index_of(rest, "]");
                    if (rb > 0) {
                        rest = "<strong>" + tex_inline_html(rest[1:rb]) + "</strong> " + tex_inline_html(rest[rb + 1:].trim());
                        html += "<li>" + rest + "</li>";
                    } else {
                        html += "<li>" + tex_inline_html(rest) + "</li>";
                    };
                } else {
                    html += "<li>" + tex_inline_html(rest) + "</li>";
                };
            };
            i += 1;
        }
        else if (clean.starts_with("\\section{") || clean.starts_with("\\section*{")) {
            flush_para();
            close_list();
            let cmd = if (clean.starts_with("\\section*{")) { "\\section*" } else { "\\section" };
            title = extract_tex_arg(clean, cmd);
            i += 1;
        }
        else if (clean.starts_with("\\subsection{") || clean.starts_with("\\subsection*{")) {
            flush_para();
            close_list();
            let cmd = if (clean.starts_with("\\subsection*{")) { "\\subsection*" } else { "\\subsection" };
            let h = extract_tex_arg(clean, cmd);
            let hid = slugify(h);
            headings += { id: hid, text: h, level: 2 };
            html += "<h2 id=\"" + html_escape(hid) + "\">" + tex_inline_html(h) + "</h2>";
            i += 1;
        }
        else if (clean.starts_with("\\subsubsection{") || clean.starts_with("\\subsubsection*{")) {
            flush_para();
            close_list();
            let cmd = if (clean.starts_with("\\subsubsection*{")) { "\\subsubsection*" } else { "\\subsubsection" };
            let h = extract_tex_arg(clean, cmd);
            let hid = slugify(h);
            headings += { id: hid, text: h, level: 3 };
            html += "<h3 id=\"" + html_escape(hid) + "\">" + tex_inline_html(h) + "</h3>";
            i += 1;
        }
        else if (clean.starts_with("\\label{") || clean.starts_with("\\noindent") || clean.starts_with("\\medskip") || clean.starts_with("\\smallskip") || clean.starts_with("\\bigskip") || clean.starts_with("\\newpage") || clean.starts_with("\\clearpage")) {
            i += 1;
        }
        else if (clean.starts_with("\\begin{") || clean.starts_with("\\end{")) {
            i += 1;
        }
        else {
            para += clean;
            i += 1;
        };
    };

    flush_para();
    close_list();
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

// ── Main entry point ─────────────────────────────────────────────────────────

def main(args: [str]) -> long {
    let book_dir = "docs/book";
    let ref_dir = "docs/src";
    let web_dir = "docs/web";
    let out_dir = "docs/build/site";
    let tex_out = "docs/build/handbook.tex";
    let extract_dir = "";
    let standalone_out = "";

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
        else { i += 1; };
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
    foreach (item in summary) {
        h_num += 1;
        let md_path = path.join(book_dir, item.file);
        let md_text = must_read(md_path);
        let cid = path.stem(item.file);
        let parsed = parse_markdown(md_text, cid);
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

    // If --extract-examples is set, write all runnable snippets and exit.
    if (len(extract_dir) > 0) {
        fs.make_dirs(extract_dir);
        foreach (ex in all_examples) {
            let p = path.join(extract_dir, ex.id + ".y");
            must_write(p, ex.code + "\n");
        };
        println("bookgen: extracted ", len(all_examples), " runnable examples to ", extract_dir);
        return 0;
    };

    // 2. Parse Formal Reference Manual from docs/src/index.tex
    let ref_index_path = path.join(ref_dir, "index.tex");
    if (fs.exists(ref_index_path)) {
        let idx_text = must_read(ref_index_path);
        let ref_files = parse_ref_index(idx_text);
        let r_num = 0;
        foreach (rf in ref_files) {
            r_num += 1;
            let full = path.join(ref_dir, rf);
            let raw_tex = must_read(full);
            let expanded = expand_tex_inputs(ref_dir, raw_tex, 0);
            let cid = "ref-" + path.stem(rf);
            let parsed = parse_tex_chapter(expanded, cid);
            chapters += {
                id: cid,
                num: "R" + pad2(r_num),
                title: parsed.title,
                part: "Part V — Language Reference",
                kind: "reference",
                source: full,
                html: parsed.html,
                headings: parsed.headings
            };
        };
    };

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

    let data_js = "window.Y_BOOK_DATA = {\n" +
        "  \"version\": \"" + json_escape(version) + "\",\n" +
        "  \"chapters\": [" + ",\n".join(chap_json) + "],\n" +
        "  \"examples\": [" + ",\n".join(ex_json) + "]\n" +
        "};\n";

    fs.make_dirs(out_dir);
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
        let bundled = index_html.replace(
            "<link rel=\"stylesheet\" href=\"book.css\">",
            "<style>\n" + book_css + "\n</style>"
        );
        bundled = bundled.replace(
            "<script src=\"book-data.js\"></script>",
            "<script>\n" + data_js + "\n</script>"
        );
        bundled = bundled.replace(
            "<script src=\"book.js\"></script>",
            "<script>\n" + book_js + "\n</script>"
        );
        must_write(standalone_out, bundled);
    };

    println("bookgen: built ", len(chapters), " chapters and ", len(all_examples), " runnable examples -> ", out_dir);
    0
};

region { exit(main(argv())); }
