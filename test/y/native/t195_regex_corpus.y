// Generated once from Python's re; a checked-in fixture now, edited by hand
// like any other.
// 178 cases against the engine, with what Python's re says about the same BYTES
// as the expected output (the native suite checks this file the way it checks
// every other t*.y).  Where Python is not the reference — our own dialect, our
// own diagnostics, and the places an NFA and a backtracker differ — the answer
// is pinned in gen.py's PINNED table, with the reason.
import regex;
def opt_re(pat: str) -> regex.Re? { if let { value: r } = regex.compile(pat) { some(r) } else { none } };
def check_re(pat: str) -> str { if let { error: e } = regex.compile(pat) { e.message } else { "" } };

def esc_text(s: str) -> str {
    let out = "";
    let i = 0;
    while (i < len(s)) {
        let c = byte_at(s, i);
        if (c == 32 || (c >= 33 && c < 127)) { out += chr(c); }
        else if (c == 10) { out += "\\n"; }
        else if (c == 9) { out += "\\t"; }
        else { out += "\\x" + hex(c); };
        i = i + 1;
    };
    out
};

def hex(v: long) -> str {
    let d = "0123456789abcdef";
    chr(d[v >> 4]) + chr(d[v & 15])
};

def shown(s: str) -> str {
    if (len(s) == 0) { "<empty>" } else { "[" + esc_text(s) + "]" }
};

def mline(m: regex.Match?) -> str {
    if (m == none) { return "-"; };
    let mm = m!;
    shown(mm.text) + " " + mm.start as str + ".." + mm.end as str
};

def groups(re: regex.Re, m: regex.Match?) -> str {
    if (m == none) { return "-"; };
    let mm = m!;
    let out: [str] = [];
    let i = 1;
    while (i <= re.groups) {
        let g = regex.group(mm, i);
        out += (if (g == none) { "-" } else { shown(g!) });
        i = i + 1;
    };
    let j = (if (re.groups == 0) { "-" } else { join(out, "|") });
    let named: [str] = [];
    foreach (k in keys(mm.names)) { named += k + "=" + shown(regex.named(mm, k)!) };
    if (len(named) > 0) { j += ";" + join(named, ";") };
    j
};

def show(pat: str, subj: str) -> str {
    let w = check_re(pat);
    if (w != "") { return "pat=" + shown(pat) + " subj=" + shown(subj) + "\\n  CHECK " + w };
    let re = opt_re(pat)!;
    let m = regex.search(re, subj);
    let fs: [str] = [];
    foreach (f in regex.find(re, subj)) { fs += esc_text(f.text) + "@" + f.start as str };
    let out = "pat=" + shown(pat) + " subj=" + shown(subj);
    out += "\n  match=" + mline(regex.match(re, subj));
    let fm = regex.full(re, subj);
    out += "\n  full=" + (if (fm == none) { "-" } else { shown(fm!.text) });
    out += "\n  search=" + mline(m);
    out += "\n  groups=" + groups(re, m);
    if (find_empty(re, subj)) { out += "\n  find=<differs>"; }
    else { out += "\n  find=" + (if (len(fs) == 0) { "-" } else { join(fs, ",") }); };
    out += "\n  is_match=" + regex.is_match(re, subj) as str;
    out += "\n  replace=" + (if (find_empty(re, subj)) { "<differs>" } else { shown(regex.replace(re, subj, "<$0>")) });
    out
};

// Whether an empty match is in play. There our find and replace differ from
// Python's: we skip an empty match abutting the previous match's end (Go's
// rule) and an empty match replaces nothing, where Python's inserts. The
// pattern matching the empty string counts too, since our find would not show
// the empty match it then skips.
def find_empty(re: regex.Re, s: str) -> bool {
    if (regex.full(re, "") != none) { return true; };
    let out = false;
    foreach (m in regex.find(re, s)) {
        if (m.start == m.end) { out = true; };
    };
    out
};

println(show("abc", "xxabcyy"));
println(show("abc", "ab"));
println(show("a.c", "abc"));
println(show("a.c", "a\nc"));
println(show(".", "a"));
println(show(".*", "abc"));
println(show("a+b", "aab"));
println(show("a*b", "b"));
println(show("a|", "a"));
println(show("|a", "ba"));
println(show("()", "ab"));
println(show("a||b", "ab"));
println(show("[abc]+", "xxcabz"));
println(show("[^abc]+", "abxyz"));
println(show("[a-z0-9_]+", "Ab_9-"));
println(show("[-a]", "-a"));
println(show("[a-]", "a-"));
println(show("[]a]", "]a"));
println(show("[\\\\]]", "]"));
println(show("[[:digit:]]+", "x42"));
println(show("[[:^digit:]]+", "4a2"));
println(show("[[:alpha:][:digit:]]+", "a1-"));
println(show("[\\d]", "5"));
println(show("[\\-]", "-"));
println(show("[^\\]]", "a"));
println(show("[]]", "]"));
println(show("\\d+", "x42y"));
println(show("\\D+", "ab1"));
println(show("\\w+", " a_1 "));
println(show("\\W+", "ab!!cd"));
println(show("\\s+", "a \t\nb"));
println(show("\\S+", "  ab "));
println(show("\\bfoo\\b", "a foo b"));
println(show("\\Bfoo", "afoob"));
println(show("a\\bb", "ab"));
println(show("\\b", "ab"));
println(show("\\B", "a b"));
println(show("\\b\\w+\\b", "  hi there  "));
println(show("\\B", "ab"));
println(show("\\x41\\x42", "zABz"));
println(show("\\x{263A}", "a\xe2\x98\xbab"));
println(show("\\.", "a.b"));
println(show("\\[", "a[b"));
println(show("\\$", "a$b"));
println(show("\\^", "a^b"));
println(show("(?i)\\^", "A^B"));
println(show("a\\$", "a$b"));
println(show("\\$\\^\\.\\*", "$^.*x"));
println(show("a\\\\b", "a\\b"));
println(show("\\0", "a\x00b"));
println(show("\\t\\n", "a\t\nb"));
println(show("\\x7f", "a\x7fb"));
println(show("\\a\\b\\f\\v", "a\x07\x08\x0c\x0bb"));
println(show("^abc", "abc"));
println(show("abc\\Z", "abc"));
println(show("^abc$", "abc"));
println(show("^abc\\Z", "abc"));
println(show("(?m)^b", "a\nbc"));
println(show("(?m)c$", "a\nbc"));
println(show("^$", ""));
println(show("^", "abc"));
println(show("a\\Z", "a"));
println(show("^\\w+$", "abc"));
println(show("(?m)^$", "a\n\nb"));
println(show("\\Aa\\Z", "a"));
println(show("a|ab", "ab"));
println(show("ab|a", "ab"));
println(show("a|ab|abc", "abc"));
println(show("(a|ab)c", "abc"));
println(show("foo|bar|baz", "xbarz"));
println(show("(a+)(b+)?", "aaa"));
println(show("(a|)(b|)", "ab"));
println(show("(\\d+)-(\\d+)", "x 12-34 y"));
println(show("((a)(b))", "ab"));
println(show("(a(b(c)))", "abc"));
println(show("(a)|(b)", "b"));
println(show("(?:ab)+", "ababab"));
println(show("(?P<w>\\w+)", "hello"));
println(show("(?:a|b)+c", "ababc"));
println(show("((a)|(b))+", "ab"));
println(show("(a(b)?)+", "ab"));
println(show("a{3}", "aaa"));
println(show("a{3}", "aa"));
println(show("a{2,}", "aaaa"));
println(show("a{2,3}", "aaaa"));
println(show("a{0,2}", "aaa"));
println(show("a{0}", "aaa"));
println(show("a+?", "aaa"));
println(show("a*?", "aaa"));
println(show("a{2,3}?", "aaaa"));
println(show("(ab)*", "ababab"));
println(show("(ab)+c", "ababc"));
println(show("\\d{1,3}", "12345"));
println(show("(a*)*", "aa"));
println(show("(a*)+", "aa"));
println(show("(|a)*", "aa"));
println(show("a{2}b{2}", "aabb"));
println(show("<.+>", "<a><b>"));
println(show("<.+?>", "<a><b>"));
println(show("a.*?b", "axxbxxb"));
println(show("\\d+?", "12345"));
println(show("(?:a|ab)+?", "abab"));
println(show("foo(?=bar)", "foobar"));
println(show("foo(?!bar)", "foobaz"));
println(show("(?=bar)foo", "barfoo"));
println(show("foo(?<=foo)bar", "foobar"));
println(show("(?<!x)bar", "bar"));
println(show("a(?!b)c", "ac"));
println(show("\\d+(?=%)", "50%"));
println(show("(?<=a)b", "ab"));
println(show("(?<=ab)c", "abc"));
println(show("(?!x)", "abc"));
println(show("a(?=b|b)c", "ac"));
println(show("(?<=a|ab)c", "abc"));
println(show("(?i)(?=abc)x", "ABC"));
println(show("a(?!b)(?!c)d", "ad"));
println(show("(?i)abc", "ABC"));
println(show("(?i)[a-z]+", "AbC"));
println(show("(?s).+", "a\nb"));
println(show("(?i)(?-i:ab)", "AB"));
println(show("(?im)^a$", "A\nb"));
println(show("(?i)AB", "ab"));
println(show("(?s)a.b", "a\nb"));
println(show("(?i)(?:AB)+", "abAB"));
println(show("(?s)^.*$", "a\nb\nc"));
println(show("(a)\\1", "aa"));
println(show("[a", "a"));
println(show("(ab", "ab"));
println(show("ab)", "ab"));
println(show("*a", "a"));
println(show("a\\\\", "a"));
println(show("a\\\\q", "aq"));
println(show("a{,3}", "a{,3}"));
println(show("a}", "a}"));
println(show("a{2,x}", "a"));
println(show("a{5,2}", "a"));
println(show("a{1,2000}", "a"));
println(show("(?<=a+)b", "aab"));
println(show("(?=(a))a", "a"));
println(show("(?P<n>a)", "a"));
println(show("(?<n>a)(?<n>b)", "ab"));
println(show("(?<1n>a)", "a"));
println(show("(?q)a", "a"));
println(show("(?<>a)", "a"));
println(show("[:foo:]", "a"));
println(show("\\x{110000}", "a"));
println(show("\\x{ d}", "a"));
println(show("\\x{41", "a"));
println(show("\\xZZ", "a"));
println(show("a*+", "x"));
println(show("a**", "a"));
println(show("a--b", "a"));
println(show("\\1", "a"));
println(show("a{2,1}", "a"));
println(show("", "abc"));
println(show("a*", "baab"));
println(show("a*", ""));
println(show("x{0}", "x"));
println(show("b*", "abc"));
println(show("(\\S+)@(\\S+):(\\d+)", "root@localhost:22"));
println(show("(\\w+)@(\\w+)", "a@b"));
println(show("(\\w+)-(\\w+)", "ab-cd"));
println(show("(\\S+)\\s(\\S+)", "ab cd"));
println(show("(.*),(.*)", "a,b,c"));
println(show("(\\w+)x(\\w*)", "aax"));
println(show("(\\d+):(\\d+)", "1:22"));
println(show("(a+)b", "aaab"));
println(show("a+ab", "aaab"));
println(show("(.*)b", "aabb"));
println(show("([^,]+),([^,]+)", "a,bb,ccc"));
println(show("(\\w)(\\w)?", "a"));
println(show("(a*)(a*)b", "aab"));
println(show("(\\S*)\\s*(\\S*)", "  "));
println(show("nginx/1\\.2", "server nginx/1.2.3 ok"));
println(show("(?i)NGINX", "x nginx y"));
println(show("(a*)*b", "aaaaaaaaaaaac"));
println(show("(a|aa)+b", "aaaaaaaaaaaac"));
println(show("a{1,1000}b", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac"));
