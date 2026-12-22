// scan.y -- the span scanner: every kind, and the cases the lexer cannot serve.
//
// The point of the fixture is the last third: an f-string (which tokenize
// desugars, so its stream has no usable spans), comments (which tokenize
// discards), and unterminated literals (which make tokenize exit(1)).

import scan from "../../../y/lsp/scan.y";

// Print a span list as `kind[text]`, so a diff shows both the classification
// and the extent.
def show(src: str, sps: [Span]) -> str {
    let out: [str] = [];
    foreach (s in sps) {
        out += scan.kind_name(s.kind) + "[" + src[s.off:s.end] + "]";
    }
    ",".join(out)
}

def one(src: str) -> str { show(src, scan.scan(src)) }

// ── the easy kinds ──────────────────────────────────────────────────────
println(one("let x = 1;"));
println(one("const y: long = 2;"));
println(one("def f(a: long) -> long { a }"));
println(one("if x == 1 { y } else { z }"));
println(one("while i < 10 { i = i + 1; }"));
println(one("foreach (k in ks) { print(k); }"));
println(one("return true;"));
// break/continue are keywords (2025), so the highlighter must not paint them
// as names. This case exists because the corpus had no BARE occurrence of
// either word -- src/y only ever spells them inside string literals -- so
// drv_scan_agree passed with is_keyword missing both, and the disagreement
// would have surfaced only in a file a user wrote.
println(one("while i < 10 { if i == 5 { break; } continue; }"));
println(one("for (let k = 0; k < 3; k++) { if (k) { continue; } break; }"));

// numbers: decimal, float, exponent, radix, grouping
println(one("1"));
println(one("1.5"));
println(one("1e10"));
println(one("1E-10"));
println(one("0x1f"));
println(one("0b1010_1010"));
println(one("1_000_000"));
println(one("3.14159"));

// operators are longest-match-first
println(one("a >> b"));
println(one("a >>= b"));
println(one("a >>> b"));
println(one("a >>>= b"));
println(one("a <<= b"));
println(one("a == b != c <= d >= e"));
println(one("a && b || !c"));
println(one("a += b -= c *= d /= e %= f"));
println(one("a & b | c ^ d ~ e"));
println(one("a .. b"));
println(one("a ?. b"));
println(one("m::x"));
println(one("def f() -> long { 1 }"));      // -> is one operator

// punctuation
println(one("(a, b);"));
println(one("{ k: v }"));

// contextual words are words, not keywords
println(one("match x { A => 1 }"));
println(one("spawn { 1 }"));
println(one("let m = mutex(); lock m { }"));
println(one("self.x"));
println(one("convert str to Color = parse;"));
println(one("convert(x) to byte;"));

// ── comments: tokenize throws these away ────────────────────────────────
println(one("// a line comment"));
println(one("let x = 1; // trailing"));
println(one("/* a block comment */"));
println(one("/* multi\n   line */"));
println(one("/* one */ let /* two */ x = 1;"));
// block comments do not nest
println(one("/* a /* b */ c"));
// `/` and `/=` are operators, not comment openers
println(one("a / b"));
println(one("a /= b"));
println(one("a / // c\n b"));

// ── strings: every literal form, including the prefixes ────────────────
println(one("\"plain\""));
println(one("\"with \\\"escape\\\"\""));
println(one("'single'"));
println(one("b\"bytes\""));
println(one("b'bytes'"));
println(one("c'a'"));          // the removed spelling: one error span
println(one("\"\"\"line\nline\"\"\""));
println(one("f\"\"\"x = {x}\nmore\"\"\""));
println(one("129b"));
println(one("0b10001b"));
println(one("\"tab\\there\""));
println(one("\"\\x41\\n\""));

// ── f-strings: the reason this scanner exists ───────────────────────────
// tokenize() desugars these during lexing, so its stream has no span for the
// literal at all. Here the whole f-string is one span.
println(one("f\"plain\""));
println(one("f\"x = {x}\""));
println(one("f\"{a}{b}{c}\""));
println(one("f\"{d[\"k\"]}\""));            // a nested quoted run inside a field
println(one("f\"{s[1:3]}\""));
println(one("f\"{n == 1 ? \"y\" : \"n\"}\""));  // a ternary with strings
println(one("f\"{a[0]} and {b[1]}\""));
println(one("f\"{{literal brace}}\""));
println(one("f\"\\n{x}\\n\""));

// ── tolerance: an unterminated literal is an error span, not a crash ───
let r1 = scan.scan_full("let x = \"unterminated");
println(show("let x = \"unterminated", r1.spans));
println(len(r1.bad));
println(scan.kind_name(r1.bad[0].kind));

let r2 = scan.scan_full("/* never closed");
println(show("/* never closed", r2.spans));
println(len(r2.bad));

let r3 = scan.scan_full("let x = 'abc");
println(len(r3.bad));

// a stray byte no token starts with
let r4 = scan.scan_full("a @ b");
println(show("a @ b", r4.spans));
println(len(r4.bad));

// repair closes the literal so the compiler can still read the document
let p1 = scan.repair("{\"a\": \"oops}");
println(p1.text);
println(len(p1.bad));
let p2 = scan.repair("/* oops");
println(p2.text);
let p3 = scan.repair("let a = \"x\"; let b = 1;");
println(p3.text);
println(len(p3.bad));

// ── line and column tracking, and the byte offsets ─────────────────────
let multi = "let a = 1;\nlet b = 2;\n\n/* x\n y */ let c = 3;";
let sps = scan.scan(multi);
foreach (s in sps) {
    // no `continue` in Y either, so the test is the condition
    if (s.off != s.end) {
        println(scan.kind_name(s.kind) + " @" + s.line as str + ":" + s.col as str);
    };
}

// a span's line/col are the compiler's: 1-based, column in BYTES
let uni = "let s = \"café\"; let t = 1;";
let us = scan.scan(uni);
foreach (s in us) {
    println(scan.kind_name(s.kind) + " @" + s.line as str + ":" + s.col as str);
}

// line_starts / off_at: the table that recovers byte offsets, which Tok does
// not carry at all
println(scan.line_starts("a\nbb\nccc"));
println(scan.off_at("a\nbb\nccc", 1, 1));
println(scan.off_at("a\nbb\nccc", 2, 1));
println(scan.off_at("a\nbb\nccc", 3, 3));
println(scan.off_at("a\nbb\nccc", 4, 1));
println(scan.off_at("a\nbb\nccc", 0, 1));

// and it agrees with the span positions it produced
let agree = 1;
foreach (s in sps) {
    if (s.off != scan.off_at(multi, s.line, s.col)) { agree = 0; }
}
println(agree);

// ── empty and degenerate input ──────────────────────────────────────────
println(one(""));
println(one("   \n\t "));
println(one("\n\n"));
println(len(scan.scan("")));