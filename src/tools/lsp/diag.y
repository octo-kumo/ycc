// Resolve, parse, check and lint document text without code generation.
// target.y FIRST, before any module that reads it: it holds `res_target`, and
// types.y, arch_x64.y, asm.y and native.y all call target_is_windows(). ycc.y
// imports it in the same place, for the same reason -- a path import is
// flattened, so the binding has to exist before the reader is compiled.
import io;
import wintgt from "../../y/target.y";
import tags from "../../y/tags.y";
import lexer from "../../y/lexer.y";
import types from "../../y/types.y";
import rename from "../../y/rename.y";
import lint from "../../y/lint.y";
import native from "../../y/native.y";
import metapass from "../../y/meta.y";
import tov from "../../y/target_overlay.y";
import json;
import path;
import scan from "./scan.y";
import xref from "./xref.y";

// Named Finding, not Diag: a path import shares ONE namespace with everything
// else the program imports, so `type Diag` here would shadow `types.Diag` and
// break the checker's own err_at. (By-name std imports keep their namespace;
// path imports are flattened. That asymmetry is worth knowing.)
type Finding = { msg: str, line: long, col: long, kind: long, file: str, code: str };

const SEV_ERROR = 1;
const SEV_WARNING = 2;

// Use the compiler's own bindings for readline and qualified library names.
def externs_for(su: [Unit], snames: [str]) -> [Sym] {
    unit_externs(su, snames, [], []).ext
}

def file_of(o: Origin, ln: long) -> str { origin_position(o, ln).file };

def line_in_file(o: Origin, ln: long) -> long { origin_position(o, ln).line };

// Parse the same one-line directive as the compiler before invoking the
// resolver. Its missing-file and missing-module errors exit the process.
type Imp = { spec: ImportSpec, line: long, col: long };

def imports_of(text: str) -> [Imp] {
    let out: [Imp] = [];
    let spans = scan.scan_full(text).spans;
    let i = 0;
    while (i < len(spans)) {
        let s = spans[i];
        if ((s.kind == scan.K_keyword || s.kind == scan.K_contextual) && text[s.off:s.end] == "import"
            && (i == 0 || spans[i - 1].line != s.line)) {
            let imp = scan.scan_import(text, spans, i);
            if (imp.spec.error == "") {
                let col = s.col;
                if (imp.spec.path != "") {
                    for j in i + 1..imp.next {
                        if (spans[j].kind == scan.K_string) { col = spans[j].col; break; };
                    };
                };
                out += { spec: imp.spec, line: s.line, col: col };
            };
            i = imp.next;
        } else { i++; };
    };
    out
}

// An import that cannot be found on disk. Reported HERE rather than left to the
// resolver, because native_resolve_x handles it by printing to stdout and
// exit(1) -- which in a server is a dead request handler and a line of
// unframed text in the client's stream. Getting the import wrong is an everyday
// thing to do (a typo, or a file not created yet), so it has to be a squiggle.
def missing_imports(text: str, dir: str, path: str) -> [Finding] {
    let out: [Finding] = [];
    foreach (im in imports_of(text)) {
        let msg = "";
        let spec = im.spec;
        if (spec.path != "") {
            let target = if (spec.path.starts_with("/")) { spec.path } else { dir + "/" + spec.path };
            if (!fs.exists(target)) { msg = "cannot open import '" + spec.path + "'"; };
        } else if (native.std_lib_index(spec.name) < 0) {
            if (spec.standard) { msg = "unknown standard module '" + spec.name + "'"; }
            else if (native.std_resolve(spec.name, dir) == "") { msg = "cannot find module '" + spec.name + "'"; };
        };
        if (msg != "") {
            out += { msg: msg, line: im.line, col: im.col, kind: SEV_ERROR, file: path, code: "Y106" };
        };
    }
    out
}

// A .ycontext names the entry point for modules sharing a flat namespace.
// It is relative to its directory; an unrelated file still checks on its own.
def context_entry(dir: str) -> str {
    let at = source_path(dir);
    while (true) {
        let config = io.text_option(fs.read_text(at + "/.ycontext"));
        if (config != none) {
            let entry = trim(config!);
            if (entry != "") {
                let full = source_path(path.join(at, entry));
                if (fs.is_file(full)) { return full; };
            };
            return "";
        };
        let parent = path.dirname(at);
        if (parent == at) { return ""; };
        at = parent;
    };
    ""
};

def document_file(o: Origin, path: str) -> long {
    let full = source_path(path);
    for i in 0..len(o.files) {
        if (source_path(o.files[i]) == full) { return i; };
    };
    -1
};

def document_resolve(src: str, dir: str, file: str, pack: str) -> Resolved {
    let entry = context_entry(dir);
    set_meta_pack(pack);
    // An open NAME.TARGET.y is analysed for its own target, with the base
    // merged (the compiler's resolver does the merge; this just says which
    // target). The target is put back before every return.
    let ovt = tov.tov_overlay_target(file);
    let saved_target = res_target;
    if (ovt != "") { res_target = ovt; };
    if (entry != "" && entry != source_path(file)) {
        set_source_overlay(file, src);
        metapass.meta_begin();
        let nr = native_resolve_x(io.text_option(fs.read_text(entry))!, path.dirname(entry), 0, entry);
        metapass.mg_set(false);
        set_source_overlay("", "");
        if (document_file(nr.origin, file) >= 0) {
            res_target = saved_target;
            return nr;
        };
    };
    metapass.meta_begin();
    let nr = native_resolve_x(src, dir, 0, file);
    metapass.mg_set(false);
    res_target = saved_target;
    nr
};

// Diagnostics for one document. Named `diagnose`, not `check`, because src/y/std/regex.y
// already defines `check` and a path import flattens both into one namespace
// (`ytest check-names`).
//
//   text      the buffer as the editor holds it, unsaved edits included
//   dir       the directory imports resolve against
//   path      the document's own path, used to label its diagnostics and to
//             resolve its imports
//   pack      the std pack, or "" to compile the std units from source
//   wlevel    0 or 1, as `ycc --warnings=extra`
def diagnose_raw(text: str, dir: str, path: str, pack: str, wlevel: long) -> [Finding] {
    let out: [Finding] = [];

    // The buffer is scanned and its imports resolved BEFORE the compiler sees
    // it. Repair comes first: tokenize calls exit(1) on an unterminated string
    // or block comment, which in a server is fatal on the first `"` a user
    // types (LSP.md R1.10). The repair is a copy; the editor's buffer is
    // untouched.
    let rp = scan.repair(text);
    let src = rp.text;
    foreach (b in rp.bad) {
        let why = "unterminated " + scan.kind_name(b.kind);
        out += { msg: why, line: b.line, col: b.col, kind: SEV_ERROR, file: path, code: "Y100" };
    }

    // Meta syntax is checked before expansion, including an unfinished block
    // while typing. The scanner returns its exact source position without exit.
    metapass.meta_begin();
    let ms = metapass.meta_scan(src, 0, dir);
    metapass.mg_set(false);
    if (!ms.ok) {
        return out + [{ msg: ms.err, line: ms.eline, col: ms.ecol, kind: SEV_ERROR, file: path, code: "Y107" }];
    };

    let gone = missing_imports(src, dir, path);
    if (len(gone) > 0) {
        // The resolver would exit(1) on one of these, taking the whole request
        // with it. Stopping here instead means the user gets the message they
        // need, as a diagnostic on the right line.
        //
        // And only those: with a file missing there is no program to check, so
        // every other finding would be a cascade off the same cause -- a wall of
        // red for one typo, which is how a user learns to ignore the panel. The
        // errors come back as soon as the import resolves, because the editor
        // re-checks on every keystroke.
        return out + gone
    }

    let nr = document_resolve(src, dir, path, pack);
    let su = std_units(nr.std, pack);
    // Prepare library type aliases for strip_ns. The lexical resolver also
    // receives the package names and the default arguments declared by
    // those libraries.
    let xt = unit_externs(su, nr.std, [], nr.pkgs);
    unit_prep(xt);

    // nr.src is the SPLICED text: this document with every import inlined ahead
    // of it. That is what has to be parsed -- parsing the buffer on its own
    // would make every imported name undefined and attribute the whole program
    // to the wrong file. It is repaired a second time because an IMPORTED file
    // can hold an unterminated literal of its own, and tokenize would exit(1)
    // on it just the same. Only the first repair's findings are reported: those
    // are in the user's buffer, at positions they can see.
    let rp2 = scan.repair(nr.src);
    let toks = lexer.tokenize(rp2.text);
    let ast = native.parse_resolved(toks, nr);

    // strip_ns + rename are the two passes compile_unit runs before the
    // checker; both are exported, so the pipeline can be driven directly.
    let ast2 = strip_ns(ast, nr.imports) as Block;
    let ast3 = rename.rename_program_x(ast2, xt.dfl, nr.origin.file, nr.origin.mods, nr.imports, xt.pkgs);

    let errors = types.check_program(ast3, xt.ext);
    // Generated lines use the same lint policy as a command-line compile.
    let warnings = lint.lint_unit(ast, ast3, nr.origin.file, nr.origin.mods, wlevel, nr.ogen, native.unused_imports(), false);

    // The checker's and the linter's lines are SPLICED lines; a Finding's are the
    // line in the file it names. See line_in_file.
    let o = nr.origin;
    foreach (e in errors) {
        let pos = origin_position(o, e.line);
        out += { msg: e.msg, line: pos.line, col: e.col, kind: SEV_ERROR, file: pos.file, code: e.code };
    }
    foreach (w in warnings) {
        let pos = origin_position(o, w.line);
        out += { msg: w.msg, line: pos.line, col: w.col, kind: SEV_WARNING, file: pos.file, code: w.code };
    }
    out
}

// A meta compiler can exit on malformed generated code. Keep that failure in a
// child and turn its output into a finding rather than losing the notification.
const FINDING_FRAME = "\nYLSFINDINGS1\n";

def finding_text(findings: [Finding]) -> str {
    let rows: [json.Val] = [];
    foreach (f in findings) {
        rows += json.array([json.str(f.msg), json.num(f.line), json.num(f.col), json.num(f.kind), json.str(f.file), json.str(f.code)]);
    };
    json.stringify(json.array(rows))
};

def diagnose(text: str, dir: str, path: str, pack: str, wlevel: long) -> [Finding] {
    let pf: [long; 1] = [0];
    if (syscall(22, &pf[0]) != 0) {
        return [{ msg: "cannot create diagnostic pipe", line: 1, col: 1, kind: SEV_ERROR, file: path, code: "Y108" }];
    };
    let rfd = pf[0] & 0xffffffff;
    let wfd = pf[0] >>> 32;
    let pid = syscall(57);
    if (pid == 0) {
        fs.close(fs.from_fd(rfd));
        syscall(33, wfd, 1);
        syscall(33, wfd, 2);
        if (wfd != 1) { fs.close(fs.from_fd(wfd)); };
        let findings = diagnose_raw(text, dir, path, pack, wlevel);
        fs.write_all(fs.from_fd(1), bytes(FINDING_FRAME + finding_text(findings)));
        syscall(231, 0);
    };
    fs.close(fs.from_fd(wfd));
    let input = fs.from_fd(rfd);
    let frame = io.bytes_option(fs.read_all(input));
    fs.close(input);
    let output = if (frame == none) { "" } else { from_bytes(frame!) };
    let status = if (pid < 0) { -1 } else { wait_pid(pid) };
    let start = last_index_of(output, FINDING_FRAME);
    if (status == 0 && start >= 0) {
        if let json.Document doc = json.parse(output[start + len(FINDING_FRAME):]) {
            let findings: [Finding] = [];
            foreach (row in json.as_arr(doc.value)!) {
                let fields = json.as_arr(row)!;
                findings += { msg: json.as_str(fields[0])!, line: json.as_long(fields[1])!,
                    col: json.as_long(fields[2])!, kind: json.as_long(fields[3])!, file: json.as_str(fields[4])!, code: json.as_str(fields[5])! };
            };
            return findings;
        };
    };
    let msg = trim(output);
    if (msg == "") { msg = "diagnostic analysis failed (status " + status as str + ")"; };
    [{ msg: msg, line: 1, col: 1, kind: SEV_ERROR, file: path, code: "Y108" }]
};

// ── cross-file navigation (LSP.md 11.4) ──────────────────────────────────
//
// The top-level declarations of the SPLICED program, resolved to a file and a
// line in THAT file.
//
// `diagnose` throws the spliced program and the renamed AST away once it has the
// findings, and both are exactly what go-to-definition needs (§11.4 has the
// measurement): the renamer gives a binding a name of the form `orig$N` shared
// by its definition and its uses, and a splice inlines a module at top level so
// `origin.file` sends each of those lines back to the file it came from.
//
// It lives here rather than in xref.y because this file already has `file_of`,
// and duplicating it would be a second answer to "which file is this line".
//
// `check_program` is NOT run: navigation needs no types, and the checker is the
// expensive half of a compile. The trade is that a buffer with a type error
// still navigates, which is what an editor wants -- the error is already in the
// diagnostics channel.
// `mine` is the buffer's own line -> the SPLICED line, which is what every
// position in the compiler's tables is keyed by. It is built from the origin map
// rather than guessed from the splice order, because a program can import the
// same module twice, nest imports, or have an import whose own source declares
// things -- the order is an implementation detail and the map is the truth.
// `self_path` is the buffer's own path, so "which of these names came from
// somewhere else" is answerable: `files` maps every spliced top-level name to its
// origin file, and a module's members are the ones that are not this file's.
//
// `units` is every linked unit the buffer asked for, with each one's `exports`
// (`Sym` = name, label, type) already compiled. It is here because a module's
// members are the ONLY complete answer to "what can follow this `.`", and the LSP
// had no way to get them: `names`/`files` cover the buffer's own path imports and
// nothing else, so `math.` fell through to the string methods.
//
// The units come from the SAME `std_units(nr.std, pack)` call the checker needs,
// so this is the list that was loaded anyway rather than a second load.
type Prepared = { names: [str], lines: { str => long }, files: { str => str }, mine: [long], units: [Unit], self_path: str, methods: { str => long } };

// The prepared index for `text`, or none when it cannot be resolved -- a missing
// import, an unterminated literal, a path that does not exist. None is the
// honest answer in each case, and it is not an error: `diagnose` reports those
// separately and says so.
// `pack` is the std pack, or "" to compile the std units from source -- the same
// argument `diagnose` takes, and for the same reason it matters here too.
//
// It used to be `externs_none()`, i.e. the checker was asked about the spliced
// program with NO std units linked. Every std name therefore came back
// "undefined function", every expression that used one got `tunk` instead of a
// type, and the consequence reached the editor: hovering `math.exp` showed
// nothing, because there was no type to show. The diagnostics path was right all
// along -- `diagnose` has always passed the real `externs_for(su, nr.std)` -- so
// the two disagreed about the same buffer, which is worse than either being wrong.
def xref_for(text: str, dir: str, path: str, pack: str) -> Prepared? {
    let out: Prepared? = none;
    let rp = scan.repair(text);
    if (len(rp.bad) == 0) {
        metapass.meta_begin();
        let ms = metapass.meta_scan(rp.text, 0, dir);
        metapass.mg_set(false);
        if (!ms.ok) { return none; };
        // No unterminated literal in the user's own buffer, so the program lexes
        // and there is something to navigate. When there IS one, diagnose
        // reports it and this answers none -- a program that does not lex has no
        // scope to ask about.
        if (!missing_import_here(text, dir)) {
            let nr = document_resolve(rp.text, dir, path, pack);
            // nr.src, the SPLICED text -- NOT rp.text. Parsing the buffer on its
            // own leaves every imported name undefined and yields a tree of one
            // file's declarations, while the origin map below indexes the spliced
            // program; the two then disagree and every name is attributed to
            // whichever module's lines happen to sit at that number. That is what
            // the first version of this did, and it produced exactly one name,
            // attributed to the wrong file.
            let ast = native.parse_resolved(lexer.tokenize(nr.src), nr);
            // the units first, and the front half as diagnose runs it
            let units = std_units(nr.std, pack);
            let xt = unit_externs(units, nr.std, [], nr.pkgs);
            unit_prep(xt);
            import_begin(nr.origin.scope, nr.origin.file, nr.origin.mods, nr.origin.files, nr.origin.line);
            let ast2 = strip_ns(ast, nr.imports) as Block;
            // rename_program_x2, not rename_program_x, and only the tree is read
            // back. The second half of its answer -- the def site of every
            // binding, including the locals and parameters no LSP table has -- is
            // not consumed here, and LSP.md 9.2 says why with the measurement:
            // the cross-file definition path still re-reads the target file to get
            // its declaration's SIGNATURE and doc comment, which a position does
            // not carry, so a column the server already had is all the map would
            // save. Binding it to a name would only have made the compiler warn.
            let ast3: Block = rename.rename_program_x2(ast2, xt.dfl, nr.origin.file, nr.origin.mods, nr.imports, xt.pkgs).ast;
            let x = xref.tops_of(ast3);
            // Method lookup chose a specific declaration, not just a
            // spelling. Keep the name's source position for overloads.
            let methods: { str => long } = {};
            foreach (n in ast3.stmts) {
                if (n.k != K.decl) { continue; };
                let decl = n as Decl;
                if (method_key(decl.name) == "") { continue; };
                let ln = decl.nline;
                if (ln > 0 && ln <= len(nr.origin.line)) {
                    methods[xref.strip_uniq(decl.name)] = nr.origin.line[ln - 1] * 65536 + decl.ncol;
                };
            };
            // From the origin map, not from a line count: a header comment before
            // the imports made the old shift wrong for every line after them.
            // xref.own_lines says which and by how much.
            let mine = xref.own_lines(nr.origin, xref.nlines(rp.text), document_file(nr.origin, path));
            let lines: { str => long } = {};
            let files: { str => str } = {};
            let names: [str] = [];
            foreach (pair in xref.tops_pairs(x)) {
                let tab = index_of(pair, "\t");
                let nm = pair[0:tab];
                // to long answers long? now, and the text after the tab is not
                // guaranteed to be a number: a missing tab makes tab -1 and
                // this reads the whole pair. 0 is the read it had before.
                let ln = 0;
                let lv = pair[tab + 1:len(pair)] to long;
                if (lv != none) { ln = lv !; };
                if (ln > 0 && ln <= len(nr.origin.file) && file_of(nr.origin, ln) != path) {
                    let fid = nr.origin.file[ln - 1];
                    if (fid >= 0 && fid < len(nr.origin.scope.public)) {
                        let public = nr.origin.scope.public[fid];
                        if (len(public) > 0 && !(nm[last_index_of(nm, ".") + 1:] in public)) { continue; };
                    };
                };
                lines[nm] = ln;
                files[nm] = file_of(nr.origin, ln);
                names += nm;
            };
            // check_program with the expression index ON. The table it leaves
            // behind lives in types.y's module globals, which is where
            // expr_type() reads it from -- so the LSP never copies a type, it
            // asks the checker for the one it already computed.
            type_index_on();
            let errs = check_program(ast3, xt.ext);
            type_index_off();
            // The errors themselves are diagnose()'s job; xref_for only wants the
            // side effect. A buffer that does not type-check still navigates and
            // still hovers: the errors are already in the diagnostics channel, and
            // refusing to answer because of them would make the editor feel broken
            // in exactly the situation where a person is trying to fix it.
            let _ = errs;
            out = some({ names: names, lines: lines, files: files, mine: mine, units: units, self_path: path, methods: methods });
        };
    };
    out
}

// Does the text name an import whose file is missing? A buffer with no imports
// at all needs no splice and no rename, which is the common case for a scratch
// file and worth not paying for.
def missing_import_here(text: str, dir: str) -> bool {
    let bad = false;
    foreach (f in missing_imports(text, dir, "")) {
        if (f.kind == SEV_ERROR) { bad = true; };
    };
    bad
}

export { Imp, Finding, SEV_ERROR, SEV_WARNING, check, imports_of, missing_imports, externs_for, file_of,
    line_in_file, Prepared, xref_for, diagnose };
