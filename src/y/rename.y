// rename.y — static name resolution (uniquify) for the native pipeline.
//
// Compiler role: take the syntax AST after strip_ns and give every binding a
// unique name, rewrite every reference to it, resolve type aliases and inline
// call-site defaults. The checker and emitter then work in a flat namespace
// without implementing lexical scope again.
//
// The reader's route is docs/compiler/README.md.

// For its AST and type aliases.
import tags from "./tags.y";
import facts from "./checked.y";
import parser from "./parser.y";
import wordspec from "./language_schema.y";
import rnshapes from "./rn_shapes.y";
import inf from "./infer_params.y";
import argbind from "./arguments.y";
import codecs from "./json_codec.y";
import types from "./types.y";

// The renamer's state: the scopes, innermost last, each binding names
// to their unique names; n, the counter behind the `$N` suffixes; tys,
// the type aliases (rn_prepass_one).
type RnBind = { orig: str, uniq: str };
type RnSt = { scopes: [[RnBind]], n: long, tys: [Field] };
let rn_self_params: [str] = [];
let rn_self_defs: [Node] = [];

let rn_types_seed: [Field] = [];
let rn_types_out: [Field] = [];

// Compiled units publish bare bindings under their unit name. A spliced
// module's type names already have the qualifier.
let rn_unit = "";
let rn_seeds = 0;
type RnAlias = { line: long, local: bool, resolved: Type };
let rn_aliases: [RnAlias] = [];

def rn_set_unit(name: str) -> void { rn_unit = name; };

let rn_ext: [Sym] = [];
let rn_json: JsonSites = { value: { k: K.tnone }, sites: {}, shapes: [], direct: false };
let rn_json_used = false;

def rn_types_seed_set(xs: [Field], ext: [Sym]) {
    rn_types_seed = xs;
    rn_ext = ext;
};

def rn_json_site(n: Node) -> long {
    if (len(rn_json.shapes) == 0) { return -1; };
    rn_json.sites[n.eid] ?? -1
};

def rn_types_out_get() -> [Field] {
    rn_types_out
};
type RnRes = { st: RnSt, node: Node };
type RnStmts = { st: RnSt, stmts: [Node] };

// The modules imported by name (rename_program_x): each line's file
// (native.y's origin map), each file's module ("" for the program's own
// files), the module names, and the module of the top-level statement
// being renamed ("" for the program's own code).
let rn_ofile: [long] = [];
let rn_fmods: [str] = [];
let rn_mods: [str] = [];
let rn_flat_imports: [str] = [];
let rn_package_imports: [str] = [];
// The aliases modules declare at their top level, as `m.T` (rn_top).
let rn_mod_types: [str] = [];
let rn_mod = "";
let rn_line = 0;
let rn_top_files: NameIx = parser.nameix_new(8);
// Top-level bindings indexed by "<owner-file>:<orig-name>" -> uniq, so flat
// file imports resolve `p.a` to `p`'s binding and same-file globals win over
// spliced imports regardless of order.
let rn_file_binds: { str => str } = {};

def rn_owner(file: long) -> long {
    let owners = import_info.owners;
    if (file >= 0 && file < len(owners)) { owners[file] } else { file }
};

def rn_file_bind(file: long, orig: str, uniq: str) -> void {
    if (file >= 0 && orig != "") {
        rn_file_binds[rn_owner(file) as str + ":" + orig] = uniq;
    };
};

def rn_flat_targets(line: long, local: str) -> [long] {
    let out: [long] = [];
    let owner = import_file(line);
    if (owner < len(import_scopes)) {
        foreach (b in import_scopes[owner]) {
            if (b.local == local && b.member == "" && b.module == "" && b.target >= 0 && !(b.target in out)) {
                out += b.target;
            };
        };
    };
    if (len(out) == 0) {
        foreach (b in import_info.bindings) {
            if (b.local == local && b.member == "" && b.module == "" && b.target >= 0 && !(b.target in out)) {
                out += b.target;
            };
        };
    };
    out
};

def rn_flat_lookup(target: long, key: str) -> str {
    let t = rn_owner(target);
    let hit = rn_file_binds[t as str + ":" + key];
    if (hit != none) { return hit!; };
    let reached = [t];
    let i = 0;
    while (i < len(reached)) {
        foreach (b in import_scopes[reached[i]]) {
            if (b.target < 0 || b.module != "") { continue; };
            let next = rn_owner(b.target);
            if (!(next in reached)) {
                let h = rn_file_binds[next as str + ":" + key];
                if (h != none) { return h!; };
                reached += next;
            };
        };
        i++;
    };
    ""
};

def rn_fresh(st: RnSt, orig: str) -> { st: RnSt, name: str } {
    { st: ({ scopes: st.scopes, n: st.n + 1, tys: st.tys }), name: (orig + "$" + st.n as str) }
};

def rn_push(st: RnSt) -> RnSt {
    st.scopes += [[]];
    st
};

// Push and pop mutate the same scope stack, preserving outer bindings.
def rn_pop(st: RnSt) -> RnSt {
    st.scopes.remove(len(st.scopes) - 1);
    st
};

def rn_define(st: RnSt, orig: str, uniq: str) -> RnSt {
    let scopes = st.scopes;
    let top = scopes[len(scopes) - 1];
    top += { orig: orig, uniq: uniq };
    st
};

// The builtins' names, and those the unit's top level defines again: usually
// none. A file means the builtin by such a name unless it can see the new
// definition. Every other top-level name keeps the shared namespace of the
// spliced files.
let rn_builtins: { str => bool } = {};
let rn_clash: [str] = [];
// The statement being renamed is an instance of a std template (generics.y),
// which carries the line of the code that asked for it.
let rn_template = false;

def rn_lookup(st: RnSt, name: str) -> str {
    let u = "";
    if (rn_mod == "") {
        u = rn_lookup_to(st, name, 0);
        if (u != "" && rn_line > 0) {
            let f = parser.nameix_get(rn_top_files, u);
            if (f >= 0) {
                let cur = import_file(rn_line);
                if (rn_owner(f) != cur) {
                    let own = rn_file_binds[cur as str + ":" + name];
                    if (own != none) { u = own!; };
                };
            };
        };
    } else {
        // a module's code: its locals (frames 2 up: 0 is empty, 1 holds
        // the top level), then its own top-level names, then the rest
        u = rn_lookup_to(st, name, 2);
        if (u == "") { u = rn_lookup_to(st, rn_mod + "." + name, 1); }
        if (u == "") { u = rn_lookup_to(st, name, 0); }
    };
    if (len(rn_clash) > 0 && u != "" && name in rn_clash && !rn_sees(u)) { "" } else { u }
};

def rn_clashes(stmts: [Node]) -> void {
    rn_clash = [];
    if (len(rn_builtins) == 0) { foreach (name in wordspec.INTRINSICS) { rn_builtins[name] = true; }; };
    let extra: [str] = [];
    foreach (sym in rn_ext) { if (index_of(sym.name, ".") < 0) { extra += sym.name; }; };
    foreach (s in stmts) {
        if (s.k != K.decl) { continue; };
        let name = (s as Decl).name;
        let cut = index_of(name, "$");
        if (cut > 0) { name = name[:cut]; };
        if ((name in rn_builtins || name in extra) && !(name in rn_clash)) { rn_clash += name; };
    };
};

// Whether the code being renamed can see the top-level binding `uniq`: it is
// in the same file, or in one this file imports, directly or not, and exports.
def rn_sees(uniq: str) -> bool {
    let file = parser.nameix_get(rn_top_files, uniq);
    if (file < 0) { return true; };
    if (rn_template) { return false; };
    let owners = import_info.owners;
    if (file < len(owners)) { file = owners[file]; };
    let reached = [import_file(rn_line)];
    if (file == reached[0]) { return true; };
    let i = 0;
    while (i < len(reached)) {
        foreach (b in import_scopes[reached[i]]) {
            if (b.target < 0) { continue; };
            let target = owners[b.target];
            if (target == file) { return rn_private(uniq, rn_line) == ""; };
            if (!(target in reached)) { reached += target; };
        };
        i++;
    };
    false
};

let rn_ix: NameIx = parser.nameix_new(8);
let rn_ixn = 0;

// rn_lookup in the frames from the innermost down to frame `lo`.
def rn_lookup_to(st: RnSt, name: str, lo: long, top_only: bool = false) -> str {
    let i = if (top_only) { 1 } else { len(st.scopes) - 1 };
    while (i >= lo) {
        let frame = st.scopes[i];
        if (i == 1 && len(frame) > 256 && name != "") {
            if (rn_ixn == 0) { rn_ix = parser.nameix_new(1024); };
            while (rn_ixn < len(frame)) {
                let b = frame[rn_ixn];
                if (b.orig != "") { parser.nameix_put(rn_ix, b.orig, rn_ixn); };
                rn_ixn++;
            };
            let at = parser.nameix_get(rn_ix, name);
            if (at >= 0) { return frame[at].uniq; };
        } else {
            let j = len(frame) - 1;
            while (j >= 0) {
                if (frame[j].orig == name) { return frame[j].uniq; };
                j--;
            };
        };
        i--;
    };
    ""
};

// ── the def sites ────────────────────────────────────────────────────────
let rn_defs: NameIx = parser.nameix_new(1024);
let rn_want_defs: bool = false;
// Only the editor asks for occurrences. Retain the resolved binding so two
// locals with the same spelling never share a reference list.
type BindingSite = { binding: str, line: long, col: long, declaration: bool };
let rn_sites: [BindingSite] = [];
def rn_site(binding: str, line: long, col: long, declaration: bool) {
    if binding != "" && line > 0 && col > 0 {
        rn_sites += { binding: binding, line: line, col: col, declaration: declaration };
    }
}
// Calls can precede the declaration. Join named arguments to the renamed
// parameter after the pass, using the callee identity rather than spelling.
let rn_param_ids: { str => str } = {};
type NamedUse = { target: str, dot_line: long, dot_col: long, label: str, site: long };
let rn_labels: [NamedUse] = [];
let rn_enclosing = "";
def rn_occurrences() -> [BindingSite] {
    let sites = rn_sites[:];
    for label in rn_labels {
        let target = if label.dot_line > 0 { types.method_at(label.dot_line, label.dot_col) } else { label.target };
        if let some(binding) = rn_param_ids[target + ":" + label.label] {
            sites += { binding: binding, line: label.site / 65536, col: label.site % 65536, declaration: false }
        }
    }
    sites
};

// The name's position, or none. -1 is the sentinel and a consumer must treat it
// as "no site in the source", never as line -1.
def rn_def_site(uniq: str) -> long {
    let out = -1;
    if (rn_want_defs) {
        let packed = parser.nameix_get(rn_defs, uniq);
        if (packed >= 0) { out = packed; };
    };
    out
}

// The line of a def site, and its column. Two readers rather than one tuple so
// the packing stays private to this file.
def rn_def_line(st: long) -> long { st / 65536 }
def rn_def_col(st: long) -> long { st % 65536 }

// Only ever called when rn_want_defs is set: the flag is tested at rn_bind's
// call site, for the same reason as tci_note -- a call on the path of every
// binding in every compile is the cost, not the work inside it.
def rn_note_def(uniq: str, line: long, col: long) -> void {
    if (line > 0 && col >= 0) {
        parser.nameix_put(rn_defs, uniq, line * 65536 + col);
    };
};

// Bind one name in the current scope, return {st, uniq}.
//
// `line`/`col` are the NAME's, not the keyword's, so they differ from the
// declaration node's own position by however much whitespace followed `let`/`def`.
def rn_bind(st: RnSt, orig: str, line: long, col: long) -> { st: RnSt, uniq: str } {
    let r = rn_fresh(st, orig);
    st = rn_define(r.st, orig, r.name);
    if (rn_want_defs) { rn_note_def(r.name, line, col); rn_site(r.name, line, col, true); };
    if (len(st.scopes) == 2) {
        let f = rn_source_file(line);
        parser.nameix_put(rn_top_files, r.name, f);
        rn_file_bind(f, orig, r.name);
    };
    { st: st, uniq: r.name }
};

def rn_list(nodes: [Node], st: RnSt) -> { st: RnSt, nodes: [Node] } {
    let out: [Node] = [];
    nodes.foreach((e) => {
        let r = rn_node(e, st);
        st = r.st;
        out += r.node;
    });
    { st: st, nodes: out }
};

// A selected value is another spelling for the same binding, not a new
// variable. Use the canonical name for both reads and assignment places.
def rn_reference(st: RnSt, name: str, line: long) -> str {
    if (import_advanced && index_of(name, ".") < 0) {
        let target = import_binding(line, name);
        if (target != "" && rn_lookup_to(st, name, 2) == "") {
            let owner = import_file(line);
            if (owner < len(import_scopes)) {
                foreach (b in import_scopes[owner]) {
                    if (b.local == name && b.member != "" && b.module == "" && b.target >= 0) {
                        let flat_u = rn_flat_lookup(b.target, b.member);
                        if (flat_u != "") { return flat_u; };
                    };
                };
            };
            let bound = rn_lookup_to(st, target, 1, true);
            if (target.starts_with("json.")) { rn_json_used = true; };
            if (bound != "") { return bound; };
            return target;
        };
    };
    rn_lookup(st, name)
};

def rn_private(name: str, line: long) -> str {
    let owner = parser.nameix_get(rn_top_files, name);
    if owner < 0 || owner == import_file(line) { return "" }
    let ckey = parser.ctor_key(name);
    if ckey != "" { return private_member(owner, ckey, line) }
    let key = parser.method_key(name);
    private_member(owner, key == "" ? name : key, line)
}

def rn_id(st: RnSt, name: str, line: long, col: long, member_line: long = 0, member_col: long = 0) -> RnRes {
    // Assertion failures must not call a user declaration shadowing a builtin.
    if name == "#assert.exit" || name == "#assert.eprintln" {
        return { st, node: { eid: 0, k: K.id, v: name[8:], line, col } }
    }
    let u = rn_reference(st, name, line);
    if name.contains("$pick") {
        let cut = index_of(name, "$pick");
        let base = name[:cut];
        let dot = last_index_of(base, ".");
        let prefix = base[:dot + 1];
        let target = name.contains("$pickExplicit") ? "" : rn_reference(st, base, line);
        let members: [str] = [];
        if argbind.overloaded(target) { members = argbind.alternatives(target)[:] }
        else if target != "" { members += target }
        let parts = split(name, ":");
        for i in 1..len(parts) {
            let member = rn_lookup(st, prefix + parts[i]);
            if member != "" { members += member }
        }
        u = name + "$" + target;
        argbind.overload_group(u, members)
    }
    if rn_want_defs {
        if member_line > 0 { rn_site(u, member_line, member_col, false) }
        else { rn_site(u, line, col, false) }
    }
    if (u != "") {
        let problem = rn_private(u, line);
        if (problem != "") { return {st: st, node: {eid: 0, k: K.err, msg: problem, line: line, col: col}}; };
    };
    {st: st, node: {eid: 0, k: K.id, v: u == "" ? name : u, line: line, col: col}}
};

// Only inheritance edges participate in this DFS. Copy the raw fields
// before resolving field types, so a parent may refer to its child through
// an ordinary recursive field. Compare duplicate fields after flattening.
type FieldCheck = { first: Field, next: Field, line: long };
let rn_graph_errors: [Node] = [];
def rn_parent_error(line: long, msg: str) -> void {
    rn_graph_errors += { eid: 0, k: K.err, msg: msg, line: line, col: 1 }
}

def rn_check_field(line: long, first: Field, next: Field) -> void {
    if first.opt != next.opt || !types.teq(first.typ, next.typ) {
        rn_parent_error(line, "conflicting inherited field '" + first.name
            + "' (" + types.tstr(first.typ) + " and " + types.tstr(next.typ) + ")")
    }
}

def rn_has_parents(t: Type) -> bool {
    if t.k != K.trec { return false }
    let fs = (t as TRec).fields;
    len(fs) > 0 && fs[0].name == "$extends"
}

def rn_parent(st: RnSt, ix: long, state: [long], checks: [FieldCheck]) -> Type {
    if ix < 0 { return { k: K.tunk } }
    let entry = st.tys[ix];
    if ix < rn_seeds || state[ix] == 2 { return entry.typ }
    let line = rn_aliases[ix - rn_seeds].line;
    if state[ix] == 1 {
        rn_parent_error(line, "cyclic record inheritance through '" + entry.name + "'");
        return { k: K.tunk }
    }
    state[ix] = 1;
    let t = entry.typ;
    if t.k == K.tname {
        let target = rn_alias_index_go(st, (t as TName).name);
        let base = self(st, target, state, checks);
        state[ix] = 0;
        return base
    }
    if rn_has_parents(t) {
        entry.typ = rn_merge_parents(st, (t as TRec).fields, line, state, checks)
    }
    state[ix] = 2;
    entry.typ
}

// Named declarations use the DFS above. At an anonymous use site the
// parent aliases and the fields in the expression are already resolved.
def rn_merge_parents(st: RnSt, fs: [Field], line: long, state: [long], checks: [FieldCheck]) -> Type {
    let merged: [Field] = [];
    let seen: {str => long} = {};
    for edge in fs {
        let add = [edge];
        if edge.name == "$extends" {
            let base = edge.typ;
            if len(state) > 0 {
                let target = rn_alias_index_go(st, (base as TName).name);
                base = rn_parent(st, target, state, checks)
            }
            base = types.unfold(base);
            if base.k == K.tunk || base.k == K.tname { continue }
            if base.k != K.trec {
                rn_parent_error(line, "parent must be a record, got " + types.tstr(base));
                continue
            }
            add = (base as TRec).fields
        }
        for field in add {
            if let some(at) = seen[field.name] {
                if len(state) == 0 { rn_check_field(line, merged[at], field) }
                else { checks += { first: merged[at], next: field, line } }
            } else {
                seen[field.name] = len(merged);
                merged += field
            }
        }
    }
    { k: K.trec, fields: merged }
}

// Hoist functions and aliases before resolving overloads and parent edges.
def rn_prepass(stmts: [Node], st: RnSt) -> RnSt {
    let first = len(st.tys);
    for e in stmts { st = rn_prepass_one(e, st) }
    for e in stmts {
        if e.k != K.decl { continue }
        let name = (e as Decl).name;
        let cut = index_of(name, "$over");
        if cut > 0 { argbind.add_overload(rn_lookup(st, name[:cut]), rn_lookup(st, name)) }
    }
    let state: [long] = [];
    let checks: [FieldCheck] = [];
    for i in first..len(st.tys) {
        if !rn_has_parents(st.tys[i].typ) { continue }
        if len(state) == 0 { for j in 0..len(st.tys) { state += 0 } }
        rn_parent(st, i, state, checks);
    }
    for check in checks {
        let a = rn_type_go(st, check.first.typ, 1);
        let b = rn_type_go(st, check.next.typ, 1);
        rn_check_field(check.line, { ...check.first, typ: a }, { ...check.next, typ: b })
    }
    let mod = rn_mod;
    let line = rn_line;
    for e in stmts {
        if e.k != K.decl || (e as Decl).v.k != K.func { continue }
        let decl = e as Decl;
        let func = decl.v as Func;
        if !func.defs.some(d => d.k == K.dot) { continue }
        if len(st.scopes) == 2 { rn_mod = rn_stmt_mod(e); rn_line = e.line }
        argbind.arg_signature(rn_lookup(st, decl.name)).vals = rn_defaults(st, func.defs)
    }
    rn_mod = mod;
    rn_line = line;
    st
}

// Parameter defaults with each enum case resolved where it is written.
def rn_defaults(st: RnSt, defs: [Node]) -> [Node] {
    if !defs.some(d => d.k == K.dot) { return defs }
    defs.map(d => d.k == K.dot ? rn_default_case(st, d as Dot) : d)
}
def rn_default_case(st: RnSt, d: Dot) -> Node {
    let made = rn_case(st, d);
    if made.k == K.void { return { eid: 0, k: K.err, msg: "a default value must be a literal or an enum case", line: d.line, col: d.col } }
    rn_node(made, st).node
}

let rn_has_nominals = false;
// The last names of the enum cases in sight.
let rn_cases: {str => bool} = {};
// Variables declared with `let`, by unique name.
let rn_lets: {str => bool} = {};
def rn_note_case(name: str) -> void { if name.contains(".") { rn_cases[name[last_index_of(name, ".") + 1:]] = true } }
def rn_prepass_one(s: Node, st: RnSt) -> RnSt {
    if (s.k == K.decl) {
        let decl = s as Decl;
        rn_prepass_decl(decl, st)
    } else if (s.k == K.typedef) {
        // aliases hoist like defs: every annotation in the block sees them.
        // A module's are its own: `m.T`, the names of its aliases in T
        // qualified the same way (rn_qual_type).
        let td = s as TypeDef;
        if (td.name.starts_with("$bound") || td.name.starts_with("$optbound")) { return st }
        if td.typ.k == K.tdistinct { rn_has_nominals = true; rn_note_case(td.name) }
        rn_aliases += { line: s.line, local: len(st.scopes) > 2, resolved: { k: K.tnone } };
        let m = "";
        if (len(rn_mods) > 0) { m = rn_stmt_mod(s); };
        let typ = if (m == "" && !import_advanced) { td.typ } else { rn_qual_type(td.typ, m, s.line) };
        st.tys += { name: import_qualified(m, td.name), opt: false, typ: typ };
        st
    } else {
        st
    }
};

def rn_prepass_decl(s: Decl, st: RnSt) -> RnSt {
    // decl shapes only (named def vs let-bound func): one `s.v.k` read in
    // this body (see parse_type_arrow note — two reads in one body merge).
    if (s.kind == "def") {
        let r = rn_bind(st, s.name, s.nline, s.ncol);
        rn_note_defaults(r.st, r.uniq, s.v as Func)
    } else if (s.v.k == K.func) {
        let r = rn_bind(st, s.name, s.nline, s.ncol);
        rn_note_defaults(r.st, r.uniq, s.v as Func)
    } else {
        st
    }
};

// Keep source names, not the unique names that rn_func gives the body.
let rn_no_defaults: [Node] = [];
def rn_note_defaults(st: RnSt, uniq: str, func: Func) -> RnSt {
    let vals = rn_no_defaults;
    if (func.defs.some((d) => d.k != K.void)) { vals = func.defs; };
    argbind.arg_register({ name: uniq, params: func.params, vals: vals });
    st
};

// ── type aliases ─────────────────────────────────────────────────────────
let rn_tref_ids: [long] = [];
let rn_tref_nodes: [TRef] = [];
let rn_reach_memo: [long] = [];
let rn_reach_n = -1;

// t with each name of an alias module m declares at its top level
// written `m.T` (a module's alias is registered under that name).
def rn_qual_type(t: Type, m: str, line: long) -> Type {
    if (t.k == K.tname) {
        let name = t as TName;
        if (import_advanced) {
            let target = import_binding(line, name.name);
            if (target != "") { return { k: K.tname, name: target }; };
        };
        let qualified = m + "." + name.name;
        if (qualified in rn_mod_types) {
            let result: Type = { k: K.tname, name: qualified };
            result
        } else { t }
    } else if (t.k == K.tref || t.k == K.tinfer) { t }
    else { type_map_children(t, (child: Type) => rn_qual_type(child, m, line)) }
};

def rn_type(st: RnSt, t: Type) -> Type {
    rn_type_go(st, t, 0)
};

def rn_types(st: RnSt, ts: [Type]) -> [Type] {
    let out: [Type] = [];
    foreach (t in ts) { out += rn_type(st, t); };
    out
};

def rn_type_go(st: RnSt, t: Type, depth: long) -> Type {
    if (t.k == K.treadonly) { return types.read_view(rn_type_go(st, (t as TOf).of, depth)); };
    if (t.k == K.tdistinct) { return types.fresh_shape(rn_type_go(st, (t as TOf).of, depth)); };
    if (t.k == K.tname) {
        let name = t as TName;
        if (name.name == "json.Val") { rn_json_used = true; };
        return rn_type_name(st, name.name, t, depth);
    };
    if (t.k == K.tref || t.k == K.tinfer) { return t; };
    let mapped = type_map_children(t, (child: Type) => rn_type_go(st, child, depth));
    if mapped.k == K.trec {
        let fs = (mapped as TRec).fields;
        if len(fs) == 1 && fs[0].name == "$resultValue" {
            if fs[0].typ.k == K.tvoid { return types.void_ok() }
            fs[0].name = "value";
        }
    }
    if rn_has_parents(mapped) { return rn_merge_parents(st, (mapped as TRec).fields, rn_line, [], []) }
    if (mapped.k == K.tunion) {
        let list = mapped as TList;
        let result: Type = { k: K.tunion, ts: rn_union_flat(list.ts) };
        result
    } else { mapped }
};

def rn_type_name(st: RnSt, name: str, t: Type, depth: long) -> Type {
    // a type the JSON codec names
    if (name.starts_with("#t")) { return codecs.codec_type(name); };
    let found = if (depth == 0) { rn_alias_index(st, name) } else { rn_canonical_index(st, name) };
    // (depth only guards against a bug: a recursive alias is a tref, never
    // spelled out inside itself)
    if (found < 0 || depth > 64) {
        t
    } else if (found < rn_seeds) {
        // Package signatures have already been expanded, including the
        // identities of nested types (fields, element types and returns).
        st.tys[found].typ
    } else {
        let slot = rn_aliases[found - rn_seeds];
        if (slot.resolved.k != K.tnone) { return slot.resolved; };
        let e = st.tys[found];
        let previous = rn_line;
        rn_line = slot.line;
        let resolved = if (rn_reaches_any(st, found)) { rn_tref(st, found, e.name) }
            else { rn_type_go(st, e.typ, depth + 1) };
        rn_line = previous;
        slot.resolved = resolved;
        // `type A = B` is transparent. A newly written shape, including
        // an array or a scalar representation, declares its own identity.
        if (e.typ.k != K.tname && e.typ.k != K.treadonly && types.unfold(resolved).k != K.tnone) {
            let key = e.name;
            if (rn_unit != "" && !key.starts_with(rn_unit + ".")) { key = rn_unit + "." + key; };
            if (slot.local) { key += "$" + found as str; };
            if (e.typ.k == K.tdistinct) { key = "!" + key; };
            types.note_identity(resolved, key, slot.line);
        };
        resolved
    }
};

// rn_reaches(st, id, false), remembered (rn_reach_memo).
def rn_reaches_any(st: RnSt, id: long) -> bool {
    let n = len(st.tys);
    if (n != rn_reach_n) {
        let fresh: [long] = [];
        for i in 0..n { fresh += 0; };
        rn_reach_memo = fresh;
        rn_reach_n = n;
    };
    if (rn_reach_memo[id] == 0) {
        if (rn_reaches(st, id, false)) { rn_reach_memo[id] = 2; } else { rn_reach_memo[id] = 1; };
    };
    rn_reach_memo[id] == 2
};

// The index in st.tys of the alias `name` stands for (the last declared:
// -1 for none). In a module's code (rn_mod) a bare name is the module's
// own alias first.
def rn_alias_index(st: RnSt, name: str) -> long {
    if name.starts_with("#std#") { return rn_alias_index_go(st, name[5:]) }
    if (name.starts_with("#json.") || name == "#reflect.Type") { return rn_alias_index_go(st, name[1:]); };
    if (import_advanced && rn_line > 0) {
        let mapped = import_binding(rn_line, name);
        if (mapped != "") {
            if (mapped == "json.Val") { rn_json_used = true; };
            return rn_alias_index_go(st, mapped);
        };
        let dot = index_of(name, ".");
        if (dot > 0 && import_hidden(rn_line, name[:dot]) && !name.contains("$")) { return -1; };
    };
    rn_canonical_index(st, name)
};

// Alias definitions have already had their imports resolved at their
// declaration site. Never re-interpret those names in the caller's scope.
def rn_canonical_index(st: RnSt, name: str) -> long {
    if name.starts_with("#std#") { return rn_alias_index_go(st, name[5:]) }
    if (rn_mod != "") {
        let own = rn_alias_index_go(st, rn_mod + "." + name);
        if (own >= 0) { return own; };
    };
    rn_alias_index_go(st, name)
};

def rn_alias_index_go(st: RnSt, name: str) -> long {
    let tys = st.tys;
    let i = len(tys) - 1;
    let found = -1;
    while (i >= 0) {
        if (tys[i].name == name) { found = i; i = -1; };
        i = i - 1;
    };
    // `C.Red` after `type C = Color;`
    let dot = found < 0 ? last_index_of(name, ".") : -1;
    if dot > 0 {
        let at = self(st, name[:dot]);
        if at >= 0 {
            let t = tys[at].typ;
            let of = t.k == K.tname ? (t as TName).name : types.enum_name(t);
            if of != "" && of != name[:dot] { return self(st, of + name[dot:]) }
        }
    }
    found
};

// The tref of recursive alias `id`: made, and the alias spelled out into
// it, the first time it is met.
def rn_tref(st: RnSt, id: long, name: str) -> Type {
    let at = -1;
    let i = 0;
    while (at < 0 && i < len(rn_tref_ids)) {
        if (rn_tref_ids[i] == id) { at = i; }
        i++;
    };
    if (at >= 0) {
        rn_tref_nodes[at]
    } else {
        let tref: TRef = { k: K.tref, name: name, tmp: name + "$" + id as str, to: { k: K.tnone } };
        rn_tref_ids += id;
        rn_tref_nodes += tref;
        if (rn_reaches(st, id, true)) {
            tref.to = { k: K.tunk };
        } else {
            let e: Field = st.tys[id];
            tref.to = rn_type_go(st, e.typ, 1);
        };
        tref
    }
};

// Alias `id` refers to itself, through other aliases or not -- anywhere
// in it, or (`bare`) outside every record field and function type.
def rn_reaches(st: RnSt, id: long, bare: bool) -> bool {
    let seen: [long] = [];
    rn_reaches_go(st, st.tys[id].typ, id, seen, bare)
};

def rn_reaches_go(st: RnSt, t: Type, id: long, seen: [long], bare: bool) -> bool {
    let k: long = t.k;
    if (k == K.tname) {
        let name = t as TName;
        let j = rn_canonical_index(st, name.name);
        if (j < 0 || j in seen) { false }
        else if (j == id) { true }
        else {
            seen += j;
            rn_reaches_go(st, st.tys[j].typ, id, seen, bare)
        }
    }
    // Containers guard recursive aliases; only unions and parameter lists
    // can carry an unguarded cycle. Already-resolved references are leaves.
    else if (k == K.tref || k == K.tinfer) { false }
    else if (bare && k != K.tparams && k != K.tunion) { false }
    else { type_any_child(t, (child: Type) => rn_reaches_go(st, child, id, seen, bare)) }
};

def rn_union_flat(ts: [Type]) -> [Type] {
    let out: [Type] = [];
    ts.foreach((t) => {
        let tk: long = t.k;
        if (tk == K.tunion) {
            let list = t as TList;
            let inner: [Type] = list.ts;
            out += inner;
        } else {
            out += t;
        };
    });
    out
};

def rn_drop_typedefs(stmts: [Node], st: RnSt) -> [Node] {
    let out: [Node] = [];
    let excluded: [str] = [];
    stmts.foreach((s) => {
        let sk: long = s.k;
        if (sk == K.typedef) {
            // Dropped -- unless its type names something undefined.
            let td = s as TypeDef;
            let mod0 = rn_mod;
            let line0 = rn_line;
            if (len(rn_mods) > 0) { rn_mod = rn_stmt_mod(s); };
            rn_line = s.line;
            let te = rn_typedef_err(td, st);
            rn_line = line0;
            rn_mod = mod0;
            if te.k == K.err {
                if td.name.starts_with("$optbound") {
                    excluded += import_qualified(rn_stmt_mod(s), td.name[9:index_of(td.name, ":")])
                } else if td.name.starts_with("$bound") && td.name.contains("$candidate") {
                    excluded += import_qualified(rn_stmt_mod(s), td.name[6:index_of(td.name, ":")])
                } else { out += te }
            }
        } else if len(excluded) == 0 || s.k != K.decl || !((s as Decl).name in excluded) { out += s; };
    });
    out
};

def rn_constraint(st: RnSt, td: TypeDef) -> Node {
    let pair = td.typ as TFunc;
    let bound = types.tstr(pair.ret);
    let got = types.unfold(rn_type(st, pair.args[0]));
    let ok = false;
    if bound in ["Ordered", "Number", "Integer"] {
        ok = (types.is_num_kind(got) && (bound != "Integer" || (got.k != K.tfloat && got.k != K.tf32)))
            || (bound == "Ordered" && got.k == K.tstr)
    } else {
        let unknown = rn_unknown_type(st, pair.ret);
        if unknown != "" { return rn_unknown_err(unknown, td.line, td.col) }
        let need = types.unfold(rn_type(st, pair.ret));
        ok = types.teq(got, need);
        if need.k == K.trec && got.k == K.trec {
            let fields = (got as TRec).fields;
            ok = (need as TRec).fields.all(f =>
                (f.opt && !fields.some(g => g.name == f.name)) ||
                fields.some(g => f.name == g.name && (types.teq(f.typ, g.typ) || (f.opt && types.opt_wraps(g.typ, f.typ)))))
        }
    }
    if ok { return { eid: 0, k: K.void, line: td.line, col: td.col } }
    let param = td.name[index_of(td.name, ":") + 1:];
    { eid: 0, k: K.err, msg: "type " + types.tstr(got) + " does not satisfy constraint '" + bound
        + "' for '" + param + "'", line: td.line, col: td.col }
}

def rn_typedef_err(s: TypeDef, st: RnSt) -> Node {
    if s.name.starts_with("$optbound") || s.name.starts_with("$bound") { return rn_constraint(st, s) }
    let name: str = s.name;
    let id = rn_alias_index(st, name);
    if (id >= 0 && rn_reaches(st, id, true)) {
        let err: Err = { eid: 0, k: K.err, msg: "type '" + name + "' refers to itself outside any record field, function type, array, option, map or pointer", line: s.line, col: s.col };
        let node: Node = err;
        node
    } else {
        let un = rn_unknown_type(st, s.typ);
        if (un != "") { return rn_unknown_err(un, s.line, s.col); };
        if s.typ.k == K.tdistinct && (s.typ as TOf).of.k == K.trec {
            // The enum cases its fields default to.
            for f in ((s.typ as TOf).of as TRec).fields {
                let init = f.init ?? "";
                if init[:1] == "e" && types.enum_case(rn_type(st, f.typ), init[1:]).k == K.tnone {
                    return { eid: 0, k: K.err, msg: "default value of field '" + f.name + "': " + types.tstr(rn_type(st, f.typ)) + " has no case '" + init[1:] + "'" + types.case_list(rn_type(st, f.typ)), line: s.line, col: s.col }
                }
            }
        }
        let bare: Bare = { eid: 0, k: K.void, line: s.line, col: s.col };
        let node: Node = bare;
        node
    }
};

// ── unknown type names ───────────────────────────────────────────────────

def rn_unknown_err(name: str, line: long, col: long) -> Node {
    if (name.starts_with("equivalent union members") || name.starts_with("module does not export") || name.starts_with("void record field") || name.starts_with("invalid value record:")) {
        return { eid: 0, k: K.err, msg: name, line: line, col: col };
    };
    { eid: 0, k: K.err, msg: "unknown type '" + name + "'", line: line, col: col }
};

// The first unknown name in annotation t ("" when every name resolves).
def rn_unknown_type(st: RnSt, t: Type) -> str {
    if (t.k == K.tname) { let name = t as TName; return rn_alias_known(st, name.name); };
    if (t.k == K.tref || t.k == K.tinfer) { return ""; };
    if t.k == K.trec {
        for f in (t as TRec).fields {
            if f.name != "$resultValue" && (f.typ.k == K.tvoid || f.typ.k == K.tname && rn_type(st, f.typ).k == K.tvoid) {
                return "void record field '" + f.name + "' has no representation"
            }
        }
    }
    if (t.k == K.tunion) {
        let resolved = rn_type_go(st, t, 0);
        let parts = types.union_parts(resolved);
        for i in 0..len(parts) {
            for j in 0..i {
                if (types.teq(parts[i], parts[j])) {
                    let message = "equivalent union members " + (j + 1) as str + " and " + (i + 1) as str + " (" + types.tstr(parts[i]) + ")";
                    let decls = (t as TList).ts;
                    if (len(decls) == len(parts)) {
                        for n in [j, i] {
                            if (decls[n].k != K.tname) { continue; };
                            let nm = (decls[n] as TName).name;
                            let ix = rn_alias_index(st, nm);
                            if (ix >= rn_seeds) { message += "\n  " + nm + " declared at " + import_location(rn_aliases[ix - rn_seeds].line); };
                        };
                    };
                    return message;
                };
            };
        };
    };
    let unknown = "";
    if (type_any_child(t, (child: Type) => {
        unknown = rn_unknown_type(st, child);
        unknown != ""
    })) { return unknown }
    if types.is_value_record(t) {
        let bad = types.pack_bad(rn_type(st, t));
        if bad != "" { return "invalid value record: " + bad }
    }
    ""
};

// "" when `name` is an alias in scope, else the name itself.
def rn_alias_known(st: RnSt, name: str) -> str {
    if (name.starts_with("#t")) { return ""; };
    let ix = rn_alias_index(st, name);
    if (ix < 0) { return name; };
    // Built-in specializations have no declaring module. Their source
    // location is the first use, not a visibility boundary.
    if ix < rn_seeds || name.starts_with("Ok$std") || name.starts_with("Err$std") || name.starts_with("Result$std") { return ""; }
    private_member(import_file(rn_aliases[ix - rn_seeds].line), st.tys[ix].name, rn_line)
};

def rn_unknown_list(st: RnSt, ts: [Type]) -> str {
    let out = "";
    foreach (t in ts) {
        if (out == "") { out = rn_unknown_type(st, t); }
    };
    out
};

// Preserve the existing last-definition warning for an identical
// redeclaration. Distinct signatures remain visible as overloads.
def rn_overload(stmts: [Node], names: [str], i: long) -> bool {
    let d = stmts[i] as Decl;
    if d.kind != "def" || parser.method_key(d.name) != "" { return false }
    let f = d.v as Func;
    for j in i + 1..len(stmts) {
        if names[j] != d.name { continue }
        let other = stmts[j] as Decl;
        if other.kind != "def" { return false }
        let g = other.v as Func;
        if len(f.ptypes) != len(g.ptypes) || types.tstr(f.ret) != types.tstr(g.ret) { continue }
        if f.ptypes.all((t, k) => types.tstr(t) == types.tstr(g.ptypes[k])) { return false }
    }
    true
}

def rn_shadow_dups(stmts: [Node]) -> [Node] {
    let names: [str] = [];
    let ndefs = 0;
    foreach (s in stmts) {
        let nm = rn_decl_name(s);
        names += nm;
        if (nm != "") { ndefs++; }
    };
    if (ndefs < 2) {
        stmts
    } else {
        let later = rn_later(names);
        let out: [Node] = [];
        stmts.foreach((e, i) => {
            if (later[i]) {
                let decl = e as Decl;
                let suffix = rn_overload(stmts, names, i) ? "$over" : "$shadow";
                out += rn_rebuild_decl(decl, names[i] + suffix + i as str);
            } else { out += e; };
        });
        out
    }
};

// later[i]: whether names[i] (a def's name, "" for none) is bound again
// by a later statement. One pass from the back over an open-addressing
// set of the names seen (comparing each def with every later statement
// was 3% of a self-compile).
def rn_later(names: [str]) -> [bool] {
    let n = len(names);
    let size = 16;
    while (size < 2 * n) { size *= 2; };
    let slots: [str] = [];
    let k = 0;
    while (k < size) { slots += ""; k++; };
    let out: [bool] = [];
    k = 0;
    while (k < n) { out += false; k++; };
    let i = n - 1;
    while (i >= 0) {
        let nm = names[i];
        if (nm != "") {
            let h = rn_hash(nm) & (size - 1);
            while (true) {
                let e = slots[h];
                if (e == "") { slots[h] = nm; break; }
                else if (e == nm) { out[i] = true; break; }
                else { h = (h + 1) & (size - 1); };
            };
        };
        i = i - 1;
    };
    out
};

// A 24-bit hash of s (rn_later's slots).
def rn_hash(s: str) -> long {
    let h = 0;
    for i in 0..len(s) {
        h = (h * 33 + s[i]) & 16777215;
    };
    h
};

// The name a statement binds as a hoisted def, or "" when it binds none.
def rn_decl_name(s: Node) -> str {
    if (s.k == K.decl) {
        let decl = s as Decl;
        rn_decl_name_go(decl)
    } else {
        ""
    }
};

def rn_decl_name_go(s: Decl) -> str {
    // NOTE: one `s.v.k` read per body (see rn_prepass_decl note).
    if (s.kind == "def") {
        s.name
    } else if (s.v.k == K.func) {
        s.name
    } else {
        ""
    }
};

def rn_rebuild_decl(s: Decl, newname: str) -> Decl {
    // NOTE: one literal per arm would merge two key sets through the same
    // `if` (see parse_type_arrow note) — dispatch to single-call arms so
    // each shape unifies against the {k}-hole return type instead.
    if (s.kind == "def") {
        rn_rebuild_def(s, newname)
    } else {
        rn_rebuild_let(s, newname)
    }
};

def rn_rebuild_def(s: Decl, newname: str) -> Decl {
    { eid: 0, k: K.decl, kind: "def", name: newname, typ: s.typ, v: s.v, line: s.line, col: s.col, nline: s.nline, ncol: s.ncol }
};

def rn_rebuild_let(s: Decl, newname: str) -> Decl {
    { eid: 0, k: K.decl, kind: s.kind, name: newname, typ: s.typ, v: s.v, line: s.line, col: s.col, nline: s.nline, ncol: s.ncol }
};

def rn_block(stmts: [Node], st: RnSt) -> RnStmts {
    stmts = rn_shadow_dups(stmts);
    st = rn_push(st);
    st = rn_prepass(stmts, st);
    let r = rn_list(rn_drop_typedefs(stmts, st), st);
    st = rn_pop(r.st);
    { st: st, stmts: r.nodes }
};

// The renamer's walk counts its depth (tags.y MAX_NEST) like the parser's:
// a `+` chain parses in a loop but renames recursively, so a chain of a few
// thousand terms would run the stack out here even with the parser's guard.
def rn_node(node: Node, st: RnSt) -> RnRes {
    nest++;
    if (nest > MAX_NEST) { too_deep("an expression", node.line, node.col); };
    if (len(rn_json.shapes) > 0 && (node.k == K.dot || node.k == K.index)) {
        let site = rn_json_site(node);
        if (site >= 0) {
            let args: [Node] = [];
            if (node.k == K.dot) {
                let dot = node as Dot;
                args += dot.obj;
                args += { eid: 0, k: K.str, v: dot.key, line: node.line, col: node.col };
            } else {
                let ix = node as Index;
                args += ix.arr;
                args += ix.idx;
            };
            let name = if (rn_json.shapes[site].k == K.tstr) { "json.field" } else { "json.index" };
            let callee: Node = { eid: 0, k: K.id, v: name, line: node.line, col: node.col };
            node = { eid: 0, k: K.call, callee: callee, args: args, names: [], order: [], line: node.line, col: node.col };
        };
    };
    let r = rn_node_go(node, st);
    nest--;
    r
};

// Type tests, pattern bindings and explicit conversions resolve their target
// in the same scope as the operand.
def rn_typed_e(node: Narrow, st: RnSt) -> RnRes {
    let e = rn_node(node.e, st);
    let un = "";
    if node.k == K.rectest || node.k == K.narrow {
        un = rn_pattern_type(e.st, node.typ);
        let constant = un == "" || node.k == K.narrow ? "" : rn_pattern_const(st, un);
        if constant != "" {
            let r = rn_id(st, constant, node.line, node.col, node.line, node.col);
            if r.node.k == K.id && (r.node as Leaf).v in rn_lets { return { st: e.st, node: { eid: 0, k: K.err, msg: "'" + un + "' is a variable, not a constant; write '(" + un + ")' to compare with it", line: node.line, col: node.col } } }
            return { st: r.st, node: { eid: 0, k: K.bin, op: "==", l: e.node, r: r.node, line: node.line, col: node.col } }
        }
    } else { un = rn_unknown_type(e.st, node.typ) }
    if (un == "") {
        let narrowed: Narrow = { eid: 0, k: node.k, e: e.node, typ: rn_type(e.st, node.typ), line: node.line, col: node.col };
        let result: Node = narrowed;
        { st: e.st, node: result }
    } else {
        let bad = rn_unknown_err(un, node.line, node.col);
        if node.k == K.rectest && (bad as Err).msg.starts_with("unknown type") { (bad as Err).msg = "no type, enum case or constant is named '" + un + "' ('_' matches anything)" }
        { st: e.st, node: bad }
    }
};

// The first name in a pattern's type that is unknown. A case may go without its
// enum: types.y finds it in what the pattern is tested against.
def rn_pattern_type(st: RnSt, t: Type) -> str {
    if t.k == K.tunion { for m in (t as TList).ts { let un = self(st, m); if un != "" { return un } } return "" }
    let un = rn_unknown_type(st, t);
    un != "" && t.k == K.tname && un == (t as TName).name && un in rn_cases ? "" : un
}

// The value a pattern `LIMIT` or `limits.MAX` names, or "".
def rn_pattern_const(st: RnSt, name: str) -> str {
    let dot = index_of(name, ".");
    if dot < 0 { return rn_lookup(st, name) != "" ? name : "" }
    rn_qualified(st, { eid: 0, k: K.id, v: name[:dot], line: rn_line, col: 0 }, name[dot + 1:])
}

def rn_matchend(node: Wrap, st: RnSt) -> RnRes {
    let e = rn_node(node.e, st);
    { st: e.st, node: { ...node, e: e.node } }
};

def rn_call(node: Call, st: RnSt) -> RnRes {
    if (rn_has_nominals && len(node.args) == 1) {
        let name = "";
        if (node.callee.k == K.id) { name = (node.callee as Leaf).v; }
        else if (node.callee.k == K.dot) {
            let dot = node.callee as Dot;
            name = rn_qualified(st, dot.obj, dot.key);
        };
        if (name != "") {
            let ix = rn_alias_index(st, name);
            if (ix >= 0 && (st.tys[ix].typ.k == K.tdistinct || (ix < rn_seeds && types.nominal(st.tys[ix].typ) != ""))) {
                return rn_typed_e({ eid: 0, k: K.cast, typ: { k: K.tname, name: name }, e: node.args[0], line: node.line, col: node.col }, st);
            };
        };
    };
    if (node.callee.k == K.id) {
        let id = node.callee as Leaf;
        if (id.v.starts_with("#new#")) {
            let raw = id.v[5:];
            let nt: Type = { k: K.tname, name: raw };
            let un = rn_unknown_type(st, nt);
            if (un != "") { return { st: st, node: rn_unknown_err(un, node.line, node.col) }; };
            let rt = rn_type(st, nt);
            let rname = rt.k == K.tname ? (rt as TName).name : types.type_identity(rt);
            if (rname == "") { rname = raw; };
            if (rname.starts_with("~")) { rname = rname[1:]; };
            let rargs = rn_list(node.args, st);
            let cname: Node = { ...id, v: "#new#" + rname };
            return { st: rargs.st, node: { ...node, callee: cname, args: rargs.nodes } };
        };
        if (id.v == "#json.encode" || id.v == "#json.decode") {
            let arg = node.args[0] as Narrow;
            let un = rn_unknown_type(st, arg.typ);
            if (un != "") { return { st: st, node: rn_unknown_err(un, node.line, node.col) }; };
            let expanded = codecs.codec_call(rn_type(st, arg.typ), arg.e, id.v == "#json.decode", node.line, node.col);
            return rn_node(expanded, st);
        };
    };
    let c = rn_node(node.callee, st);
    if (c.node.k == K.id && len(node.args) == 1) {
        let id = c.node as Leaf;
        if (id.v in ["json.encode", "json.stringify", "json.checked_stringify"]) {
            let site = rn_json_site(node);
            if (site >= 0) {
                let shape = rn_json.shapes[site];
                let value = node.args[0];
                if (!types.teq(shape, rn_json.value)) {
                    value = codecs.codec_call(shape, value, false, node.line, node.col);
                };
                let arg = rn_node(value, c.st);
                if (id.v == "json.encode") { return arg; };
                return { st: arg.st, node: { eid: 0, k: K.call, callee: c.node, args: [arg.node], names: [], order: [], line: node.line, col: node.col } };
            };
        };
    };
    let a = rn_list(node.args, c.st);
    let cn = c.node;
    let call: Call = {...node, callee: cn, args: a.nodes};
    if rn_want_defs && len(call.names) > 0 {
        let target = "";
        let line = 0;
        let col = 0;
        if cn.k == K.id {
            let id = cn as Leaf;
            target = if id.v == "self" { rn_enclosing } else { id.v }
        } else if cn.k == K.dot {
            let dot = cn as Dot;
            line = dot.nline;
            col = dot.ncol
        }
        let n = 0;
        for label in call.names {
            if label != "" && n < len(call.order) {
                rn_labels += { target: target, dot_line: line, dot_col: col, label: label, site: call.order[n] };
                n++
            }
        }
    }
    if (cn.k == K.id) {
        let id = cn as Leaf;
        if (id.v == "self") {
            return { st: a.st, node: argbind.bind_parameters(call, rn_self_params, rn_self_defs) };
        };
        if argbind.overloaded(id.v) { return { st: a.st, node: call } }
        return { st: a.st, node: argbind.bind_call(call, id.v) };
    };
    // A method's signature is known only once the receiver has a type.
    if (cn.k == K.dot || len(call.names) == 0) { return { st: a.st, node: call }; };
    if (node.callee.k == K.func) {
        let f = node.callee as Func;
        return { st: a.st, node: argbind.bind_parameters(call, f.params, rn_defaults(st, f.defs)) };
    };
    { st: a.st, node: argbind.bind_call(call, "") }
};

def rn_if(node: If, st: RnSt) -> RnRes {
    let c = rn_node(node.cond, st);
    let t = rn_node(node.then, c.st);
    let e: RnRes = {st: t.st, node: node.els};
    if (node.has_else) { e = rn_node(node.els, t.st); };
    {st: e.st, node: {eid: 0, k: K.kw_if, cond: c.node, then: t.node, els: e.node, has_else: node.has_else, line: node.line, col: node.col}}
};

def rn_trycatch(node: TryCatch, st: RnSt) -> RnRes {
    let b = rn_node(node.body, st);
    let bd = rn_bind(rn_push(b.st), node.name, node.line, node.col);
    let h = rn_node(node.handler, bd.st);
    { st: rn_pop(h.st), node: { eid: 0, k: K.trycatch, body: b.node, handler: h.node, name: bd.uniq, block: node.block, binding: node.binding, line: node.line, col: node.col } }
};

def rn_blocknode(node: Block, st: RnSt) -> RnRes {
    let b = rn_block(node.stmts, st);
    { st: b.st, node: { eid: 0, k: K.block, stmts: b.stmts, line: node.line, col: node.col } }
};

def rn_assign(node: Assign, st: RnSt) -> RnRes {
    let value = rn_node(node.v, st);
    let name = rn_reference(value.st, node.name, node.line);
    if rn_want_defs { rn_site(name, node.line, node.col, false) }
    if (name == "") { name = node.name; };
    let problem = rn_private(name, node.line);
    if (problem != "") { return {st: value.st, node: {eid: 0, k: K.err, msg: problem, line: node.line, col: node.col}}; };
    {st: value.st, node: {eid: 0, k: K.assign, name: name, v: value.node, line: node.line, col: node.col}}
};

// A module reference is qualified before its object is renamed.

// `Color.names`: the case names, in order. `Color.cases`: the cases, when each
// can be written without fields. A case of the same name comes first.
def rn_enum_help(name: str, t: Type, node: Dot) -> Node {
    let line = node.line;
    let col = node.col;
    let elems: [Node] = [];
    if !(node.key in ["names", "cases"]) { return { eid: 0, k: K.void, line, col } }
    for c in types.union_parts(types.unfold(t)) {
        if node.key == "names" { elems += { eid: 0, k: K.str, v: types.case_name(c), line, col }; continue }
        let need = types.case_needs(c);
        if need != "" { return { eid: 0, k: K.err, msg: types.tstr(c) + " needs its field '" + need + "', so " + types.tstr(t) + " has no list of its cases", line, col } }
        elems += types.bare_case({ k: K.tname, name }, { k: K.tname, name: name + "." + types.case_name(c) }, line, col)
    }
    { eid: 0, k: K.array, elems, line, col }
}

// `Color.Red`, `shapes.Color.Red`: the case, with the fields that have defaults.
// A void node when the name is something else's.
def rn_case(st: RnSt, node: Dot) -> Node {
    let nothing: Node = { eid: 0, k: K.void, line: 0, col: 0 };
    let first = node.obj;
    let name = "";
    if first.k == K.dot { name = "." + (first as Dot).key; first = (first as Dot).obj }
    if first.k != K.id { return nothing }
    let head = (first as Leaf).v;
    name = head + name;
    if rn_lookup(st, head) != "" { return nothing }
    let parent = rn_alias_index(st, name);
    if parent < 0 { return nothing }
    let typ: Type = { k: K.tname, name: name + "." + node.key };
    if !(node.key in rn_cases) || rn_alias_index(st, name + "." + node.key) < 0 {
        let of = rn_type(st, { k: K.tname, name });
        if types.enum_name(of) == "" { return nothing }
        let help = rn_enum_help(name, of, node);
        if help.k != K.void { return help }
        return { eid: 0, k: K.err, msg: "enum " + name + " has no case '" + node.key + "'" + types.case_list(of), line: node.line, col: node.col }
    }
    let made: Node = { eid: 0, k: K.cast, typ, e: { eid: 0, k: K.rec, keys: [], vals: [], line: node.line, col: node.col }, line: node.line, col: node.col };
    { eid: 0, k: K.cast, typ: { k: K.tname, name }, e: made, line: node.line, col: node.col }
}
def rn_dot(node: Dot, st: RnSt) -> RnRes {
    if (node.obj.k == K.id && (node.obj as Leaf).v == "target" && (node.key == "arch" || node.key == "os")
        && rn_lookup(st, "target") == "") {
        let value = if (node.key == "arch") { target_arch() } else { target_os() };
        return { st: st, node: { eid: 0, k: K.str, v: value, line: node.line, col: node.col } };
    };
    if rn_has_nominals {
        let made = rn_case(st, node);
        if made.k != K.void { return rn_node(made, st) }
    }
    if (node.obj.k == K.id) {
        let id = node.obj as Leaf;
        let m: str = id.v;
        if (!rn_shadows_import(st, m, id.line)) {
            let fts = rn_flat_targets(id.line, m);
            if (len(fts) > 0) {
                let u = "";
                let problem = "";
                foreach (ft in fts) {
                    u = rn_flat_lookup(ft, node.key);
                    if (u != "") { break; };
                    if (problem == "") { problem = private_member(rn_owner(ft), node.key, node.line); };
                };
                if (u != "") {
                    if (rn_want_defs) {
                        if (node.nline > 0) { rn_site(u, node.nline, node.ncol, false); }
                        else { rn_site(u, node.line, node.col, false); };
                    };
                    problem = rn_private(u, node.line);
                    if (problem != "") { return { st: st, node: { eid: 0, k: K.err, msg: problem, line: node.line, col: node.col } }; };
                    return { st: st, node: { eid: 0, k: K.id, v: u, line: node.line, col: node.col } };
                };
                if (problem != "") { return { st: st, node: { eid: 0, k: K.err, msg: problem, line: node.line, col: node.col } }; };
                return { st: st, node: { eid: 0, k: K.id, v: m + "." + node.key, line: node.line, col: node.col } };
            };
        };
    };
    let q = rn_qualified(st, node.obj, node.key);
    if (q != "") {
        if (q.starts_with("json.") && q != "json.escape") { rn_json_used = true; };
        rn_id(st, q, node.line, node.col, node.nline, node.ncol)
    } else {
        let o = rn_node(node.obj, st);
        let dot: Dot = { eid: node.eid, k: K.dot, obj: o.node, key: node.key, line: node.line, col: node.col, nline: node.nline, ncol: node.ncol };
        let out: Node = dot;
        { st: o.st, node: out }
    }
};

// Local bindings and globals declared in the same file shadow imports.
// Globals introduced by another file's legacy path splice do not.
def rn_shadows_import(st: RnSt, name: str, line: long) -> bool {
    if (rn_lookup_to(st, name, 2) != "") { return true; };
    let top = rn_lookup(st, name);
    top != "" && parser.nameix_get(rn_top_files, top) == rn_source_file(line)
};

def rn_qualified(st: RnSt, obj: Node, key: str, read: bool = true) -> str {
    if (obj.k == K.id) {
        let id = obj as Leaf;
        let m: str = id.v;
        if (m == "#json") { return "json." + key; };
        if m.starts_with("#std#") { return m[5:] + "." + key }
        if (import_advanced) {
            let target = import_binding(id.line, m + "." + key);
            if (target != "" && (read || !(m in rn_flat_imports))) {
                if (!rn_shadows_import(st, m, id.line)) { return target; };
                return "";
            };
            if (import_hidden(id.line, m)) { return ""; };
        };
        if (read && m in rn_flat_imports) {
            if (!rn_shadows_import(st, m, id.line)) { return key; };
        } else if (m in rn_package_imports || m in rn_mods) {
            if (!rn_shadows_import(st, m, id.line)) { return m + "." + key; };
        };
    };
    ""
};

def rn_dotassign(node: DotAssign, st: RnSt) -> RnRes {
    let q = rn_qualified(st, node.obj, node.key, false);
    if (q != "") {
        return rn_assign({eid: 0, k: K.assign, name: q, v: node.v, line: node.line, col: node.col}, st);
    } else {
        let obj = rn_node(node.obj, st);
        let value = rn_node(node.v, obj.st);
        return {st: value.st, node: {eid: 0, k: K.dotassign, obj: obj.node, key: node.key, v: value.node, line: node.line, col: node.col, nline: node.nline, ncol: node.ncol}};
    }
};

// Loop bindings enter scope after the iterable or bounds have been renamed.
def rn_foreach(node: Foreach, st: RnSt) -> RnRes {
    let iter = rn_node(node.iter, st);
    let binding = rn_bind(rn_push(iter.st), node.name, node.line, node.col);
    let other = "";
    if node.other != "" {
        let cut = index_of(node.other, "@");
        let at = unwrap(node.other[cut + 1:] to long);
        let second = rn_bind(binding.st, node.other[:cut], at / 65536, at % 65536);
        binding.st = second.st;
        other = second.uniq + node.other[cut:]
    }
    let body = rn_node(node.body, binding.st);
    {st: rn_pop(body.st), node: {eid: 0, k: K.kw_foreach, name: binding.uniq, other, iter: iter.node, body: body.node, line: node.line, col: node.col}}
};

def rn_forrange(node: ForRange, st: RnSt) -> RnRes {
    let lo = rn_node(node.lo, st);
    let hi = rn_node(node.hi, lo.st);
    let binding = rn_bind(rn_push(hi.st), node.name, node.line, node.col);
    let body = rn_node(node.body, binding.st);
    {st: rn_pop(body.st), node: {eid: 0, k: K.forrange, name: binding.uniq, lo: lo.node, hi: hi.node, body: body.node, line: node.line, col: node.col}}
};

// Function names are visible in their own body; value bindings start after
// their initializer. Prebound functions retain the name assigned by rn_prepass.
def rn_decl(node: Decl, st: RnSt) -> RnRes {
    if (len(st.scopes) > 2 && node.kind == "def" && (parser.method_key(node.name) != "" || parser.ctor_key(node.name) != "")) {
        let what = parser.ctor_key(node.name) != "" ? "constructors" : "methods";
        let err: Node = { eid: 0, k: K.err, msg: what + " must be declared at module scope", line: node.nline, col: node.ncol };
        return { st: st, node: err };
    };
    let value: Node = node.v;
    let typ = node.typ;
    let name = "";
    if (node.kind == "native" || node.kind == "def" || value.k == K.func) {
        name = rn_lookup(st, node.name);
        if (name == "") {
            let binding = rn_bind(st, node.name, node.nline, node.ncol);
            name = binding.uniq;
            st = binding.st;
        };
        if (node.kind == "native") {
            let f = value as Func;
            value = {eid: 0, k: K.func, params: f.params, ptypes: rn_types(st, f.ptypes), ret: rn_type(st, f.ret), body: f.body, defs: f.defs, label: f.label, line: f.line, col: f.col, ppos: f.ppos, arrow: f.arrow, eff: f.eff};
        } else {
            if (node.kind == "def") { typ = rn_type(st, typ); };
            let outer = rn_enclosing;
            if rn_want_defs { rn_enclosing = name }
            let renamed = rn_func(value as Func, st);
            if rn_want_defs {
                rn_enclosing = outer;
                let before = value as Func;
                let after = renamed.node as Func;
                for i in 0..len(before.params) {
                    rn_param_ids[name + ":" + before.params[i]] = after.params[i]
                }
            }
            value = renamed.node;
            st = renamed.st;
        };
    } else {
        let renamed = rn_node(value, st);
        let binding = rn_bind(renamed.st, node.name, node.nline, node.ncol);
        st = binding.st;
        name = binding.uniq;
        if node.kind == "let" { rn_lets[name] = true }
        value = renamed.node;
        let unknown = rn_unknown_type(st, typ);
        if (unknown != "") {
            let errors: [Node] = [rn_unknown_err(unknown, node.line, node.col), value];
            value = {eid: 0, k: K.block, stmts: errors, line: node.line, col: node.col};
        };
    };
    if (node.kind != "def") { typ = rn_type(st, typ); };
    {st: st, node: {eid: 0, k: K.decl, kind: node.kind, name: name, typ: typ, v: value, line: node.line, col: node.col, nline: node.nline, ncol: node.ncol}}
};

// Rename a function, preserving parameter positions and binding order.

def rn_func(node: Func, st: RnSt) -> RnRes {
    let defs = rn_defaults(st, node.defs);
    st = rn_push(st);
    let params: [str] = [];
    for i in 0..len(node.params) {
        let pl = node.line;
        let pc = node.col;
        if (i < len(node.ppos) && node.ppos[i] > 0) {
            pl = node.ppos[i] / 65536;
            pc = node.ppos[i] % 65536;
        };
        let b = rn_bind(st, node.params[i], pl, pc);
        params += b.uniq;
        st = b.st;
    };
    let fbody = node.body as Block;
    let outer_params = rn_self_params;
    let outer_defs = rn_self_defs;
    rn_self_params = node.params;
    rn_self_defs = defs;
    let b = rn_block(fbody.stmts, st);
    rn_self_params = outer_params;
    rn_self_defs = outer_defs;
    st = rn_pop(b.st);
    let un = rn_unknown_list(st, node.ptypes);
    if (un == "") { un = rn_unknown_type(st, node.ret); };
    let body: [Node] = [];
    if (un != "") { body += rn_unknown_err(un, node.line, node.col); };
    for d in defs { if d.k == K.err { body += d } }
    body += b.stmts;
    { st: st, node: { eid: 0, k: K.func, params: params, ptypes: rn_types(st, node.ptypes), ret: rn_type(st, node.ret), body: { eid: 0, k: K.block, stmts: body, line: node.line, col: node.col }, line: node.line, col: node.col, defs: [], label: node.label, ppos: node.ppos, arrow: node.arrow, eff: node.eff } }
};

def rename_program(ast: Block) -> Block {
    import_begin(import_empty(), [], [], [], []);
    let none: [Dfl] = [];
    let nofile: [long] = [];
    let nomods: [str] = [];
    rename_program_x(ast, none, nofile, nomods, nomods, nomods)
};

def rn_import_exists(b: ImportBinding, stmts: [Node]) -> bool {
    let key = import_qualified(b.module, b.member);
    if (b.target < 0) {
        let prefix = b.module + ".";
        foreach (sym in rn_ext) {
            if (sym.name == key) { return true; };
            if (sym.name.starts_with(prefix) && parser.method_key(sym.name) == b.member) { return true; };
        };
        foreach (seed in rn_types_seed) { if (seed.name == key) { return true; }; };
        if (key in import_info.templates) { return true; };
    } else {
        let public = import_info.public[b.target];
        let visible = len(public) == 0 || b.member in public;
        foreach (s in stmts) {
            if (import_file(s.line) != b.target) { continue; };
            if (s.k == K.decl) {
                let decl = s as Decl;
                if (visible && decl.name == b.member) { return true; };
                if (visible && parser.method_key(decl.name) == b.member) { return true; };
            } else if (visible && s.k == K.typedef) {
                let td = s as TypeDef;
                if (td.name == b.member) { return true; };
            };
        };
        if (visible && key in import_info.templates) { return true; };
    };
    false
};

def rn_import_errors(stmts: [Node]) -> [Node] {
    let errors: [Node] = [];
    foreach (e in import_info.issues) {
        errors += { eid: 0, k: K.err, msg: e.msg, line: e.line, col: e.col };
    };
    if (!import_advanced) { return errors; };
    foreach (b in import_info.bindings) {
        if (b.member != "" && !rn_import_exists(b, stmts)) {
            errors += { eid: 0, k: K.err, msg: "module does not export '" + b.member + "'", line: b.line, col: b.member_col };
            continue;
        };
        let conflict = false;
        foreach (prev in import_scopes[b.owner]) {
            if (prev.line == b.line && prev.col == b.col) { break; };
            if (prev.local == b.local && (b.alias || b.member != "" || prev.alias || prev.member != ""
                || prev.target != b.target || prev.module != b.module)) {
                conflict = true;
                break;
            };
        };
        if (!conflict && (b.alias || b.member != "")) {
            foreach (s in stmts) {
                if (import_file(s.line) != b.owner) { continue; };
                if (s.k == K.decl) {
                    let decl = s as Decl;
                    if (decl.name == b.local) { conflict = true; break; };
                } else if (s.k == K.typedef) {
                    let td = s as TypeDef;
                    if (td.name == b.local) { conflict = true; break; };
                };
            };
        };
        if (conflict) {
            errors += { eid: 0, k: K.err, msg: "conflicting import '" + b.local + "'", line: b.line, col: b.col };
        };
    };
    errors
};

// Compiler role: the public name-resolution entry. It seeds the alias and
// signature tables, then walks the whole tree with one scope stack.
// Method binding also needs the signatures during type checking.
def rename_program_x(ast: Block, dfl: [Dfl], ofile: [long], fmods: [str], imports: [str], packages: [str]) -> Block {
    let empty: Node = ast;
    rename_indexed(ast, dfl, ofile, fmods, imports, packages, none, _i => empty)
}

def rename_indexed(ast: Block, dfl: [Dfl], ofile: [long], fmods: [str], imports: [str], packages: [str], probe: JsonSites?, load: (long) -> Node, index?: BodyIndex) -> Block {
    let seeds = rn_types_seed;
    rn_json_used = false;
    let errors = rn_import_errors(ast.stmts);
    if (len(errors) > 0) {
        rn_types_seed = [];
        rn_ext = [];
        rn_types_out = [];
        rn_unit = "";
        return {...ast, stmts: errors};
    };
    let limit = 0;
    if probe == none && "json" in packages {
        let raw = facts.assign_eids(ast);
        ast = raw.ast; limit = raw.max_eid
    }
    let result = rn_program_pass(ast, dfl, ofile, fmods, imports, packages, load, index);
    if (rn_json_used && "json" in packages) {
        foreach (seed in seeds) {
            if (seed.name == "json.Val") {
                // A layered build can discover sites during the real check.
                // Only programs requiring codec lowering need a replay.
                if let some(p) = probe { p.value = seed.typ; break }
                rn_json = types.json_infer(result, rn_ext, seed.typ, limit);
                if (len(rn_json.shapes) > 0) {
                    rn_types_seed = seeds;
                    result = rn_program_pass(ast, dfl, ofile, fmods, imports, packages, load, none);
                };
                rn_json = { value: { k: K.tnone }, sites: {}, shapes: [], direct: false };
                break;
            };
        };
    };
    rn_ext = [];
    rn_unit = "";
    result
};

def rn_program_pass(ast: Block, dfl: [Dfl], ofile: [long], fmods: [str], imports: [str], packages: [str], load: (long) -> Node, index: BodyIndex?) -> Block {
    if rn_want_defs { rn_sites = []; rn_labels = []; rn_param_ids = {}; rn_enclosing = ""; }
    let noids: [long] = [];
    let nonodes: [TRef] = [];
    rn_tref_ids = noids;
    rn_tref_nodes = nonodes;
    rn_reach_n = -1;
    rn_aliases = [];
    rn_seeds = len(rn_types_seed);
    types.method_unit_set(rn_unit);
    rn_ofile = ofile;
    rn_fmods = fmods;
    rn_flat_imports = imports;
    rn_package_imports = packages;
    rn_top_files = parser.nameix_new(64);
    rn_file_binds = {};
    let mods: [str] = [];
    foreach (m in fmods) {
        if (m != "" && !(m in mods)) { mods += m; }
    };
    rn_mods = mods;
    rn_mod = "";
    let nomt: [str] = [];
    rn_mod_types = nomt;
    let tree = rename_program_go(ast.stmts, ast.line, ast.col, dfl, load, index);
    if let some(b) = index { inf.infer_program(tree, b.cu) } else { inf.infer_program(tree) }
};

def rn_source_file(line: long) -> long {
    if (line >= 1 && line <= len(rn_ofile)) { rn_ofile[line - 1] } else { 0 }
};

// The module top-level statement s belongs to ("" for none).
def rn_stmt_mod(s: Node) -> str {
    if (s.k == K.void) {
        ""
    } else {
        let ln: long = s.line;
        if (ln >= 1 && ln <= len(rn_ofile)) {
            let f = rn_ofile[ln - 1];
            if (f < len(rn_fmods)) { rn_fmods[f] } else { "" }
        } else { "" }
    }
};

// A module's top-level def or let, under its qualified name (`fs.exists`);
// a `y_` name stays as it is (generated code calls those by label).
def rn_qualify(s: Node) -> Node {
    let m = rn_stmt_mod(s);
    if (m == "" || s.k != K.decl) {
        s
    } else {
        let decl = s as Decl;
        let nm: str = decl.name;
        if (nm.starts_with("y_")) {
            s
        } else {
            let rebuilt: Decl = rn_rebuild_decl(decl, m + "." + nm);
            let node: Node = rebuilt;
            node
        }
    }
};

// A receiver declaration is already a function with the receiver first.
// Bind its source spelling to that same function. Keep overload groups
// separate from the individual bindings used by dot calls and self.
def rn_method_alias(st: RnSt, target: str) -> RnSt {
    let key = parser.method_key(target);
    if key == "" || parser.ctor_key(target) != "" || parser.operator_word(key) != "" || parser.accessor_kind(target) != "" { return st }
    let name = target[:index_of(target, "#method#")] + key;
    let prev = rn_lookup_to(st, name, 1, true);
    if prev == "" {
        // An existing free function or intrinsic keeps its spelling.
        if name in wordspec.INTRINSICS || rn_ext.some(x => x.name == name) { return st }
        let owner = parser.nameix_get(rn_top_files, target);
        if owner >= 0 { rn_file_bind(owner, name, target) }
        return rn_define(st, name, target)
    }
    let group = name + "$methods";
    if prev == group {
        argbind.add_overload(group, target)
    } else if parser.method_key(prev) != "" {
        argbind.overload_group(group, [prev, target]);
        let owner = parser.nameix_get(rn_top_files, prev);
        parser.nameix_put(rn_top_files, group, owner);
        if owner >= 0 { rn_file_bind(owner, name, group) }
        st = rn_define(st, name, group)
    }
    st
}

// The unit's top level: rn_block, with a module's names qualified and
// each statement renamed in its own module's scope (rn_mod).
def rn_top(stmts: [Node], st: RnSt, load: (long) -> Node, index: BodyIndex?) -> RnStmts {
    let q: [Node] = [];
    if (len(rn_mods) > 0) {
        foreach (s in stmts) { q += rn_qualify(s); };
    } else { q = stmts; };
    q = rn_shadow_dups(q);
    // the aliases each module declares at its top level, as `m.T`
    let mt: [str] = [];
    if (len(rn_mods) > 0) {
        foreach (s in q) {
            if (s.k == K.typedef) {
                let m = rn_stmt_mod(s);
                let td = s as TypeDef;
                if (m != "") { mt += m + "." + td.name; };
            };
        };
    };
    rn_mod_types = mt;
    rn_clashes(q);
    st = rn_push(st);
    st = rn_prepass(q, st);
    for i in 0..len(st.scopes[1]) { st = rn_method_alias(st, st.scopes[1][i].uniq) }
    for sym in rn_ext {
        st = rn_method_alias(st, sym.name);
        let cut = index_of(sym.name, "$over");
        if cut > 0 { argbind.add_overload(sym.name[:cut], sym.name) }
    }
    let kept = rn_drop_typedefs(q, st);
    let out: [Node] = [];
    foreach (s in kept) {
        if (len(rn_mods) > 0) { rn_mod = rn_stmt_mod(s); }
        rn_line = s.line;
        rn_template = len(rn_clash) > 0 && s.k == K.decl && (s as Decl).name.contains("$std");
        // All signatures and defaults are bound. Materialize just this
        // declaration; never attach the stripped body to the index.
        if s.k == K.decl {
            let d = s as Decl;
            if d.kind == "def" && d.v.k == K.func {
                let f = d.v as Func;
                if f.body.eid < 0 {
                    let loaded: Func = { ...f, body: load(-f.body.eid - 1) };
                    let decl: Decl = { ...d, v: loaded };
                    s = decl
                }
            }
        }
        let r = rn_node(s, st);
        st = r.st;
        out += if let some(b) = index { facts.index_stmt(b, r.node) } else { r.node };
    };
    rn_mod = "";
    rn_line = 0;
    rn_template = false;
    st = rn_pop(st);
    { st: st, stmts: out }
};

def rename_program_go(stmts: [Node], line: long, col: long, dfl: [Dfl], load: (long) -> Node, index: BodyIndex?) -> Block {
    argbind.arg_begin(dfl, rn_want_defs);
    let st: RnSt = { scopes: [[]], n: 1, tys: [] };
    // The aliases of the units this one was compiled against first: an alias is
    // visible to every annotation of the block (rn_prepass_one hoists them).
    let seed_n = len(rn_types_seed);
    rn_has_nominals = false;
    codecs.codec_reset();
    rn_cases = {};
    rn_lets = {};
    let si = 0;
    while (si < len(rn_types_seed)) {
        if types.nominal(rn_types_seed[si].typ) != "" { rn_has_nominals = true; rn_note_case(rn_types_seed[si].name) }
        st.tys += rn_types_seed[si];
        si = si + 1;
    };
    rn_types_seed = [];
    rn_ixn = 0;
    rn_graph_errors = [];
    let top = rn_top(stmts, st, load, index);

    let mine: [Field] = [];
    let mod0 = rn_mod;
    rn_mod = "";
    let mi = seed_n;
    while (mi < len(top.st.tys)) {
        let e: Field = top.st.tys[mi];
        let tn: TName = { k: K.tname, name: e.name };
        let named: Type = tn;
        mine += { name: e.name, opt: false, typ: rn_type_name(top.st, e.name, named, 0) };
        mi = mi + 1;
    };
    rn_mod = mod0;
    for e in rn_graph_errors {
        top.stmts += if let some(b) = index { facts.index_stmt(b, e) } else { e }
    }
    rn_types_out = mine;
    { eid: index == none ? 0 : 1, k: K.block, stmts: top.stmts, line: line, col: col }
};

def rename_program_x2(ast: Block, dfl: [Dfl], ofile: [long], fmods: [str], imports: [str], packages: [str]) -> { ast: Block, defs: NameIx } {
    rn_sites = [];
    rn_defs = parser.nameix_new(1024);
    rn_want_defs = true;
    let block = rename_program_x(ast, dfl, ofile, fmods, imports, packages);
    rn_want_defs = false;
    { ast: block, defs: rn_defs }
};

export { rename_indexed, BindingSite, rn_occurrences, rename_program, rename_program_x, rename_program_x2, rn_set_unit, rn_def_site, rn_def_line,
    rn_def_col, RnSt, rn_assign, rn_call, rn_dot, rn_forrange, rn_id, rn_if, rn_node, rn_typed_e,
    rn_types_out_get, rn_types_seed_set, RnRes, rn_blocknode, rn_trycatch, rn_decl, rn_dotassign, rn_foreach, rn_list,
    rn_matchend, rn_func };
