// Private std.scene and std.ui shader templates, not general Y embeds.
// Retain line numbers for driver diagnostics, preprocessor directives
// (including function-like macro spacing), and // UPPER_CASE insertion sites.
import codec from "./pack_codec.y";

export { shader_data, shader_float, shader_resource }

// Native scene resources can hold driver source or a tagged DEFLATE
// stream. The NUL cannot start a valid GLSL hook. Keep the same bound
// as std.scene.stage_text; never pay for a larger representation.
def shader_resource(source: str) -> str {
    if len(source) < 128 || len(source) > 1048576 { return source }
    let packed = "\x00YSH1" + codec.deflate_dynamic(source, 32)
    len(packed) < len(source) ? packed : source
}

def shader_digit(c: byte) -> bool { c >= '0' && c <= '9' }

def shader_ident(c: byte) -> bool {
    c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || shader_digit(c) || c == '_'
}

def shader_word(c: byte) -> bool { shader_ident(c) || c == '.' }

def shader_delimiter(c: byte) -> bool {
    c == '(' || c == ')' || c == ',' || c == ';' || c == '{' || c == '}'
}

// Keep the exact decimal value and floating type. Never round-trip a
// literal through host float formatting or rewrite a suffix or exponent.
def shader_float(text: str) -> str {
    let point = text.index_of(".")
    if point < 0 { return text }
    for i in point + 1..len(text) {
        if !shader_digit(text[i]) { return text }
    }
    let end = len(text)
    while end > point + 1 && text[end - 1] == '0' { end-- }
    if !point && end == 1 { return "0." }
    if point == 1 && text[0] == '0' && end > 2 { return text[1:end] }
    text[:end]
}

type ShaderToken = { at: long, text: str }

const SHADER_VERSION = "#version 300 es\n"
const SHADER_LINE = "#line 2\n"

// Don't shadow the numbered C, F and S helpers and types in generated hooks.
// Even suffixed names cannot be keywords, builtins or reserved GL_ macros.
def shader_name(i: long) -> str {
    let alphabet = "ABDEGHIJKLMNOPQRTUVWXYZabcdefghijklmnopqrstuvwxyz"
    let letter = chr(alphabet[i % len(alphabet)])
    i < len(alphabet) ? letter : letter + (i / len(alphabet) - 1) as str
}

def shader_compact(text: str, tokens: [ShaderToken], counts: { str => long }, locals: { str => bool }) -> str {
    // In a complete stage without insertion points we can also abbreviate
    // frequent tokens with macros. The preprocessor restores the original
    // spelling before reflection and linking. Never leak macros into hooks.
    let closed = text.starts_with(SHADER_VERSION) && !text.contains("//") && !("__LINE__" in counts)
    let names = keys(counts).filter(w => len(w) > 1 && (closed || w in locals))
    names.sort((a, b) => counts[b]! - counts[a]!)
    let aliases: { str => str } = {}
    let defines = ""
    let next = 0
    for word in names {
        let name = shader_name(next)
        while name in counts { next++; name = shader_name(next) }
        if len(name) >= len(word) { continue }
        if !(word in locals) {
            let line = "#define " + name + " " + word + "\n"
            let saved = (len(word) - len(name)) * counts[word]!
            if saved <= len(line) + (defines == "" ? len(SHADER_LINE) : 0) { continue }
            defines += line
        }
        aliases[word] = name
        next++
    }
    let out = ""
    let start = 0
    if defines != "" {
        out = SHADER_VERSION + defines + SHADER_LINE
        start = len(SHADER_VERSION)
    }
    for token in tokens {
        let word = token.text
        let small = shader_digit(word[0]) || word[0] == '.' ? shader_float(word) : aliases[word] ?? word
        if small == word { continue }
        out += text[start:token.at]
        out += small
        start = token.at + len(word)
    }
    out + text[start:]
}

// Only rename private variables of ordinary GLSL functions. One
// injective mapping per template preserves shadowing in nested blocks
// and alternative #if branches. Reserve even unused names from the
// original text, and exclude globals, fields, calls and macro references.
const SHADER_TYPES = [
    "float", "int", "uint", "bool", "vec2", "vec3", "vec4", "ivec2", "ivec3", "ivec4",
    "uvec2", "uvec3", "uvec4", "mat2", "mat3", "mat4"
]
def shader_glsl(text: str) -> str {
    let tokens: [ShaderToken] = []
    let counts: { str => long } = {}
    let locals: { str => bool } = {}
    let keep: { str => bool } = {}
    let branches: [long] = []
    let depth = 0
    let parens = 0
    let declaration = -1
    let function = false
    let directive = false
    let prev = ""
    let i = 0
    while i < len(text) {
        let at = i
        let c = text[i++]
        if c == '\n' { directive = false; continue }
        if c == ' ' || c == '\t' { continue }
        if c == '/' && i < len(text) && text[i] == '/' {
            while i < len(text) && text[i] != '\n' { i++ }
            continue
        }
        if c == '#' {
            directive = true
            // A loop header (including its opening brace) may be
            // selected by #if. Start each alternative at the same depth.
            let start = i
            while i < len(text) && shader_ident(text[i]) { i++ }
            let op = text[start:i]
            if op == "" { return text }
            if op in ["if", "ifdef", "ifndef"] { branches += depth }
            if op == "else" || op == "elif" { depth = branches.peek() ?? depth }
            if op == "endif" { branches.pop(); }
            continue
        }
        if shader_digit(c) || c == '.' && i < len(text) && shader_digit(text[i]) {
            while i < len(text) && shader_word(text[i]) { i++ }
            if !directive {
                tokens += { at, text: text[at:i] }
                prev = ""
            }
            continue
        }
        if shader_ident(c) {
            while i < len(text) && shader_ident(text[i]) { i++ }
            let word = text[at:i]
            counts[word] = (counts[word] ?? 0) + (directive ? 0 : 1)
            if directive { keep[word] = true; continue }
            if prev == "." || !(depth ? function : parens > 0) { keep[word] = true }
            else if prev in SHADER_TYPES || prev == "," && parens == declaration {
                // Commas in an initializer's function arguments do not
                // start new declarators.
                if depth { declaration = parens }
                locals[word] = true
            }
            tokens += { at, text: word }
            prev = word
            continue
        }
        if directive { continue }
        if c == '(' {
            keep[prev] = true
            parens++
        } else if c == ')' { parens-- }
        else if c == ';' { declaration = -1 }
        else if c == '{' {
            if !depth { function = prev == ")" }
            depth++
        } else if c == '}' { depth-- }
        prev = text[at:i]
    }
    if depth || parens || len(branches) { return text }
    for name in keep { locals.remove(name); }
    shader_compact(text, tokens, counts, locals)
}

def shader_data(source: str) -> str {
    // Do not try to lex multiline constructs, escaped newlines or strings.
    if "/*" in source || "\\" in source || "\"" in source { return source }
    let lines = source.split("\n")
    for i, line in lines {
        let end = line.index_of("//")
        if end < 0 { end = len(line) }
        else {
            let comment = line[end + 2:].trim()
            if comment == comment.upper() { continue }
        }
        let code = line[:end].trim()
        if "'" in code { return source }
        if code.starts_with("#") { continue }
        let out = ""
        let prev = ' '
        let space = false
        for j in 0..len(code) {
            let c = code[j]
            if c == ' ' || c == '\t' { space = true; continue }
            if space {
                // Never coalesce words, numbers or potential operators
                // (e.g. + +, / *, > >). Keep possible exponent signs apart.
                let exponent = prev == 'e' || prev == 'E' || prev == 'p' || prev == 'P'
                let pair = shader_word(prev) == shader_word(c) && !shader_delimiter(prev) && !shader_delimiter(c)
                if pair || (exponent && (c == '+' || c == '-')) {
                    out += ' '
                }
                space = false
            }
            out += c
            prev = c
        }
        lines[i] = out
    }
    let text = join(lines, "\n") + (source.ends_with("\n") ? "\n" : "")
    // The shared UI body must also work inside HLSL and Metal wrappers
    // whose macros and declarations are invisible here.
    if "HLSL" in source || "METAL" in source { return text }
    shader_glsl(text)
}
