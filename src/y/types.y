// types.y — static type checker for the native backend.
//
// Compiler role: consume the renamed AST and imported units' symbols, report
// every static error, and leave a flat binding table for later phases. The
// checker resolves calls before escape analysis. Expression types are queried
// through bind_type/expr_type.
//
// The reader's route is docs/compiler/README.md.

// For its aliases Field, Node and Type.
import litt from "./literal_type.y";
import tags from "./tags.y";
import hostkern from "./gpu_host.y";
import raster from "./gpu_raster.y";
import facts from "./checked.y";
import dispatch from "./check_dispatch.y";
import ktgt from "./target.y";
import parser from "./parser.y";
import cabi from "./cabi.y";
import argbind from "./arguments.y";
import tyrules from "./type_rules.y";
import builtins from "./builtin_shapes.y";
import methgen from "./method_shapes.y";
import mvis from "./import_scope.y";

// A diagnostic: the checker's errors, lint.y's warnings.
type Diag = { msg: str, line: long, col: long, code: str };
// A top-level function or global as other code sees it: its name, asm
// label and type (a unit's exports, the externs check_program binds,
// native.y's functions).
type Sym = { name: str, label: str, typ: Type };

def err_at(msg: str, line: long, col: long, code: str = "Y101") -> Diag {
    { msg: msg, line: line, col: col, code: code }
};

// ── types ────────────────────────────────────────────────────────────────

def t_unk() -> Type { { k: K.tunk } };

def t_mutex() -> Type {
    let fs: [Field] = [];
    fs += { name: "$m", opt: false, typ: { k: K.tlong } };
    fs += { name: "$o", opt: false, typ: { k: K.tlong } };
    let t: TRec = { k: K.trec, fields: fs };
    let r: Type = t;
    r
};

def t_sem() -> Type {
    let fs: [Field] = [];
    fs += { name: "$n", opt: false, typ: { k: K.tlong } };
    fs += { name: "$w", opt: false, typ: { k: K.tlong } };
    fs += { name: "$o", opt: false, typ: { k: K.tlong } };
    let t: TRec = { k: K.trec, fields: fs };
    let r: Type = t;
    r
};

// The parameter types of a function type.
def fn_args(t: Type) -> [Type] {
    let func = t as TFunc;
    func.args
};

def type_node(t: Type) -> Type { t };

// Declaration identity is deliberately separate from structural equality,
// canonical type descriptors and value layout. The renamer shares a resolved
// node for each alias; the object reader restores this metadata on every
// occurrence, including nested types in exported signatures.
type DeclaredType = { typ: Type, name: str, line: long, wire_digest: str };
let declared_types: [[DeclaredType]] = [];
// A large interface can decode the same nested declaration thousands of
// times. Partition records by immutable arity; the final comparison is
// still node identity, not structural equality. Negative keys are packs.
let declared_records: {long => [DeclaredType]} = {};
def record_bucket(t: Type) -> long {
    t.k == K.trec ? len((t as TRec).fields) : -1 - len((t as TPack).fields)
}
// The identity in a package signature also carries opt-in qualifiers.
// Keep the ordinary structural equality path independent of alias count.
let qualified_types: [DeclaredType] = [];
let anonymous_type: DeclaredType = { typ: { k: K.tnone }, name: "", line: 0, wire_digest: "" };
let method_unit = "";

def method_unit_set(name: str) -> void { method_unit = name; };

def note_identity(t: Type, name: str, line: long, wire_digest: str = "") -> void {
    let u = unfold(t);
    while (len(declared_types) <= u.k) { declared_types += [[]]; };
    let entry: DeclaredType = { typ: u, name, line, wire_digest };
    if u.k == K.trec || u.k == K.tpack {
        let key = record_bucket(u);
        if let some(bucket) = declared_records[key] { bucket += entry }
        else { declared_records[key] = [entry] }
    } else { declared_types[u.k] += entry }
    if (name.starts_with("!") || name.starts_with("~")) { qualified_types += entry; };
};

def identity_of(t: Type) -> DeclaredType {
    let u = unfold(t);
    if (u.k >= len(declared_types)) { return anonymous_type; };
    let bucket = declared_types[u.k];
    if u.k == K.trec || u.k == K.tpack {
        let some(records) = declared_records[record_bucket(u)] else { return anonymous_type }
        bucket = records
    }
    let i = len(bucket) - 1;
    while (i >= 0) {
        if (bucket[i].typ == u) { return bucket[i]; };
        i--;
    };
    anonymous_type
};

def type_identity(t: Type) -> str { identity_of(t).name };

def qualifier(t: Type) -> str {
    if (len(qualified_types) == 0) { return ""; };
    let u = unfold(t);
    let i = len(qualified_types);
    while (i > 0) {
        i--;
        if (qualified_types[i].typ == u) { return qualified_types[i].name; };
    };
    ""
};

def nominal(t: Type) -> str {
    let name = qualifier(t);
    if (name.starts_with("~")) { name = name[1:]; };
    if (name.starts_with("!")) { name[1:] } else { "" }
};

def fresh_shape(t: Type) -> Type {
    if (t.k == K.tint) {
        let i = t as TInt;
        return { k: i.k, w: i.w, sg: i.sg, be: i.be };
    };
    let mapped = type_map_children(t, (child: Type) => child);
    if (mapped == t) { return { k: t.k }; };
    mapped
};

def is_readonly(t: Type) -> bool {
    len(qualified_types) > 0 && qualifier(t).starts_with("~")
};

def read_view(t: Type) -> Type {
    let originals: [Type] = [];
    let refs: [TRef] = [];
    read_view_go(t, originals, refs)
};

def read_view_go(t: Type, originals: [Type], refs: [TRef]) -> Type {
    if (is_readonly(t)) { return t; };
    if (t.k == K.tref) {
        for i in 0..len(originals) { if (t == originals[i]) { return refs[i]; }; };
        let ref = t as TRef;
        let fresh: TRef = { ...ref, to: t_unk() };
        originals += t;
        refs += fresh;
        fresh.to = self(ref.to, originals, refs);
        return fresh;
    };
    let u = unfold(t);
    if (!(u.k in [K.trec, K.tmap, K.tset, K.tarr, K.tarrfix, K.tview, K.tunion, K.topt, K.tpack, K.tptr, K.tmmio])) { return t; };
    let view = type_map_children(u, (child: Type) => {
        read_view_go(child, originals, refs)
    });
    note_identity(view, "~" + type_identity(u), 0);
    view
};

// For flat path splices the two declarations must belong to the same file;
// a named or separately compiled module has a canonical qualifier instead.
def type_owned(t: Type, module: str, line: long) -> bool {
    let d = identity_of(t);
    if (d.name == "") { return false; };
    let name = d.name;
    if (name.starts_with("~")) { name = name[1:]; };
    if (name.starts_with("!")) { name = name[1:]; };
    let dot = index_of(name, ".");
    if (dot < 0) {
        return module == "" && line > 0 && d.line > 0 && mvis.import_file(d.line) == mvis.import_file(line);
    };
    if (module == "" && line > 0) { module = method_unit; };
    module == name[:dot]
};

// `[]` or `none` where no type is declared: the element or payload is not
// known, so it unifies like tunk, but a binding or an inferred return of a
// type with one inside needs an annotation (has_free) -- error poison
// (plain tunk) stays quiet.
def t_free() -> Type {
    let f: TFree = { k: K.tunk, free: true };
    f
};

// A def's return type before it is known: a call to it then (a forward
// call) needs the return type annotated.
def t_pend() -> Type {
    let p: TPend = { k: K.tpend, self: false, used: false };
    p
};

// The return type of a def while its body is checked to infer it: a call
// to the def from its own body gives an unknown and notes itself
// (call_result), and typeof_def checks the body again with the type the
// rest of the body gave.
def t_pend_self() -> Type {
    let p: TPend = { k: K.tpend, self: true, used: false };
    p
};

def has_free(t: Type) -> bool {
    if (t.k == K.tunk) { return match t { TFree { free: fr } => fr, _ => false }; };
    if (t.k == K.tref || t.k == K.tinfer || t.k == K.tparams) { return false; };
    type_any_child(t, (child: Type) => has_free(child))
};

// A function type whose return type is not known yet (t_pend), and not
// the def being inferred (t_pend_self) calling itself.
def ret_pending(t: Type) -> bool {
    if (t.k != K.tfunc) { false } else {
        let ftype = t as TFunc;
        let r = ftype.ret;
        if (r.k != K.tpend) { false } else {
            let p = r as TPend;
            !p.self
        }
    }
};

// A function type whose return type is not known yet, the def being
// inferred included: its name (or `self`) used as a value.
def ret_unknown(t: Type) -> bool {
    if (t.k != K.tfunc) { false } else {
        let ftype = t as TFunc;
        ftype.ret.k == K.tpend
    }
};

// The type of a call to ft: its return type; a def calling itself while
// its return type is inferred gets an unknown, and the def is checked
// again (typeof_def).
def call_result(ft: TFunc) -> Type {
    let r = ft.ret;
    if (r.k == K.tpend) {
        let p = r as TPend;
        p.used = true;
        t_unk()
    } else { r }
};

// String-keyed map type used by map literals.
def map_type_of(v: Type) -> Type {
    { k: K.tmap, key: { k: K.tstr }, of: v }
};

def teq(a: Type, b: Type) -> bool {
    if (a == b || a.k == K.tunk || b.k == K.tunk) { return true; };
    if (len(qualified_types) > 0 && nominal(a) != nominal(b)) { return false; };
    if (a.k != b.k) { return (a.k == K.tref || b.k == K.tref) && teq_ref(a, b); };
    if (a.k == K.tref) { return teq_ref(a, b); };
    if (a.k == K.tunion) {
        let ua = union_parts(a);
        let ub = union_parts(b);
        return len(ua) == len(ub) && teq_members(ua, ub, 0) && teq_members(ub, ua, 0);
    };
    teq_shape(a, b)
};

// A packed type's fields compare in declaration order (type_rules' meta
// block generates the calls to this from its shape rows).
def teq_ordered(af: [Field], bf: [Field], start: long) -> bool {
    len(af) == len(bf) && af.all((f, i) => i < start || (f.name == bf[i].name && teq(f.typ, bf[i].typ)))
};

// ── recursive types and canonical forms ──────────────────────────────────

// t, or the type a tref stands for.
def unfold(t: Type) -> Type {
    if (t.k == K.tref) {
        let ref = t as TRef;
        ref.to
    } else { t }
};

// A union's members as written -- a recursive alias that is a member
// stays its tref (its canonical form names the member, native.y ty_desc)
// -- with an alias of a union among them flattened in.
def union_parts(t: Type) -> [Type] {
    let out: [Type] = [];
    union_parts_go(out, t, 0);
    out
};

def union_parts_go(out: [Type], t: Type, depth: long) -> void {
    let union = t as TList;
    let ms: [Type] = union.ts;
    ms.foreach((m) => {
        let u = unfold(m);
        if (u.k == K.tunion && depth < 16) { union_parts_go(out, u, depth + 1); } else { out += m; };
    });
};

// A union's members, unfolded (union_parts).
def members(t: Type) -> [Type] {
    let ps = union_parts(t);
    let out: [Type] = [];
    ps.foreach((e) => {
        out += unfold(e);
    });
    out
};

// The unspellable marker distinguishes Ok<void> from a user-written {}.
// It has a unit descriptor and no runtime field, not a field of type void.
def void_ok() -> Type { { k: K.trec, fields: [{ name: "$ok", opt: false, typ: { k: K.tlong } }] } }

def is_void_ok(t: Type) -> bool {
    if t.k != K.trec { return false }
    let fs = (t as TRec).fields;
    len(fs) == 1 && fs[0].name == "$ok"
}

def result_type(ok: Type, err: Type) -> Type {
    let value: Type = { k: K.trec, fields: [{ name: "value", opt: false, typ: ok }] };
    let error: Type = { k: K.trec, fields: [{ name: "error", opt: false, typ: err }] };
    { k: K.tunion, ts: [ok.k == K.tvoid ? void_ok() : value, error] }
}

// Result is structural. The only two alternatives must be single-field
// records; neither payload is optional, and declaration order is irrelevant.
type TryParts = { ok: Type, err: Type, err_payload: Type };

def try_parts(t: Type) -> TryParts {
    let bad: TryParts = { ok: { k: K.tnone }, err: { k: K.tnone }, err_payload: { k: K.tnone } };
    let u = unfold(t);
    if (u.k != K.tunion) { return bad; };
    let ms = union_parts(u);
    if (len(ms) != 2) { return bad; };
    let ok = -1;
    let err = -1;
    for i in 0..2 {
        let m = unfold(ms[i]);
        if (m.k != K.trec) { return bad; };
        let rec = m as TRec;
        if (len(rec.fields) != 1 || rec.fields[0].opt) { return bad; };
        if (rec.fields[0].name == "value" || is_void_ok(m)) { ok = i; }
        else if (rec.fields[0].name == "error") { err = i; };
    };
    if (ok < 0 || err < 0) { return bad; };
    let success = unfold(ms[ok]) as TRec;
    let failure = unfold(ms[err]) as TRec;
    { ok: is_void_ok(success) ? type_node({ k: K.tvoid }) : success.fields[0].typ, err: ms[err], err_payload: failure.fields[0].typ }
};

// Inline descriptors do not have the ordinary one-word pointer ABI.
def view_rank(t: Type) -> long {
    if t.k == K.tview { return (t as TFix).n }
    if t.k != K.tunion || (t as TList).ts.length != 2 { return 0 }
    let r = try_parts(t);
    // The inline error slot holds one word. If E is itself a view or
    // inline Result, use ordinary case records with embedded descriptors
    // on both paths, not an error pointer into the callee's frame.
    if r.ok.k == K.tview && !self(r.err_payload) && !is_value_record(r.err_payload) { return (r.ok as TFix).n }
    0
}

let tc_catch_depth: [long] = [];
let tc_catch_stack: [Type] = [];
let tc_catch_open: [bool] = [];
let tc_catch_seen: [[Type]] = [];

def collect_catch_types(n: Node, out: [Type]) -> bool {
    if (n.k == K.kw_if) {
        let b = n as If;
        if (b.cond.k == K.rectest) {
            let rt = b.cond as Narrow;
            if (rt.typ.k == K.tunion) {
                for m in union_parts(rt.typ) { out += m; };
            } else {
                out += rt.typ;
            };
        } else if (b.cond.k == K.bin && (b.cond as Bin).op == "||") {
            collect_catch_types((b.cond as Bin).l, out);
            collect_catch_types((b.cond as Bin).r, out);
        };
        return if (b.has_else) { collect_catch_types(b.els, out) } else { false };
    };
    if (n.k == K.block) {
        let stmts = (n as Block).stmts;
        if (len(stmts) == 1) { return collect_catch_types(stmts[0], out); };
    };
    n.k != K.matchend
};

// The members of union s, as written, with every field of the record
// pattern t.
def pat_members(s: Type, t: Type) -> [Type] {
    let ps = union_parts(s);
    let pat = t as TPat;
    let names: [str] = pat.names;
    let out: [Type] = [];
    ps.foreach((e) => {
        if (rec_has_names(unfold(e), names)) { out += e; }
    });
    out
};

// teq with a recursive alias on a side: two trefs are equal when their
// canonical forms are; a tref against a type written out (a literal of a
// recursive record type, say) is unfolded, at most 64 levels deep.
let teq_unfolds = 0;
// Two recursive aliases whose types visibly differ -- other kinds, or
// records of other field names -- have other canonical forms: teq_ref
// answers without spelling them out (long, for a big recursive union).
def ref_shapes_differ(a: Type, b: Type) -> bool {
    let ua = unfold(a);
    let ub = unfold(b);
    let uak: long = ua.k;
    let ubk: long = ub.k;
    if (uak != ubk) { true }
    else if (uak == K.trec) {
        let rb = ub as TRec;
        !same_names(ua, rec_names(rb.fields))
    } else { false }
};

def teq_ref(a: Type, b: Type) -> bool {
    let ak: long = a.k;
    let bk: long = b.k;
    if (ak == K.tref && bk == K.tref) {
        if (ref_shapes_differ(a, b)) { false } else { tcanon(a) == tcanon(b) }
    }
    else if (teq_unfolds >= 64) { false }
    else {
        teq_unfolds++;
        let r = teq(unfold(a), unfold(b));
        teq_unfolds--;
        r
    }
};

// xs sorted (insertion sort: field lists are short).
def str_sorted(xs: [str]) -> [str] {
    xs.sorted((a, b) => a < b ? -1 : a > b ? 1 : 0)
};

// The field names of a record type's field list, sorted: its layout
// (native.y "records at run time").
def rec_names(fields: [Field]) -> [str] { str_sorted(fields.map((f) => f.name))
};

def tcanon(t: Type) -> str {
    // Only the canonical string survives the recursive traversal.
    let key = "";
    region {
        let pieces = tcanon_go([], t, []);
        heap { key = join(pieces, ""); }
    }
    key
};

// A type's signature (native.y ty_desc's key): its canonical form with each
// recursive alias written as its name in the unit (the tref's tmp) instead
// of spelled out -- short where a canonical form spells out a whole
// recursive union. Within one unit, equal signatures are one type.
let tcanon_named = false;
def tsig(t: Type) -> str {
    tcanon_named = true;
    let s = tcanon(t);
    tcanon_named = false;
    s
};

// tcanon with every record and union that one of `refs` stands for written as
// that alias, which is how a declared type spells it.
// Suspend the shared alias list during structural comparisons without
// storing a region-local array in the global.
const no_tcanon_refs: [TRef] = [];
let tcanon_refs = no_tcanon_refs;
let tcanon_inside = false;
def tcanon_shared(t: Type, refs: [TRef]) -> str {
    tcanon_refs = refs;
    let s = tcanon(t);
    tcanon_refs = no_tcanon_refs;
    s
};
def tcanon_ref(t: Type) -> Type {
    let refs = tcanon_refs;
    let found: Type = { k: K.tnone };
    tcanon_refs = no_tcanon_refs;
    foreach (r in refs) {
        if (r.to == t || (r.to.k == t.k && tcanon_size(r.to) == tcanon_size(t) && teq(t, r))) { found = r; break; };
    };
    tcanon_refs = refs;
    found
};
def tcanon_size(t: Type) -> long { t.k == K.trec ? len((t as TRec).fields) : len(union_parts(t)) };

def tcanon_go(out: [str], t: Type, stack: [str]) -> [str] {
    if (len(tcanon_refs) > 0 && (t.k == K.trec || t.k == K.tunion)) {
        let inside = tcanon_inside;
        tcanon_inside = false;
        if (!inside) {
            let ref = tcanon_ref(t);
            if (ref.k == K.tref) { return tcanon_go(out, ref, stack); };
        };
    };
    if (len(qualified_types) > 0) {
        let name = nominal(t);
        if (name != "") { out += "!" + len(name) as str + ":" + name; };
    };
    let k: long = t.k;
    if (k == K.tlong) { out += "l"; out }
    else if (k == K.tbyte) { out += "b"; out }
    else if (k == K.tfloat) { out += "f"; out }
    else if (k == K.tf32) { out += "e"; out }
    else if (k == K.tbigint) { out += "g"; out }
    else if (k == K.tbool) { out += "o"; out }
    else if (k == K.tstr) { out += "s"; out }
    else if (k == K.tvoid) { out += "v"; out }
    else if (k == K.tint) {
        let ti = t as TInt;
        let sg = "u";
        if (ti.sg) { sg = "s"; };
        let be = "l";
        if (ti.be) { be = "b"; };
        out += "I" + ti.w as str + sg + be;
        out
    }
    else if (k == K.tptr || k == K.tmmio) {
        let ptr = t as TPtr;
        out += k == K.tptr ? "*" : "J";
        tcanon_go(out, ptr.to, stack)
    }
    else if (k == K.tarr) {
        let arr = t as TOf;
        out += "[";
        tcanon_go(out, arr.of, stack)
    }
    else if (k == K.twork) { out += "W"; out }
    else if (k == K.tshape) { out += "H"; out }
    else if (k == K.tarrfix || k == K.tview) {
        let arr = t as TFix;
        out += (k == K.tview ? "V" : "F") + arr.n as str + ";";
        tcanon_go(out, arr.of, stack)
    }
    else if (k == K.topt) {
        let opt = t as TOf;
        out += "?";
        tcanon_go(out, opt.of, stack)
    }
    else if (k == K.tset) {
        let s = t as TOf;
        out += "S";
        tcanon_go(out, s.of, stack)
    }
    else if (k == K.tmap) {
        let map = t as TMap;
        out += "M";
        out = tcanon_go(out, map.key, stack);
        tcanon_go(out, map.of, stack)
    } else if (k == K.tfunc) {
        let func = t as TFunc;
        let args: [Type] = func.args;
        out += "(";
        for i in 0..len(args) {
            out = tcanon_go(out, args[i], stack);
            out += ",";
        };
        out += ")";
        if (func.eff != 0) { out += "@" + func.eff as str; };
        tcanon_go(out, func.ret, stack)
    } else if (k == K.trec) {
        let rec = t as TRec;
        let fs: [Field] = rec.fields;
        let names = rec_names(fs);
        out += "{";
        names.foreach((e) => {
            let nm: str = e;
            let f = fs[field_pos(fs, nm, 0)];
            out += nm + ":";
            out = tcanon_go(out, f.typ, stack);
            out += ",";
        });
        out += "}";
        out
    } else if (k == K.tpack) {
        let pk = t as TPack;
        let pfs: [Field] = pk.fields;
        out += "P" + pk.bk as str + "{";
        for i in 0..len(pfs) {
            let pf = pfs[i];
            let pn: str = pf.name;
            out += pn + ":";
            out = tcanon_go(out, pf.typ, stack);
            out += ",";
        };
        out += "}";
        out
    } else if (k == K.tunion) {
        let union = t as TList;
        let ms = union_parts(union);
        let forms: [str] = [];
        ms.foreach((e) => {
            let mout: [str] = [];
            let mf = join(tcanon_go(mout, e, stack), "");
            if (!(mf in forms)) { forms += mf; }
        });
        out += "<" + join(str_sorted(forms), "|") + ">";
        out
    } else if (k == K.tref) {
        let ref = t as TRef;
        let tmp: str = ref.tmp;
        let d = -1;
        let i = len(stack) - 1;
        while (d < 0 && i >= 0) {
            let si: str = stack[i];
            if (si == tmp) { d = len(stack) - 1 - i; }
            i = i - 1;
        };
        if (tcanon_named) {
            out += "@" + tmp;
            out
        } else if (d >= 0) {
            out += "^" + d as str;
            out
        } else {
            let inner: [str] = [];
            inner += stack;
            inner += tmp;
            tcanon_inside = len(tcanon_refs) > 0;
            tcanon_go(out, ref.to, inner)
        }
    } else { out += "u"; out }
};

// Records compare fields by name (type_rules' meta block generates the
// calls to this from its shape rows).
def teq_fields(af: [Field], bf: [Field], start: long) -> bool {
    if (len(af) != len(bf)) { return false; };
    for i in start..len(af) {
        let f = af[i];
        let j = field_pos(bf, f.name, i);
        if j < 0 || !teq(f.typ, bf[j].typ) { return false }
    }
    true
};

// The index of the field named `name` in the field list fs, -1 when there
// is none. `hint` is tried first: records written in the same order find
// every field there.
def field_pos(fs: [Field], name: str, hint: long) -> long {
    if (hint >= 0 && hint < len(fs) && fs[hint].name == name) { return hint; };
    for i in 0..len(fs) { if (fs[i].name == name) { return i; }; };
    -1
};

// Every member of ua has an equal member in ub.
def teq_members(ua: [Type], ub: [Type], start: long) -> bool {
    ua.all((a, i) => i < start || ub.some((b) => teq(a, b)))
};

def teq_list(aa: [Type], bb: [Type], start: long) -> bool {
    len(aa) == len(bb) && aa.all((a, i) => i < start || teq(a, bb[i]))
};

// Field type by name in a trec; tnone marker when missing (dotassign uses
// it — the caller reports the error once at the assignment site).
def type_field_lookup(fields: [Field], key: str) -> Type {
    let found: Type = {k: K.tnone};
    foreach (field in fields) { if (field.name == key) { found = field.typ; }; };
    found
};

def trec_field_type(rec: Type, key: str) -> Type {
    if (rec.k != K.trec) { return type_node({k: K.tnone}); };
    let record = rec as TRec;
    type_field_lookup(record.fields, key)
};

def tuple_field_no(name: str) -> long {
    if (len(name) < 2) { -1 }
    else if (name[0:1] != "$") { -1 }
    else {
        let v = 0;
        let i = 1;
        let ok = true;
        while (i < len(name) && ok) {
            let c = name[i:i + 1];
            if (c >= "0" && c <= "9") {
                v = v * 10 + (ord(c) - ord("0"));
                i++;
            } else {
                ok = false;
            };
        };
        if (ok) { v } else { -1 }
    }
};

// The tuple arity of a field list: n for a complete $0..$n-1 set, -1 for
// any ordinary record (including the empty record, which is not a tuple).
def tuple_n(fs: [Field]) -> long {
    let n = 0;
    let ok = len(fs) > 0;
    foreach (f in fs) {
        let ix = tuple_field_no(f.name);
        if (ix < 0 || f.opt) { ok = false; }
        else if (ix + 1 > n) { n = ix + 1; };
    };
    if (ok && n == len(fs)) { n } else { -1 }
};

def tuple_typs(fs: [Field]) -> [Type] {
    let n = tuple_n(fs);
    let out: [Type] = [];
    if (!(n < 0)) {
        for i in 0..n {
            out += { k: K.tunk };
        };
        foreach (f in fs) {
            out[tuple_field_no(f.name)] = f.typ;
        };
    };
    out
};

// i16, u32, u32be ...: the spelling of a sized integer.
def tint_name(t: TInt) -> str {
    let sg = "u";
    if (t.sg) { sg = "i"; };
    let be = "";
    if (t.be) { be = "be"; };
    sg + (t.w * 8) as str + be
};

// Endianness belongs to storage. A read produces the native value type.
def pointee_value(t: Type) -> Type {
    if (t.k != K.tint) { return t; };
    let i = t as TInt;
    if (!i.be) { return t; };
    if (i.w == 8 && i.sg) { return { k: K.tlong }; };
    { ...i, be: false }
};

// The runtime uses the same signed width convention: -32 = i32, 32 = u32.
def int_width(t: Type) -> long {
    if (t.k == K.tlong) { return -64; };
    if (t.k == K.tbyte) { return 8; };
    if (t.k != K.tint) { return 0; };
    let i = t as TInt;
    if (i.sg) { -8 * i.w } else { 8 * i.w }
};

def unsigned_word(t: Type) -> bool {
    t.k == K.tint && int_width(t) == 64
};

def widens(got: Type, want: Type) -> bool {
    if (got.k == K.tf32 && want.k == K.tfloat) { return true; };
    let a = int_width(got);
    if (a == 0) { return false; };
    if (want.k == K.tbigint) { return true; };
    if (want.k == K.tfloat) { return a >= -54 && a <= 53; };
    if (want.k == K.tf32) { return a >= -25 && a <= 24; };
    let b = int_width(want);
    if (a < 0) { b <= a } else if (b < 0) { a < -b } else { a <= b }
};

// How the program wrote the instances of its generic types: "Box$g3" is
// "Box<long>". generics.y fills it.
let generic_names: {str => str} = {};
def note_generic(name: str, text: str) -> void { generic_names[name] = text; }
def generic_text(name: str) -> str { generic_names[name] ?? name }

// While a type is spelled for the program to read back (type_of): the module
// that asks, whose own names need no prefix. Else "".
let spell_for: str? = none;

// A declared type by its name, "" for one written out in place.
def spelled(t: Type, module: str) -> str {
    let name = type_identity(t);
    while (name.starts_with("~") || name.starts_with("!")) { name = name[1:]; };
    if (module != "" && name.starts_with(module + ".")) { name = name[len(module) + 1:]; };
    generic_names[name] ?? name[:index_of(name + "$", "$")]
}

def tstr_go(t: Type) -> str {
    if (spell_for != none) {
        let name = spelled(t, spell_for!);
        if (is_readonly(t)) { return "readonly " + (name != "" ? name : tstr_shape(t)); };
        return name != "" ? name : tstr_shape(t);
    };
    if (len(qualified_types) > 0) {
        let name = nominal(t);
        if (is_readonly(t)) { return "readonly " + (name != "" ? name : tstr_shape(t)); };
        if (name != "") { return name; };
    };
    tstr_shape(t)
};

def tstr_shape(t: Type) -> str {
    if (t.k == K.treadonly) { "readonly " + tstr_go((t as TOf).of) }
    else if (t.k == K.tlong) { "long" }
    else if (t.k == K.tbyte) { "byte" }
    else if (t.k == K.tfloat) { "float" }
    else if (t.k == K.tf32) { "f32" }
    else if (t.k == K.tbigint) { "bigint" }
    else if (t.k == K.tbool) { "bool" }
    else if (t.k == K.tstr) { "str" }
    else if (t.k == K.tvoid) { "void" }
    else if (t.k == K.tunk) { "<error>" }
    else if (t.k == K.tnone) { "<missing annotation>" }
    else if (t.k == K.tname) { let name = t as TName; name.name }
    else if (t.k == K.tref) { let ref = t as TRef; ref.name }
    else if (t.k == K.tunion) {
        let union = t as TList;
        let parts = try_parts(t);
        if parts.err.k != K.tnone {
            return "Result<" + tstr_go(parts.ok) + ", " + tstr_go(parts.err_payload) + ">"
        }
        let name = enum_name(t);
        name != "" ? name : tstr_union(union.ts, " | ")
    }
    else if (t.k == K.tpat) { let pat = t as TPat; let tn: [str] = pat.names; "{ " + join(tn, ", ") + " }" }
    else if t.k == K.tmmio { "MMIO[" + tstr_go((t as TPtr).to) + "]" }
    else if (t.k == K.tptr) { let ptr = t as TPtr; "*" + tstr_go(ptr.to) }
    else if (t.k == K.tint) { let ti = t as TInt; tint_name(ti) }
    else if (t.k == K.tarr) { let arr = t as TOf; "[" + tstr_go(arr.of) + "]" }
    else if (t.k == K.twork) { "WorkItem" }
    else if (t.k == K.tshape) { "ShapeError" }
    else if (t.k == K.tview) { let v = t as TFix; "View[" + tstr_go(v.of) + "; " + v.n as str + "]" }
    else if (t.k == K.tarrfix) { let arr = t as TFix; "[" + tstr_go(arr.of) + "; " + arr.n as str + "]" }
    else if (t.k == K.topt) {
        // `none` alone is the option of nothing-known-yet
        let opt = t as TOf;
        let tof = opt.of;
        if (tof.k == K.tunk) { "none" } else { tstr_go(tof) + "?" }
    }
    else if (t.k == K.tset) { let s = t as TOf; "{" + tstr_go(s.of) + "}" }
    else if (t.k == K.tmap) { let map = t as TMap; "{" + tstr_go(map.key) + " => " + tstr_go(map.of) + "}" }
    else if (is_void_ok(t)) { "Ok<void>" }
    else if (t.k == K.trec && teq(t, t_mutex())) { "mutex" }
    else if (t.k == K.trec && teq(t, t_sem())) { "sem" }
    else if (t.k == K.trec) {
        let rec = t as TRec;
        let fs: [Field] = rec.fields;
        if (tuple_n(fs) >= 0) {
            let tys = tuple_typs(fs);
            let tparts: [str] = [];
            tys.foreach((e) => {
                tparts += tstr_go(e);
            });
            "(" + join(tparts, ", ") + ")"
        } else {
            let parts: [str] = [];
            let parents: [str] = [];
            for i in 0..len(fs) {
                let f = fs[i];
                if f.name == "$extends" { parents += tstr_go(f.typ); continue }
                let fname: str = f.name;
                let ft: Type = f.typ;
                if (f.opt && ft.k == K.topt) {
                    let fo = ft as TOf;
                    parts += fname + "?: " + tstr_go(fo.of);
                } else { parts += fname + ": " + tstr_go(ft); };
            };
            "{ " + join(parts, ", ") + " }" + (len(parents) == 0 ? "" : " extends " + join(parents, ", "))
        }
    }
    else if (t.k == K.tpack) {
        let pk = t as TPack;
        let pfs: [Field] = pk.fields;
        let parts: [str] = [];
        for i in 0..len(pfs) {
            let pf = pfs[i];
            let pn: str = pf.name;
            let pt: Type = pf.typ;
            if (pk.bk > 0) {
                let bi = pt as TInt;
                parts += pn + ": " + bi.w as str;
            } else { parts += pn + ": " + tstr_go(pt); };
        };
        let head = pk.bk < 0 ? "value" : "packed";
        if (pk.bk > 0) { head = "bits u" + (pk.bk * 8) as str; };
        head + " { " + join(parts, ", ") + " }"
    }
    else if (t.k == K.tfunc) {
        let parts: [str] = [];
        let func = t as TFunc;
        let ta: [Type] = func.args;
        ta.foreach((e) => {
            parts += tstr_go(e);
        });
        let pw = parser.promise_words(func.eff);
        let mid = if (pw != "") { " " + pw + " -> " } else { " -> " };
        "(" + join(parts, ", ") + ")" + mid + tstr_go(func.ret)
    } else { "<" + ktag(t.k) + ">" }
};

def tstr(t: Type) -> str { tstr_go(t) };

// "Color" for an enum as declared, "" for any other union.
def enum_name(t: Type) -> str {
    if len(qualified_types) == 0 || t.k != K.tunion { return "" }
    let name = type_identity(t);
    name != "" && (t as TList).ts.all((m) => nominal(m).starts_with(name + ".")) ? name : ""
}
def tstr_union(ts: [Type], sep: str) -> str { join(ts.map((t) => tstr_go(t)), sep)
};

// What a wrong case name could have been, for an error.
def case_list(t: Type) -> str {
    let u = unfold(t);
    if u.k == K.topt { return self((u as TOf).of) }
    if u.k != K.tunion { return "" }
    let ms = union_parts(u);
    let names: [str] = [];
    for m in ms[:min(len(ms), 8)] { names += case_name(unfold(m)) }
    " (it has " + join(names, ", ") + (len(ms) > 8 ? ", ...)" : ")")
}

// The enum declared under `name`, or under it in a module; else tnone.
def enum_named(name: str) -> Type {
    if len(declared_types) > K.tunion {
        for d in declared_types[K.tunion] {
            if (d.name == name || d.name.ends_with("." + name)) && enum_name(d.typ) != "" { return d.typ }
        }
    }
    type_node({ k: K.tnone })
}

// What the user wrote where the checker put a node of its own, by the eid of
// what it put there. lint.y judges the source.
let cond_sources: {long => Node} = {};

// ── unions and match ─────────────────────────────────────────────────────

// ── primitive union members ─────────────────────────────────────────────
def is_prim_type(t: Type) -> bool {
    is_num_kind(t) || t.k == K.tstr || t.k == K.tbool || t.k == K.tshape
};

def prim_field_name(t: Type) -> str {
    if (t.k == K.tlong) { "$long" }
    else if (t.k == K.tbyte) { "$byte" }
    else if (t.k == K.tshape) { "$shape" }
    else if (t.k == K.tint) { "$" + tint_name(t as TInt) }
    else if (t.k == K.tstr) { "$str" }
    else if (t.k == K.tbool) { "$bool" }
    else if (t.k == K.tfloat) { "$float" }
    else if (t.k == K.tf32) { "$f32" }
    else if (t.k == K.tbigint) { "$bigint" }
    else { "$?" }
};

// A primitive, array or map can be a union member. The value is boxed in a
// hidden one-field record; arrays and maps are already pointers, and the box
// gives them the descriptor tag union matching and printing need.
def is_boxable_type(t: Type) -> bool {
    is_prim_type(t) || t.k == K.tarr || t.k == K.tarrfix || t.k == K.tmap || t.k == K.tset
};

def box_field_name(t: Type) -> str {
    if (t.k == K.tarr || t.k == K.tarrfix) { "$arr" }
    else if (t.k == K.tmap) { "$map" }
    else if (t.k == K.tset) { "$set" }
    else { prim_field_name(t) }
};

def prim_field(t: Type) -> Field {
    { name: box_field_name(t), opt: false, typ: t }
};

// The fields a member contributes to a union's layout: a record's own fields,
// or the one hidden field of a primitive's box. Any other type contributes
// nothing (the checker has already rejected it as a union member).
def member_fields(m: Type) -> [Field] {
    let u = unfold(m);
    if (u.k == K.trec) { let rec = u as TRec; rec.fields[:] }
    else if (is_boxable_type(u)) { [prim_field(u)] }
    else { [] }
};

def member_field_type(m: Type, key: str) -> Type { type_field_lookup(member_fields(m), key)
};

// The field names a match pattern tests: a record type's, or a record
// pattern's (tpat).
def type_names(t: Type) -> [str] {
    if (t.k == K.trec || is_boxable_type(unfold(t))) { member_fields(t).map((f) => f.name) }
    else if (t.k == K.tpat) { let pat = t as TPat; pat.names[:] }
    else { [] }
};

def rec_has_names(r: Type, names: [str]) -> bool {
    if (r.k != K.trec) { return false; };
    let have = type_names(r);
    // a tuple has just these
    if len(names) > 0 && names[0] == "$0" && len(have) != len(names) { return false }
    names.all((name) => name in have)
};

// The static type of `narrow(e, t)`: t itself for a record type; for a
// record pattern (tpat), the member of the subject's union that has those
// fields, or the union of the members that have them when there are
// several (the subject itself when it is a record). tunk when none.
def narrow_type(s: Type, t: Type) -> Type {
    let tk: long = t.k;
    let sk: long = s.k;
    if is_prim_type(unfold(t)) || unfold(t).k in [K.tarr, K.tmap, K.tset] { unfold(t) }
    else if (tk != K.tpat) { t }
    else if (sk == K.trec) {
        let pat = t as TPat;
        if (rec_has_names(s, pat.names)) { s } else { t_unk() }
    } else if (sk == K.tunion) {
        let ms = members(s);
        let pat = t as TPat;
        let names: [str] = pat.names;
        let found: [Type] = [];
        ms.foreach((e) => {
            if (rec_has_names(e, names)) { found += e; }
        });
        if (len(found) == 0) { t_unk() }
        else if (len(found) == 1) { found[0] }
        else {
            let union: Type = { k: K.tunion, ts: found };
            union
        }
    } else { t_unk() }
};

// The member of union u that is the record type t (as u writes it,
// union_parts); tnone when there is none.
def union_member(u: Type, t: Type) -> Type {
    let ms = union_parts(u);
    let found: Type = { k: K.tnone };
    let i = len(ms) - 1;
    while (i >= 0) {
        if (teq(ms[i], t)) { found = ms[i]; }
        i = i - 1;
    };
    found
};

// `u.f` on a union: every member has f, with one type -- a field they do
// not share is read after a match.
def union_field(st: TcSt, t: Type, dkey: str, line: long, col: long) -> TcRes {
    let ms = members(t);
    let ft = t_unk();
    let ok = true;
    let i = 0;
    while (i < len(ms) && ok) {
        let mt = trec_field_type(ms[i], dkey);
        if mt.k == K.tnone && of_enum(t) && dkey == "name" {
            st = fail(st, "a case gives its name with a call: write '.name()'", line, col);
            ok = false
        } else if mt.k == K.tnone && enum_name(t) != "" && dkey in ["names", "cases"] {
            st = fail(st, "'" + dkey + "' belongs to the enum, not to a value of it: write '" + tstr(t) + "." + dkey + "'", line, col);
            ok = false
        } else if (mt.k == K.tnone) {
            st = fail(st, "member " + tstr(ms[i]) + " of " + tstr(t) + " has no field '" + dkey + "' (match the member first)", line, col);
            ok = false;
        } else if (i == 0) {
            ft = mt;
        } else if (!teq(ft, mt)) {
            st = fail(st, "field '" + dkey + "' has a different type in each member of " + tstr(t) + " (match the member first)", line, col);
            ok = false;
        }
        i++;
    };
    if (ok) { { typ: ft, st: st } } else { { typ: t_unk(), st: st } }
};

// The two dot names a map keeps for itself, in the words a store needs:
// `.length` IS a property (the entry count), so it is a place nowhere, while
// `.ptr` is not one at all -- a map has no data block to point into, which is
// what the read says too (typeof_prop).
def map_dot_prop_msg(st: TcSt, t: Type, key: str, line: long, col: long) -> TcSt {
    if (key == "ptr") {
        fail(st, "cannot field-assign " + tstr(t) + ": it has no property '" + key + "' (it has '.length')", line, col)
    } else {
        fail(st, "cannot field-assign " + tstr(t) + " ('" + key + "' is a property, not an entry)", line, col)
    }
};

def dotassign_map(st: TcSt, t: Type, node: DotAssign) -> TcRes {
    let key: str = node.key;
    if (key == "length" || key == "ptr") {
        st = map_dot_prop_msg(st, t, key, node.line, node.col);
        return tc_res(t_unk(), st)
    };
    let map = t as TMap;
    if (!map_key_is_str(t)) {
        st = fail(st, "cannot field-assign " + tstr(t) + ": a dot name is a string, so the map's keys must be too (use m[\"" + key + "\"] = v)", node.line, node.col);
        return tc_res(t_unk(), st)
    };
    let v = typeof_want(st, node.v, map.of);
    st = expect_value(v.st, v.typ, map.of, node.v, "map entry '" + key + "'", node.line, node.col);
    tc_res(map.of, st)
};

// `u.f = v` on a union: f as a read finds it (union_field), then v must
// fit it.
def dotassign_union(st: TcSt, t: Type, node: DotAssign) -> TcRes {
    let key: str = node.key;
    let fr = union_field(st, t, key, node.line, node.col);
    st = fr.st;
    let v = typeof_want(st, node.v, fr.typ);
    st = expect_value(v.st, v.typ, fr.typ, node.v, "record field '" + key + "'", node.line, node.col);
    { typ: fr.typ, st: st }
};

// Every member of a union must be a record or a primitive (primitive
// members are boxed in hidden one-field records at run time; they are told
// apart by their hidden field names).
def union_ok(t: Type) -> bool {
    members(t).all((m) => m.k == K.trec || is_boxable_type(m))
};

// got flows into the union want: a member does (a record equal to some
// member: membership is exact, `{a: 1, b: 2}` is no `{a: long}`), and so
// does a union whose every member does.
def union_accepts(got: Type, want: Type) -> bool {
    if (got.k == K.tunion) { members(got).all((m) => union_accepts(m, want)) }
    else { union_member(want, got).k != K.tnone }
};

def num_net_exp(s: str) -> long {
    let dot = index_of(s, ".");
    let eb = index_of(s, "e");
    if (eb < 0) { eb = index_of(s, "E"); };
    if (eb < 0) { eb = len(s); };
    let nfrac = 0;
    if (dot >= 0) { nfrac = eb - dot - 1; };
    let ex = 0;
    if (eb < len(s)) {
        let i = eb + 1;
        let neg = false;
        let sc = s[i:i + 1];
        if (sc == "-") { neg = true; i = i + 1; };
        if (sc == "+") { i = i + 1; };
        let past = false;
        while (i < len(s)) {
            if (!past) {
                ex = ex * 10 + (s[i:i + 1][0] - 48);
                if (ex > 100001) { past = true; ex = 100002; };
            };
            i = i + 1;
        };
        if (neg) { ex = 0 - ex; };
    };
    ex - nfrac
};

def num_is_f32(s: str) -> bool {
    radix_of(s) == 0 && len(s) > 1 && s[len(s) - 1] == 'f'
};

def is_untyped_float_lit(e: Node) -> bool {
    if (e.k == K.num) {
        let s = (e as Leaf).v;
        return num_is_float(s) && !num_is_f32(s);
    };
    if (e.k == K.un) {
        let u = e as Un;
        return u.op == "-" && self(u.e);
    };
    false
};

def num_is_float(s: str) -> bool {
    radix_of(s) == 0 && (num_is_f32(s) || s.contains(".") || s.contains("e") || s.contains("E"))
};

def num_mantissa_zero(s: str) -> bool {
    let end = len(s);
    let eb = index_of(s, "e");
    if (eb < 0) { eb = index_of(s, "E"); };
    if (eb >= 0) { end = eb };
    let i = 0;
    if (s[0:1] == "-" || s[0:1] == "+") { i = 1 };
    let all = true;
    while (all && i < end) {
        let c = s[i:i + 1];
        if (c != "0" && c != ".") { all = false };
        i++
    };
    all
};

def field_merge(fields: [Field], name: str, typ: Type) -> [Field] {
    for i in 0..len(fields) {
        if (fields[i].name == name) { return field_merge_dup(fields, name, typ); };
    };
    fields += { name: name, opt: false, typ: typ };
    fields
};

def field_merge_dup(fields: [Field], name: str, typ: Type) -> [Field] {
    let out: [Field] = [];
    let i = 0;
    let seen = false;
    while (i < len(fields)) {
        let f = fields[i];
        let fnm: str = f.name;
        if (fnm == name) {
            if (!(seen)) {
                out += { name: name, opt: false, typ: typ };
                seen = true;
            };
        } else {
            out += f;
        };
        i++;
    };
    if (!(seen)) {
        out += { name: name, opt: false, typ: typ };
    };
    out
};

def t_poisoned(t: Type) -> bool { t_poisoned_go(t, 0) };

def t_poisoned_go(t: Type, d: long) -> bool {
    if (t.k == K.tunk) { true }
    else if (d >= 16) { false }
    else if (t.k == K.tarr) { let a = t as TOf; t_poisoned_go(a.of, d + 1) }
    else if (t.k == K.tarrfix || t.k == K.tview) { let a = t as TFix; t_poisoned_go(a.of, d + 1) }
    else if (t.k == K.topt) { let a = t as TOf; t_poisoned_go(a.of, d + 1) }
    else if (t.k == K.tset) { let s = t as TOf; t_poisoned_go(s.of, d + 1) }
    else if (t.k == K.tmap) {
        let m = t as TMap;
        if (t_poisoned_go(m.key, d + 1)) { true } else { t_poisoned_go(m.of, d + 1) }
    }
    else { false }
};

def is_value_type(t: Type) -> bool {
    if (is_num_kind(t)) { true }
    else if (t.k == K.tbool) { true }
    else if (t.k == K.tstr) { true }
    else if (t.k == K.tptr || t.k == K.tmmio) { true }
    else if (t.k == K.tunk) { true }
    else if (t.k == K.tnone) { true }
    else if (t.k == K.tname) { true }
    else if (t.k == K.tparams) { true }
    else if (t.k == K.tfunc) { true }
    else if (t.k == K.tarr) { true }
    else if (t.k == K.tarrfix || t.k == K.tview || t.k == K.tshape) { true }
    else if (t.k == K.topt) { true }
    else if (t.k == K.tset) { let s = t as TOf; is_hash_key(s.of) }
    else if (t.k == K.tmap) { let map = t as TMap; is_hash_key(map.key) }
    else if (t.k == K.tunion) { union_ok(t) }
    else if (t.k == K.tref) { true }
    else if (t.k == K.tpack) { true }
    else { t.k == K.trec }
};

// Map keys must be hashable scalars: str, long, byte, bool, float.
// An enum whose cases have no fields hashes and compares by its fixed value.
def is_hash_key(t: Type) -> bool {
    (is_prim_type(t) && t.k != K.tbigint) || (unfold(t).k == K.tunion && union_parts(unfold(t)).all((m) => is_unit(unfold(m))))
};

// ── checker state ────────────────────────────────────────────────────────

// line/col are the NAME's, not the keyword's: a go-to-definition and a
// semantic-token highlight both want the name, and every diagnostic position
// wants the keyword. -1 means the binding has no position in the source at
// all -- an intrinsic, or a name the program links against from another unit.
type Binding = { name: str, typ: Type, kind: str, fdepth: long, line: long, col: long };
type Lookup = { typ: Type, kind: str, fdepth: long, line: long };
type RasterSite = { statement: long, eid: long, line: long, col: long, mode: str, vertex: str, fragment: str, compact: bool };
type TcSt = { cu: CheckedUnit, kernels: [KernelSite], rasters: [RasterSite], statement: long, lower: {long => Node}, drops: {long => Block}, json: JsonSites, bindings: [Binding], errors: [Diag], ret: Type, self: Type, fdepth: long, loops: long, loop_fd: long };
type TcRes = { typ: Type, st: TcSt };

def tc_res(typ: Type, st: TcSt) -> TcRes {
    { typ: typ, st: st }
};

let tc_ix: NameIx = parser.nameix_new(8);
let tc_ixn = 0;

// The consts the emitter may not fold (native.y fold_consts): a record const
// read as a whole value (it may then be aliased and written through) and any
// const whose address is taken. tc_dotbase is set while the object of a
// `name.field` read is checked, which is not such a read.
let tc_esc: [str] = [];
let tc_dotbase = false;

def escaped() -> [str] { tc_esc };

// `l in r` that the emitter compiles to compares, building no array (native.y
// in_chain): l a name or a literal, r an array literal of integer literals or
// of string literals. lint.y does not call such an `in` in a loop a rebuilt
// array.
def in_compares(l: Node, r: Node) -> bool {
    let lk = l.k;
    if (r.k != K.array || (lk != K.id && lk != K.num && lk != K.str)) { return false; };
    let a = r as ArrLit;
    let es = a.elems;
    if (len(es) == 0) { return false; };
    let k0 = es[0].k;
    if (k0 != K.num && k0 != K.str) { return false; };
    let ok = true;
    for i in 0..len(es) {
        let e = es[i];
        if (e.k != k0) { ok = false; } else if (k0 == K.num) {
            let lit = e as Leaf;
            if (num_is_float(lit.v)) { ok = false; };
        };
    };
    ok
};

def lookup(bindings: [Binding], name: str) -> Lookup {
    // The newest binding of the name: the last few bindings first (a
    // local is almost always among them), then the index: scanning back
    // through the whole list cost every reference to a global thousands
    // of compares. "" is not indexed: it is scanned for.
    let i = len(bindings) - 1;
    let stop = i - 8;
    if (tc_ixn == 0) { stop = -1; };
    let at = -1;
    while (i >= 0 && i > stop) {
        if (bindings[i].name == name) { at = i; i = -1; };
        i = i - 1;
    };
    if (at < 0 && i >= 0) {
        if (len(name) > 0) {
            at = parser.nameix_get(tc_ix, name);
        } else {
            while (i >= 0) {
                if (bindings[i].name == name) { at = i; i = -1; };
                i = i - 1;
            };
        };
    };
    if (at >= 0) {
        let e = bindings[at];
        { typ: e.typ, kind: e.kind, fdepth: e.fdepth, line: e.line }
    } else {
        let none: Type = { k: K.tnone };
        { typ: none, kind: "", fdepth: 0, line: -1 }
    }
};

def st_bind(st: TcSt, name: str, typ: Type, kind: str, line: long, col: long) -> TcSt {
    st.bindings += { name: name, typ: typ, kind: kind, fdepth: st.fdepth, line: line, col: col };
    let bindings = st.bindings;
    if (len(bindings) > 256) {
        if (tc_ixn == 0) { tc_ix = parser.nameix_new(1024); };
        while (tc_ixn < len(bindings)) {
            let b = bindings[tc_ixn];
            if (len(b.name) > 0) { parser.nameix_put(tc_ix, b.name, tc_ixn); };
            tc_ixn++;
        };
    };
    {...st, bindings: bindings}
};

// ── the checker ──────────────────────────────────────────────────────────
// Threaded state st = { bindings, errors, ret, self, fdepth }.
// typeof_* returns { typ, st }.

// State records are copied; their binding and diagnostic arrays stay shared.
def st_errors(st: TcSt, errs: [Diag]) -> TcSt { {...st, errors: errs} };
def st_self(st: TcSt, selfv: Type) -> TcSt { {...st, self: selfv} };
// Entering a loop: one deeper, and the innermost loop's function depth is
// this one's. `loop_fd: -1` means "no loop", so a stale depth can never be
// mistaken for a live one.
def st_loop(st: TcSt, n: long, fd: long) -> TcSt {
    {...st, loops: n, loop_fd: fd}
};

def st_ret(st: TcSt, ret: Type) -> TcSt { {...st, ret: ret} };

def fail(st: TcSt, msg: str, line: long, col: long) -> TcSt {
    st.errors += err_at(msg, line, col);
    st_errors(st, st.errors)
};

// Display name: strip the rename pass's `$N` suffix so errors read like
// the user's source (`$` is lexer-illegal, so it can only come from rename).
def disp(name: str) -> str {
    let ckey = parser.ctor_key(name);
    if (ckey != "") { return "new " + ckey; };
    let key = parser.method_key(name);
    if (key != "") { return key; };
    let i = index_of(name, "$");
    if (i < 0) { name } else { name[0:i] }
};

def check_visible(st: TcSt, got: Lookup, name: str, line: long, col: long) -> TcSt {
    st
};

def expect_type(st: TcSt, got: Type, want: Type, what: str, line: long, col: long) -> TcSt {
    if (tcompat(got, want)) { st } else {
        let hint = drops_elems(got, want) ? "; an array is shared, so copy it with '[:]' to drop the results" : "";
        fail(st, what + ": expected " + tstr(want) + ", got " + tstr(got) + hint, line, col)
    }
};

// Names have already been uniquified. Only immutable integer expressions
// participate; a variable's initializer never relaxes its declared range.
let tc_constants: {str => long} = {};

// -9223372036854775808, whose digits alone are one past the longs.
def long_min_literal(u: Un) -> bool {
    if (u.op != "-" || u.e.k != K.num) { return false; };
    let s = (u.e as Leaf).v;
    radix_of(s) == 0 && !num_is_float(s) && int_lit_class(s) == 1 && lex_int_value(s, 0) == 1 << 63
};

// A decimal literal from 2^63 to 2^64 - 1, whose type is u64.
def wide_literal(e: Node) -> bool {
    e.k == K.num && !num_is_float((e as Leaf).v) && int_lit_class((e as Leaf).v) == 1
};

def integer_constant(e: Node, allow_block: bool = true) -> long? {
    if (e.k == K.num || e.k == K.char) {
        let lit = e as Leaf;
        if (num_is_float(lit.v) || int_lit_class(lit.v) != 0) { return none; };
        return some(lex_int_value(lit.v, radix_of(lit.v)));
    };
    if (e.k == K.id) {
        let id = e as Leaf;
        return tc_constants[id.v];
    };
    if (e.k == K.un) {
        let u = e as Un;
        if (long_min_literal(u)) { return some(1 << 63); };
        let x = self(u.e, allow_block);
        if (x == none) { return none; };
        if (u.op == "-") { return some(0 - x!); };
        if (u.op == "~") { return some(~x!); };
    };
    if (e.k == K.bin) {
        let b = e as Bin;
        let a = self(b.l, allow_block);
        if (a == none) { return none; };
        let r = self(b.r, allow_block);
        if (r == none) { return none; };
        let x = a!;
        let y = r!;
        if (b.op == "+") { return some(x + y); };
        if (b.op == "-") { return some(x - y); };
        if (b.op == "*") { return some(x * y); };
        if (b.op == "/" && y != 0) { return some(x / y); };
        if (b.op == "%" && y != 0) { return some(x % y); };
        if (b.op == "&") { return some(x & y); };
        if (b.op == "|") { return some(x | y); };
        if (b.op == "^") { return some(x ^ y); };
        if (y >= 0 && y < 64) {
            if (b.op == "<<") { return some(x << y); };
            if (b.op == ">>") { return some(x >> y); };
            if (b.op == ">>>") { return some(x >>> y); };
        };
    };
    if (allow_block && e.k == K.block) {
        let b = e as Block;
        if (len(b.stmts) > 0) { return self(b.stmts[len(b.stmts) - 1], allow_block); };
    };
    none
};

def constant_fits(e: Node, want: Type) -> bool {
    if (e.k == K.block) {
        let b = e as Block;
        return len(b.stmts) > 0 && self(b.stmts[len(b.stmts) - 1], want);
    };
    if (e.k == K.kw_if) {
        let b = e as If;
        return b.has_else && self(b.then, want) && self(b.els, want);
    };
    if (e.k == K.num && len(qualified_types) == 0) {
        let s = (e as Leaf).v;
        // A wide decimal has 64 significant positions, of which a float
        // retains 53 and an f32 retains 24.
        if (wide_literal(e)) {
            let low = lex_int_value(s, 0);
            if want.k == K.tf32 { return (low & ((1 << 40) - 1)) == 0 }
            return want.k == K.tfloat && (low & 2047) == 0;
        };
        // the 64 bits as written, not the long they also spell
        if (radix_of(s) != 0 && int_lit_class(s) == 0 && int_width(want) == 64) { return true; };
    };
    let n = integer_constant(e);
    n != none && integer_fits(n!, want)
};

def integer_fits(v: long, want: Type) -> bool {
    if (len(qualified_types) > 0 && nominal(want) != "") { return false; };
    if (want.k == K.tfloat) {
        while (v > 9007199254740992 || v < -9007199254740992) {
            if ((v & 1) != 0) { return false; };
            v = v >> 1;
        };
        return true;
    };
    if (want.k == K.tf32) {
        while (v > 16777216 || v < -16777216) {
            if ((v & 1) != 0) { return false; };
            v = v >> 1;
        };
        return true;
    };
    let w = int_width(want);
    if (w == 64) { return v >= 0; };
    if (w > 0) { return v >= 0 && v < (1 << w); };
    if (w == -64) { return true; };
    if (w == 0) { return false; };
    let limit = 1 << (-w - 1);
    v >= -limit && v < limit
};

// Whether `e`, of type `got`, goes where `want` is declared as it stands.
def converts(got: Type, want: Type, e: Node) -> bool {
    if tcompat(got, want) { return true }
    let g = unfold(got);
    let w = unfold(want);
    if g.k == K.tfloat && w.k == K.tf32 && is_untyped_float_lit(e) { return true; };
    (g.k == K.tlong || wide_literal(e)) && is_num_kind(w) && constant_fits(e, w)
}

def expect_value(st: TcSt, got: Type, want: Type, e: Node, what: str, line: long, col: long) -> TcSt {
    if converts(got, want, e) || flow_restore(st, e, want) { return st }
    let g = unfold(got);
    let w = unfold(want);
    if ((is_num_kind(g) && is_num_kind(w)) || (g.k == K.tunion && union_accepts(w, g))) {
        let target = tstr(want);
        let hint = if (g.k == K.tunion) { "use 'as' or 'to' to narrow a union" }
            else { "use 'as " + target + "' or 'to " + target + "'" };
        return fail(st, what + ": expected " + target + ", got " + tstr(got) + "; " + hint, e.line, e.col);
    };
    expect_type(st, got, want, what, line, col)
};

def formattable(t: Type) -> bool {
    is_boxable_type(t) || is_value_record(t) || t.k == K.trec || t.k == K.topt || t.k == K.tunion || t.k == K.tunk
};

let tc_index: bool = false;


// Registration and use share this predicate: extending `to` cannot change
// the interpretation of a built-in pair (including aliases of that pair).

def distinct_pair(a: Type, b: Type) -> bool {
    if (nominal(a) == nominal(b)) { return false; };
    if (nominal(a) != "" && nominal(b) != "") { return false; };
    a.k == b.k && (a.k in [K.tbool, K.tstr, K.tarr, K.tarrfix, K.trec, K.topt, K.tmap, K.tset]) && teq_shape(a, b)
};

def builtin_conversion(g: Type, w: Type, checked: bool) -> bool {
    g.k == K.tunk || w.k == K.tunk || (is_num_kind(g) && is_num_kind(w))
        || (checked && g.k == K.tstr && nominal(g) == "" && is_num_kind(w))
        || (w.k == K.tstr && nominal(w) == "" && formattable(g))
        || distinct_pair(g, w)
        || (g.k == K.tunion && union_accepts(w, g))
        || (w.k == K.tunion && union_accepts(g, w))
        || (is_value_type(w) && teq(g, w))
};

type Converter = { src: Type, dst: Type, fn: str, module: str, member: str, line: long, col: long, owned: bool };
let tc_converters: [Converter] = [];
const CONVERTER_PREFIX = "#convert#";

// Primitive aliases still accept the primitive itself. For declared records
// use the same identity as method lookup, not structural assignability.
def converter_type(a: Type, b: Type) -> bool {
    teq(a, b) && !t_poisoned(a) && !t_poisoned(b) && (is_prim_type(a) || type_identity(a) == type_identity(b))
};

def converter_add(src: Type, dst: Type, fn: str, module: str, member: str, line: long, col: long) -> void {
    let owned = (!is_prim_type(src) && type_owned(src, module, line)) || (!is_prim_type(dst) && type_owned(dst, module, line));
    tc_converters += { src: src, dst: dst, fn: fn, module: module, member: member, line: line, col: col, owned: owned };
};

// An unspellable second export of the same label carries the registration
// through both package and std interfaces, including the ordinary def's
// effect summary. No wrapper or separate calling convention is needed.
def converter_exports(exports: [Sym], fns: [Sym]) -> void {
    foreach (c in tc_converters) {
        if (c.line == 0 || mvis.import_file(c.line) != 0) { continue; };
        foreach (f in fns) {
            if (f.name == c.fn) {
                exports += { name: CONVERTER_PREFIX + c.member, label: f.label, typ: f.typ };
                break;
            };
        };
    };
};

def converter_import(sym: Sym, pos: long) -> void {
    let module = if (pos == 0) { "" } else { sym.name[:pos - 1] };
    let member = sym.name[pos + len(CONVERTER_PREFIX):];
    let ft = sym.typ as TFunc;
    let result = ft.ret as TOf;
    converter_add(ft.args[0], result.of, sym.name, module, member, 0, 0);
};

def converter_register(st: TcSt, reg: Narrow, stmts: [Node]) -> TcSt {
    let id = reg.e as Leaf;
    let sig = reg.typ as TFunc;
    let src = sig.args[0];
    let result = sig.ret as TOf;
    let dst = result.of;
    if (!is_value_type(src) || !is_value_type(dst)) {
        return fail(st, "a checked conversion needs two value types", reg.line, reg.col);
    };
    if (builtin_conversion(unfold(src), unfold(dst), true)) {
        return fail(st, "cannot override built-in conversion " + tstr(src) + " to " + tstr(dst), reg.line, reg.col);
    };
    foreach (s in stmts) {
        if (s.k != K.decl) { continue; };
        let d = s as Decl;
        if (d.name != id.v || d.kind != "def" || mvis.import_file(d.line) != mvis.import_file(reg.line)) { continue; };
        let f = d.v as Func;
        let valid = false;
        if (len(f.ptypes) == 1 && f.ret.k == K.topt) {
            let actual = f.ret as TOf;
            valid = converter_type(f.ptypes[0], src) && converter_type(actual.of, dst);
        };
        if (!valid) {
            return fail(st, "converter '" + disp(id.v) + "' must have signature " + tstr(sig), id.line, id.col);
        };
        let name = disp(id.v);
        let member = name[index_of(name, ".") + 1:];
        converter_add(src, dst, id.v, mvis.import_module(reg.line), member, reg.line, reg.col);
        if (tc_index) { tci_note(id, sig); };
        return st;
    };
    fail(st, "converter '" + disp(id.v) + "' must name a top-level def in this module", id.line, id.col)
};

def converter_visible(c: Converter, line: long) -> bool {
    c.owned || (c.line == 0 && c.module == "")
        || (c.line > 0 && mvis.import_file(c.line) == mvis.import_file(line))
        || mvis.import_direct(line, c.module, c.member, c.line)
};

// A conflict is an error even if the ambiguous pair is never used. A
// transitive import, on the other hand, must not opt a file into extensions.
def converter_conflicts(st: TcSt) -> TcSt {
    for i in 1..len(tc_converters) {
        let c = tc_converters[i];
        for j in 0..i {
            let prev = tc_converters[j];
            if (!converter_type(c.src, prev.src) || !converter_type(c.dst, prev.dst)) { continue; };
            let line = 0;
            let col = 0;
            if (c.line > 0 && converter_visible(prev, c.line)) {
                line = c.line; col = c.col;
            } else if (prev.line > 0 && converter_visible(c, prev.line)) {
                line = prev.line; col = prev.col;
            } else {
                foreach (b in mvis.import_info.bindings) {
                    if (converter_visible(prev, b.line) && converter_visible(c, b.line)) {
                        line = b.line; col = b.col;
                        break;
                    };
                };
            };
            if (line > 0) {
                st = fail(st, "duplicate checked conversion " + tstr(c.src) + " to " + tstr(c.dst) +
                    " ('" + prev.member + "' and '" + c.member + "')", line, col);
                break;
            };
        };
    };
    st
};

// A case with no fields. Its value is the address after its type's
// descriptor (native.y ty_desc), the same one everywhere.
def is_unit(t: Type) -> bool { is_void_ok(t) || (t.k == K.trec && len((t as TRec).fields) == 0 && nominal(t) != "") }
def is_case_lit(n: Narrow) -> bool { n.k == K.cast && n.e.k == K.rec && unfold(n.typ).k == K.trec && nominal(unfold(n.typ)) != "" }
def is_unit_lit(cu: CheckedUnit, n: Node) -> bool { n.k == K.rec && len((n as RecLit).keys) == 0 && is_unit(facts.checked_type(cu, n)) }

// The case `key` of the enum in `t`, which may be an option of it. `tnone` when
// there is none.
def enum_case(t: Type, key: str) -> Type {
    let u = unfold(t);
    if u.k == K.topt { return self((u as TOf).of, key) }
    if u.k == K.tunion { for m in union_parts(u) { if nominal(m).ends_with("." + key) { return m } } }
    type_node({ k: K.tnone })
}

// A default read from an interface: a case is named without its enum, which
// the type `t` of the parameter or field tells.
def case_default(n: Node, t: Type) -> Node {
    if n.k != K.dot { return n }
    let u = unfold(t);
    let of = u.k == K.topt ? (u as TOf).of : t;
    bare_case(of, enum_case(of, (n as Dot).key), 0, 0)
}

// A case without its fields, as a value of its enum.
def bare_case(of: Type, typ: Type, line: long, col: long) -> Node {
    let made: Node = { eid: 0, k: K.cast, typ, e: { eid: 0, k: K.rec, keys: [], vals: [], line, col }, line, col };
    { eid: 0, k: K.cast, typ: of, e: made, line, col }
}
def case_name(t: Type) -> str {
    if is_void_ok(t) { return "Ok<void>" }
    let name = nominal(t);
    name[last_index_of(name, ".") + 1:]
}

// Whether t is a case, an enum or some of the cases of one.
def of_enum(t: Type) -> bool {
    let u = unfold(t);
    if u.k == K.tunion { return enum_name(u) != "" || union_parts(u).all(m => of_enum(m)) }
    let name = nominal(u);
    let dot = last_index_of(name, ".");
    if u.k != K.trec || dot < 0 { return false }
    declared_types[K.tunion].some(d => d.name == name[:dot])
}

// `pick[i]` for the first test that holds, else `last`.
def first_of(st: TcSt, tests: [Node], picks: [Node], last: Node, t: Type) -> Node {
    let out = last;
    let i = len(tests);
    while i > 0 {
        i--;
        out = typed(st, { eid: facts.fresh_eid(st.cu), k: K.kw_if, cond: tests[i], then: typed_block(st, [picks[i]], t), els: typed_block(st, [out], t), has_else: true, line: last.line, col: last.col }, t)
    }
    out
}

// `value.name()`: the name of the case an enum value holds.
def typeof_case_name(st: TcSt, node: Call, original: Node, of: Node, t: Type) -> TcRes {
    let str_t = type_node({ k: K.tstr });
    if len(node.args) > 0 { return tc_res(str_t, fail(st, "name takes no arguments, got " + len(node.args) as str, node.line, node.col)) }
    let name = "$case" + facts.fresh_eid(st.cu) as str;
    let bind = let_of(st, name, of, t);
    let u = unfold(t);
    let parts = u.k == K.tunion ? union_parts(u) : [t];
    let names = parts.map(m => cond_leaf(st, node, K.str, case_name(m), str_t));
    let last = names[len(names) - 1];
    names.remove(len(names) - 1);
    let tests: [Node] = [];
    for i in 0..len(names) {
        tests += typed(st, { eid: facts.fresh_eid(st.cu), k: K.rectest, e: cond_leaf(st, node, K.id, name, t), typ: parts[i], line: node.line, col: node.col }, type_node({ k: K.tbool }))
    }
    let made = typed_block(st, [bind, first_of(st, tests, names, last, str_t)], str_t);
    cond_sources[made.eid] = facts.keep_source(st.cu, original);
    lower_site(st, original, made);
    tc_res(str_t, st)
}

// `text to Color`: the case of that name, if it can be written without fields.
def typeof_case_from(st: TcSt, node: Narrow, original: Node, w: Type) -> TcRes {
    let out = type_node({ k: K.topt, of: node.typ });
    let name = "$text" + facts.fresh_eid(st.cu) as str;
    let str_t = type_node({ k: K.tstr });
    let bind = let_of(st, name, node.e, str_t);
    let tests: [Node] = [];
    let picks: [Node] = [];
    for c in union_parts(w) {
        if case_needs(c) != "" { continue }
        tests += cond_bin(st, "==", cond_leaf(st, node, K.id, name, str_t), cond_leaf(st, node, K.str, case_name(c), str_t));
        let case = default_node(st, bare_case(node.typ, c, node.line, node.col), node);
        st = typeof_expr(st, case).st;
        let callee: Node = { eid: facts.fresh_eid(st.cu), k: K.id, v: "some", line: node.line, col: node.col };
        picks += typed(st, { eid: facts.fresh_eid(st.cu), k: K.call, callee, args: [case], names: [], order: [], line: node.line, col: node.col }, out)
    }
    if len(tests) == 0 { return tc_res(out, fail(st, "no case of " + tstr(node.typ) + " can be written without fields", node.line, node.col)) }
    let made = typed_block(st, [bind, first_of(st, tests, picks, cond_leaf(st, node, K.id, "none", out), out)], out);
    cond_sources[made.eid] = facts.keep_source(st.cu, original);
    lower_site(st, original, made);
    tc_res(out, st)
}

// The first field a case cannot be written without, or "".
def case_needs(t: Type) -> str {
    for f in (unfold(t) as TRec).fields { if !f.opt && f.init == none { return f.name } }
    ""
}

// Give a case its defaults, or say what is wrong with its fields.
def case_defaults(st: TcSt, t: Type, literal: RecLit) -> str {
    let fields = (t as TRec).fields;
    for key in literal.keys { if field_pos(fields, key, 0) < 0 { return "no field '" + key + "'" } }
    for f in fields {
        if f.opt || f.name in literal.keys { continue }
        if f.init == none { return "missing '" + f.name + "'" }
        // new arrays: a copy of this node shares the old ones
        literal.keys = literal.keys + f.name;
        literal.vals = literal.vals + default_node(st, case_default(litt.lit_decode(f.init!), f.typ), literal);
    }
    ""
}
def default_node(st: TcSt, n: Node, at: Node) -> Node {
    if n.k == K.cast { return { eid: facts.fresh_eid(st.cu), k: K.cast, typ: (n as Narrow).typ, e: default_node(st, (n as Narrow).e, at), line: at.line, col: at.col } }
    if n.k == K.rec { return { eid: facts.fresh_eid(st.cu), k: K.rec, keys: [], vals: [], line: at.line, col: at.col } }
    if n.k == K.un { return { eid: facts.fresh_eid(st.cu), k: K.un, op: "-", e: default_node(st, (n as Un).e, at), line: at.line, col: at.col } }
    { eid: facts.fresh_eid(st.cu), k: n.k, v: (n as Leaf).v, line: at.line, col: at.col }
}

def typeof_conversion(st: TcSt, node: Narrow, original: Node) -> TcRes {
    // Explicit unit construction. Do not infer Ok<void> from an arbitrary
    // empty record (including one in a union).
    if node.k == K.cast && is_void_ok(node.typ) && node.e.k == K.rec && len((node.e as RecLit).keys) == 0 {
        facts.checked_set_type(st.cu, node.e, node.typ);
        return tc_res(node.typ, st)
    }
    if is_case_lit(node) {
        let literal = node.e as RecLit;
        let wrong = case_defaults(st, unfold(node.typ), literal);
        if wrong != "" { return tc_res(t_unk(), fail(st, "invalid fields for " + tstr(node.typ) + ": " + wrong, node.line, node.col)) }
        facts.checked_set_type(st.cu, literal, node.typ);
        return typeof_lit(st, literal, node.typ);
    };
    let r = typeof_expr(st, node.e);
    if r.typ.k == K.tunion && view_rank(r.typ) { st.cu.saw_view_cases = true }
    st = r.st;
    let g = unfold(r.typ);
    let w = unfold(node.typ);
    let checked = node.k == K.convert;
    if (len(qualified_types) > 0 && view_mismatch(g, w) && w.k != K.tstr) {
        return tc_res(t_unk(), fail(st, "cannot discard readonly access", node.line, node.col));
    };
    if g.k == K.tunion && view_rank(g) && w.k == K.tunion && !teq(g, w) {
        return tc_res(t_unk(), fail(st, "cannot widen an inline view Result; extract its value or error", node.line, node.col))
    }
    if (!builtin_conversion(g, w, checked)) {
        if (checked) {
            foreach (c in tc_converters) {
                if (!converter_type(r.typ, c.src) || !converter_type(node.typ, c.dst) || !converter_visible(c, node.line)) { continue; };
                let callee: Node = { eid: facts.fresh_eid(st.cu), k: K.id, v: c.fn, line: node.line, col: node.col };
                let call: Call = { eid: original.eid, k: K.call, callee: callee, args: [node.e], names: [], order: [], line: node.line, col: node.col };
                facts.checked_set_type(st.cu, callee, lookup(st.bindings, c.fn).typ);
                lower_site(st, original, call);
                mvis.import_use(node.line, c.module, c.member, c.line);
                let result: Type = { k: K.topt, of: node.typ };

                return tc_res(result, st);
            };
        };
        if checked && g.k == K.tstr && enum_name(w) != "" { return typeof_case_from(st, node, original, w) }
        let hint = if (!checked && g.k == K.tstr && (is_num_kind(w) || enum_name(w) != "")) { "; parse with 'to " + tstr(w) + "'" } else { "" };
        st = fail(st, "cannot convert " + tstr(r.typ) + (checked ? " to " : " as ") + tstr(node.typ) + hint, node.line, node.col);
        return tc_res(t_unk(), st);
    };
    if (checked) { tc_res(type_node({ k: K.topt, of: node.typ }), st) }
    else { tc_res(node.typ, st) }
};

// expect_type for a call argument. some(v) passed for a T? -- which is what
// the argument of an optional parameter `b?: T` becomes -- is reported as
// v against T: "expected long, got long?", not "expected long?, got long??".
def expect_arg(st: TcSt, got: Type, want: Type, arg: Node, what: str, line: long, col: long) -> TcSt {
    if (got.k == K.topt && want.k == K.topt && is_some_call(arg) && !tcompat(got, want)) {
        let optgot = got as TOf;
        let optwant = want as TOf;
        fail(st, what + ": expected " + tstr(optwant.of) + ", got " + tstr(optgot.of), line, col)
    } else {
        expect_value(st, got, want, arg, what, line, col)
    }
};

/** `ptr_from(n)` written directly, as an operand? */
def is_ptr_from_call(n: Node) -> bool {
    if (n.k == K.call) {
        let call = n as Call;
        let c = call.callee;
        if (c.k == K.id) {
            let id = c as Leaf;
            id.v == "ptr_from"
        } else { false }
    } else {
        false
    }
};

/** ptr_from makes a pointer with no pointee type, which anything accepts; read
 *  or written through directly it would be silently unchecked. The type has to
 *  be written first, on a binding. */
def no_direct_ptr_from(st: TcSt, e: Node, line: long, col: long) -> TcSt {
    if (is_ptr_from_call(e)) {
        fail(st, "ptr_from has no pointee type to read or write through; bind it first: let p: *T = ptr_from(n)", line, col)
    } else { st }
};

def is_some_call(n: Node) -> bool {
    if (n.k == K.call) {
        let call = n as Call;
        let c = call.callee;
        if (c.k == K.id) {
            let id = c as Leaf;
            id.v == "some"
        } else { false }
    } else {
        false
    }
};

def is_ptr_math_int(t: Type) -> bool {
    int_width(t) != 0 && !unsigned_word(t)
};

def ptr_math_kind(op: str, lt: Type, rt: Type) -> str {
    let lu = unfold(lt);
    let ru = unfold(rt);
    if (op == "+") {
        if (lu.k == K.tptr && is_ptr_math_int(ru)) { "ptr_int" }
        else if (ru.k == K.tptr && is_ptr_math_int(lu)) { "int_ptr" }
        else { "" }
    } else if (op == "-") {
        if (lu.k == K.tptr && is_ptr_math_int(ru)) { "ptr_int" }
        else if (lu.k == K.tptr && ru.k == K.tptr) { "ptr_ptr" }
        else { "" }
    } else { "" }
};

def typeof_ptr_arith(st: TcSt, op: str, lt: Type, rt: Type, line: long, col: long) -> TcRes {
    let lu = unfold(lt);
    let ru = unfold(rt);
    if (op == "+") {
        if (lu.k == K.tptr && is_ptr_math_int(ru)) { tc_res(lu, st) }
        else if (ru.k == K.tptr && is_ptr_math_int(lu)) { tc_res(ru, st) }
        else {
            st = fail(st, "cannot add " + tstr(lt) + " and " + tstr(rt) + " (pointer arithmetic needs a pointer and a long/byte offset)", line, col);
            tc_res(t_unk(), st)
        }
    } else if (op == "-") {
        if (lu.k == K.tptr && is_ptr_math_int(ru)) { tc_res(lu, st) }
        else if (lu.k == K.tptr && ru.k == K.tptr) {
            if (teq(lu, ru)) { tc_res(type_node({ k: K.tlong }), st) }
            else {
                st = fail(st, "pointer subtraction needs identical pointer types, got " + tstr(lu) + " and " + tstr(ru), line, col);
                tc_res(t_unk(), st)
            }
        } else {
            st = fail(st, "cannot subtract " + tstr(rt) + " from " + tstr(lt) + " (pointer arithmetic needs a pointer and a long/byte offset)", line, col);
            tc_res(t_unk(), st)
        }
    } else {
        st = fail(st, "operator '" + op + "' is not defined on pointers", line, col);
        tc_res(t_unk(), st)
    }
};

// Binary-operator result typing. Split out of the `bin` arm so the operator
// table there stays a flat `op == "..."` dispatch and each operator's rule
// lives in one named place.
def type_is_array(t: Type) -> bool { t.k == K.tarr || t.k == K.tarrfix };
def type_string_operand(t: Type) -> bool { is_prim_type(t) || t.k == K.tunk };

def type_array_sum(left: Type, right: Type) -> Type {
    let source = right;
    if (type_is_array(left) && !(type_is_array(right) && arr_plus_kind(left, right) == "prepend")) { source = left; };
    type_node({k: K.tarr, of: arr_elem_of(source)})
};

// An unsuffixed decimal beside f32 is a single-precision operand, not
// a reason to promote the operation to binary64.
def numeric_operands(bin: Bin, lt: Type, rt: Type) -> Type {
    if (lt.k == K.tf32 && is_untyped_float_lit(bin.r)) || (rt.k == K.tf32 && is_untyped_float_lit(bin.l)) {
        return type_node({ k: K.tf32 })
    }
    type_numeric_result(lt, rt)
}

// Result typing shared with native inference; callers validate the operands.
def binary_result(bin: Bin, lt: Type, rt: Type) -> Type {
    let op = bin.op;
    let left = unfold(lt);
    let right = unfold(rt);
    if (op in ["+", "-", "*", "/", "%", "::"]) {
        let ptr = ptr_math_kind(op, left, right);
        if (ptr == "ptr_int") { return left; };
        if (ptr == "int_ptr") { return right; };
        if (ptr == "ptr_ptr") { return type_node({k: K.tlong}); };
        if (op == "+" && (type_is_array(left) || type_is_array(right))) { return type_array_sum(left, right); };
        if (op == "::") { return type_node({k: K.tarr, of: arr_elem_of(right)}); };
        if (op == "+" && (left.k == K.tstr || right.k == K.tstr)) { return type_node({k: K.tstr}); };
        return numeric_operands(bin, left, right);
    };
    if (is_bits_op(op)) {
        if ((op == "|" || op == "&") && left.k == K.tset) { return lt; };
        if (unsigned_word(left)) { return left; };
        if (unsigned_word(right) && (op == "&" || op == "|" || op == "^")) { return right; };
        return type_node({k: K.tlong});
    };
    type_node({k: K.tbool})
};

def typeof_arith(st: TcSt, bin: Bin, lt: Type, rt: Type) -> TcRes {
    let op = bin.op;
    let line = bin.line;
    let col = bin.col;
    let lu = unfold(lt);
    let ru = unfold(rt);
    if ((op == "+" || op == "-") && (lu.k == K.tptr || ru.k == K.tptr)) {
        return typeof_ptr_arith(st, op, lt, rt, line, col);
    };
    if (op == "+") {
        if (type_is_array(lt) || type_is_array(rt)) { return typeof_arith_arr(st, bin, lt, rt); };
        if ((lt.k == K.tstr && type_string_operand(rt)) || (rt.k == K.tstr && type_string_operand(lt))) {
            return tc_res(type_node({k: K.tstr}), st);
        };
    };
    if (op == "-" && lu.k == K.tset) {
        let st2 = expect_type(st, rt, lt, "set difference", line, col);
        return tc_res(lt, st2);
    };
    let result = numeric_operands(bin, lt, rt);
    tc_res(result, type_operands(st, bin, lt, rt, result))
};

def typeof_arith_arr(st: TcSt, bin: Bin, lt: Type, rt: Type) -> TcRes {
    let line = bin.line;
    let col = bin.col;
    let result = type_array_sum(lt, rt);
    let elem = arr_elem_of(result);
    if (type_is_array(lt) && type_is_array(rt)) {
        if (arr_plus_kind(lt, rt) == "cat") {
            st = expect_elements(st, arr_elem_of(rt), arr_elem_of(lt), bin.r, "'+' concatenated elements", line, col);
        };
    } else {
        let left = type_is_array(lt);
        st = expect_value(st, left ? rt : lt, elem, left ? bin.r : bin.l, "'+' element", line, col);
    };
    tc_res(result, st)
};

// A literal on the right of concatenation can consist of fitting constants.
// For a pre-existing array the element conversion must be lossless by type.
def expect_elements(st: TcSt, got: Type, want: Type, value: Node, what: str, line: long, col: long) -> TcSt {
    if (got.k == K.tlong && is_num_kind(want) && value.k == K.array && !tcompat(got, want)) {
        let arr = value as ArrLit;
        foreach (e in arr.elems) {
            st = expect_value(st, got, want, e, what, e.line, e.col);
        };
        return st;
    };
    let from: Type = { k: K.tarr, of: got };
    let to: Type = { k: K.tarr, of: want };
    if !tcompat(got, want) && drops_elems(from, to) { return drop_elems(st, value, from, to).st }
    expect_type(st, got, want, what, line, col)
};

def arr_plus_kind(lt: Type, rt: Type) -> str {
    let ltype: Type = t_unk();
    let rtype: Type = t_unk();
    ltype = arr_elem_of(lt);
    rtype = arr_elem_of(rt);
    if (tcompat(rtype, ltype)) { "cat" }
    else if (tcompat(rt, ltype)) { "append" }
    else if (tcompat(lt, rtype)) { "prepend" }
    else { "cat" }
};

// `x :: a` -- cons: a NEW array with x prepended as exactly ONE element
// (unlike `elem + a`, an array-typed element is never spliced). The right
// operand must be an array; the left must be its element type.
def typeof_cons(st: TcSt, lt: Type, rt: Type, bin: Bin) -> TcRes {
    let line = bin.line;
    let col = bin.col;
    if (rt.k == K.tarr || rt.k == K.tarrfix) {
        let elem = arr_elem_of(rt);
        st = expect_value(st, lt, elem, bin.l, "'::' element", line, col);
        let typ: Type = { k: K.tarr, of: elem };
        { typ: typ, st: st }
    } else {
        st = fail(st, "'::' needs an array on the right, got " + tstr(rt), line, col);
        { typ: t_unk(), st: st }
    }
};

def type_operands(st: TcSt, bin: Bin, lt: Type, rt: Type, want: Type) -> TcSt {
    // a record or an enum has only the operators its program gives it
    let known = unfold(lt).k != K.tunk && unfold(rt).k != K.tunk;
    if known && (unfold(lt).k in [K.trec, K.tunion] && operand_name(lt) != "" || unfold(rt).k in [K.trec, K.tunion] && operand_name(rt) != "") {
        let op = bin.op in [">", "<=", ">="] ? "<" : bin.op;
        return fail(st, "'" + bin.op + "' is not defined on " + operand_shown(lt) + " and " + operand_shown(rt) + "; define it with 'def (a: " + operand_shown(lt) + ") " + op + " (b: " + operand_shown(rt) + ") { ... }'", bin.line, bin.col)
    }
    st = expect_value(st, lt, want, bin.l, "'" + bin.op + "' left operand", bin.line, bin.col);
    let rw = want;
    if (bin.op == "<<" || bin.op == ">>" || bin.op == ">>>") { rw = {k: K.tlong}; };
    expect_value(st, rt, rw, bin.r, "'" + bin.op + "' right operand", bin.line, bin.col)
};

// The bitwise binary operators. (native.y asks too: their result is a long.)
def is_bits_op(op: str) -> bool {
    op in ["&", "|", "^", "<<", ">>", ">>>"]
};

def typeof_cmp(st: TcSt, bin: Bin, lt: Type, rt: Type) -> TcRes {
    let op = bin.op;
    let line = bin.line;
    let col = bin.col;
    let lu = unfold(lt);
    let ru = unfold(rt);
    if (lu.k == K.tptr || ru.k == K.tptr) {
        if (lu.k == K.tptr && ru.k == K.tptr && teq(lu, ru)) {
            tc_res(type_node({ k: K.tbool }), st)
        } else {
            st = fail(st, "'" + op + "' compares " + tstr(lt) + " with " + tstr(rt) + " (pointer ordering needs identical pointer types)", line, col);
            tc_res(t_unk(), st)
        }
    } else if (lt.k == K.tstr) {
        // str < str is lexicographic ordering (byte by byte), matching the
        // y_str_cmp helper native.y emits.
        st = expect_type(st, rt, { k: K.tstr }, "'" + op + "' right operand", line, col);
        tc_res({ k: K.tbool }, st)
    } else {
        tc_res(type_node({k: K.tbool}), type_operands(st, bin, lt, rt, numeric_operands(bin, lt, rt)))
    }
};

def typeof_eq(st: TcSt, bin: Bin, lt: Type, rt: Type) -> TcRes {
    let op = bin.op;
    let line = bin.line;
    let col = bin.col;
    // str compares by content. `x == none` is the option's is-none check.
    // Nested ifs throughout (house style — one kind per arm).
    if (teq(lt, rt)) { tc_res({ k: K.tbool }, st) }
    else if (is_num_kind(lt) && is_num_kind(rt)) {
        tc_res({ k: K.tbool }, type_operands(st, bin, lt, rt, numeric_operands(bin, lt, rt)))
    }
    else if (lt.k == K.tstr) {
        if (rt.k == K.tunk) { tc_res({ k: K.tbool }, st) }
        else {
            st = fail(st, "'" + op + "' compares " + tstr(lt) + " with " + tstr(rt), line, col);
            tc_res({ k: K.tbool }, st)
        }
    } else if (lt.k == K.tunk) {
        tc_res({ k: K.tbool }, st)
    } else if (lt.k == K.topt) {
        // options: the is-none check (`x == none`) plus same-option
        // comparison. Anything else is a type error (t10 parity).
        if (rt.k == K.tunk) { tc_res({ k: K.tbool }, st) }
        else if (teq(lt, rt)) { tc_res({ k: K.tbool }, st) }
        else {
            st = fail(st, "'" + op + "' compares " + tstr(lt) + " with " + tstr(rt), line, col);
            tc_res({ k: K.tbool }, st)
        }
    } else if (rt.k == K.topt) {
        if (lt.k == K.tunk) { tc_res({ k: K.tbool }, st) }
        else {
            st = fail(st, "'" + op + "' compares " + tstr(lt) + " with " + tstr(rt), line, col);
            tc_res({ k: K.tbool }, st)
        }
    } else {
        st = fail(st, "'" + op + "' compares " + tstr(lt) + " with " + tstr(rt), line, col);
        tc_res({ k: K.tbool }, st)
    }
};

def in_int_ok(lt: Type, of: Type) -> bool {
    let l = unfold(lt);
    let o = unfold(of);
    int_width(l) != 0 && int_width(o) != 0 && (widens(l, o) || widens(o, l))
};

// `"k" in m` -- is that key in the map. A boolean, and the
// scan a map read is (native.y gen_map_get's "has" mode), so it costs what a
// read costs. Only called with a map on the right (the caller tests).
def typeof_in_map(st: TcSt, lt: Type, rt: Type, bin: Bin) -> TcRes {
    let map = unfold(rt) as TMap;
    st = expect_value(st, lt, map.key, bin.l, "'in' left operand", bin.line, bin.col);
    tc_res(type_node({ k: K.tbool }), st)
};

def typeof_in_set(st: TcSt, lt: Type, rt: Type, bin: Bin) -> TcRes {
    let s = unfold(rt) as TOf;
    st = expect_value(st, lt, s.of, bin.l, "'in' left operand", bin.line, bin.col);
    tc_res(type_node({ k: K.tbool }), st)
};

def typeof_in(st: TcSt, lt: Type, rt: Type, line: long, col: long) -> TcRes {
    let r = unfold(rt);
    if (r.k == K.tstr) {
        if (lt.k == K.tbyte || lt.k == K.tstr || lt.k == K.tunk) {
            tc_res(type_node({ k: K.tbool }), st)
        } else {
            tc_res(t_unk(), fail(st, "'in' on a str needs a byte or a str on the left, got " + tstr(lt), line, col))
        }
    } else if (r.k == K.tarr) {
        let a = r as TOf;
        if (lt.k == K.tunk || teq(unfold(lt), unfold(a.of)) || in_int_ok(lt, a.of)) {
            tc_res(type_node({ k: K.tbool }), st)
        } else {
            tc_res(t_unk(), fail(st, "'in' on an array needs one of its elements on the left, got " + tstr(lt), line, col))
        }
    } else if (r.k == K.tarrfix) {
        let a = r as TFix;
        if (lt.k == K.tunk || teq(unfold(lt), unfold(a.of)) || in_int_ok(lt, a.of)) {
            tc_res(type_node({ k: K.tbool }), st)
        } else {
            tc_res(t_unk(), fail(st, "'in' on an array needs one of its elements on the left, got " + tstr(lt), line, col))
        }
    } else {
        tc_res(t_unk(), fail(st, "'in' needs a str, an array or a map on the right, got " + tstr(rt), line, col))
    }
};

// ── conditions ───────────────────────────────────────────────────────────

type Tested = { node: Node, st: TcSt };

def typed(st: TcSt, n: Node, t: Type) -> Node {
    facts.checked_set_type(st.cu, n, t);
    n
}
def cond_leaf(st: TcSt, at: Node, k: long, v: str, t: Type) -> Node {
    typed(st, { eid: facts.fresh_eid(st.cu), k, v, line: at.line, col: at.col }, t)
}
def cond_bin(st: TcSt, op: str, l: Node, r: Node) -> Node {
    typed(st, { eid: facts.fresh_eid(st.cu), k: K.bin, op, l, r, line: l.line, col: l.col }, type_node({ k: K.tbool }))
}

// The comparison a value stands for as a condition: 0, 0.0, nan, "" and none
// are false, everything else those types hold is true (some(0) included).
// `none` for a type that has no empty value.
def cond_test(st: TcSt, n: Node, t: Type) -> Node? {
    if int_width(t) != 0 { return some(cond_bin(st, "!=", n, cond_leaf(st, n, K.num, "0", type_node({ k: K.tlong })))) }
    if t.k == K.tbigint { return some(cond_bin(st, "!=", n, cond_leaf(st, n, K.bignum, "0", t))) }
    if t.k == K.topt { return some(cond_bin(st, "!=", n, cond_leaf(st, n, K.id, "none", { k: K.topt, of: t_unk() }))) }
    if t.k == K.tstr {
        let size: Node = { eid: facts.fresh_eid(st.cu), k: K.dot, obj: n, key: "length", line: n.line, col: n.col, nline: n.line, ncol: n.col };
        return some(cond_bin(st, "!=", typed(st, size, type_node({ k: K.tlong })), cond_leaf(st, n, K.num, "0", type_node({ k: K.tlong }))))
    }
    if t.k != K.tfloat && t.k != K.tf32 { return none }
    // A nan is neither below nor above zero. Read the value once.
    let name = n.k == K.id ? (n as Leaf).v : "$cond" + facts.fresh_eid(st.cu) as str;
    let below = cond_bin(st, "<", cond_leaf(st, n, K.id, name, t), cond_leaf(st, n, K.num, "0.0", t));
    let above = cond_bin(st, ">", cond_leaf(st, n, K.id, name, t), cond_leaf(st, n, K.num, "0.0", t));
    let test = cond_bin(st, "||", below, above);
    if n.k == K.id { return some(test) }
    some(typed_block(st, [let_of(st, name, n, t), test], type_node({ k: K.tbool })))
}

def let_of(st: TcSt, name: str, v: Node, t: Type) -> Node {
    st_bind(st, name, t, "local", v.line, v.col);
    typed(st, { eid: facts.fresh_eid(st.cu), k: K.decl, kind: "let", name, typ: { k: K.tnone }, v, line: v.line, col: v.col, nline: v.line, ncol: v.col }, type_node({ k: K.tvoid }))
}
def typed_block(st: TcSt, stmts: [Node], t: Type) -> Node {
    typed(st, { eid: facts.fresh_eid(st.cu), k: K.block, stmts, line: stmts[0].line, col: stmts[0].col }, t)
}

def cond_error(st: TcSt, typ: Type, what: str, line: long, col: long) -> TcSt {
    let k = unfold(typ).k;
    let got = what + ": " + tstr(typ);
    if k == K.tarr || k == K.tarrfix || k == K.tmap || k == K.tset { return fail(st, got + " is true even when it is empty; test '.length'", line, col) }
    if k == K.tunion { return fail(st, got + " has no empty value to test; match it first", line, col) }
    if k == K.tptr { return fail(st, got + " is not a condition; compare 'ptr_addr' of it", line, col) }
    fail(st, got + " is always true", line, col)
}

// What the tests around a use proved about a variable, the innermost last. A
// tnone type ends an earlier fact: the variable was written since.
type Fact = { name: str, typ: Type };
let proved: [Fact] = [];
let flow_floor = 0;
// Facts before this one come from outside a closure or a `defer` block, which
// runs later: they hold there only for a variable nothing writes.
let flow_late = 0;
// The variable a `match` copied its subject from.
let flow_alias: {str => str} = {};
// The id to read as declared, whatever is known of it.
let flow_keep = -1;
// For each variable the unit writes, the deepest function that does, plus
// one. A write from a function nested in the variable's own may come at any time.
let flow_writes: {str => long} = {};
let flow_ast: Node = { eid: 0, k: K.void, line: 0, col: 0 };
let flow_ready = false;
def cond_source(n: Node) -> Node? { cond_sources[n.eid] }

// `n`, of type `typ`, where a condition goes. Later passes only see a bool.
def typeof_cond(st: TcSt, n: Node, typ: Type, what: str, line: long, col: long) -> Tested {
    let t = unfold(typ);
    if t.k == K.tbool || t.k == K.tunk { return { node: n, st } }
    if n.k == K.bin && (n as Bin).op in ["||", "&&"] {
        // Test each operand instead of the value they give. Not for an
        // option's payload, which `||` has yet to take.
        let bin = n as Bin;
        let l = facts.checked_type(st.cu, bin.l);
        if l.k != K.tunk && (l.k != K.topt || t.k == K.topt) {
            lower_site(st, bin, bin);
            return { node: typed(st, bin, type_node({ k: K.tbool })), st: logic_tests(st, bin, l, facts.checked_type(st.cu, bin.r)) }
        }
    }
    if let some(test) = cond_test(st, n, t) {
        cond_sources[test.eid] = facts.keep_source(st.cu, n);
        return { node: test, st }
    }
    if t.k == K.tvoid || t.k == K.tnone { return { node: n, st: expect_type(st, typ, type_node({ k: K.tbool }), what, line, col) } }
    { node: n, st: cond_error(st, typ, what, line, col) }
}

// What `a || b` gives: `a` or `b` when `b` goes where an `a` does. Of an option
// `a`, its payload or `b`, or the first of two options that is there. `none`
// when they are bools or `b` fits neither: a plain test.
def or_type(lt: Type, rt: Type, r: Node) -> Type? {
    let l = unfold(lt);
    let b = unfold(rt);
    if b.k == K.tvoid || b.k == K.tnone { return none }
    if l.k != K.topt {
        let value = l.k != K.tbool && (int_width(l) != 0 || l.k in [K.tbigint, K.tstr, K.tfloat, K.tf32]);
        return value && converts(rt, lt, r) ? some(lt) : none
    }
    let of = (l as TOf).of;
    if b.k == K.topt { return teq(l, b) ? some(of.k == K.tunk ? b : l) : none }
    if of.k == K.tunk { return some(b) }
    converts(b, of, r) ? some(of) : none
}

// What `a && b` gives: `b`, or the empty `a`, when they are of one type.
def and_type(lt: Type, rt: Type, r: Node) -> Type? {
    let l = unfold(lt);
    if l.k != K.topt { return or_type(lt, rt, r) }
    unfold(rt).k == K.topt ? or_type(lt, rt, r) : none
}

// `a || b` or `a && b` as the value it gives, `a` read once.
def logic_value(st: TcSt, bin: Bin, lt: Type, out: Type) -> Node {
    let at = bin.l;
    let name = "$or" + facts.fresh_eid(st.cu) as str;
    let bind = let_of(st, name, bin.l, lt);
    let test = unwrap(cond_test(st, cond_leaf(st, at, K.id, name, lt), unfold(lt)));
    let value = cond_leaf(st, at, K.id, name, lt);
    if unfold(lt).k == K.topt && unfold(out).k != K.topt {
        let callee: Node = { eid: facts.fresh_eid(st.cu), k: K.id, v: "unwrap", line: at.line, col: at.col };
        value = typed(st, { eid: facts.fresh_eid(st.cu), k: K.call, callee, args: [value], names: [], order: [], line: at.line, col: at.col }, out)
    }
    let left = typed_block(st, [value], out);
    let right = typed_block(st, [arm_as(st, bin.r, out)], out);
    let or = bin.op == "||";
    // Keep the operator site for coverage of the two lowered value paths.
    let pick: Node = { eid: facts.fresh_eid(st.cu), k: K.kw_if, cond: test, then: or ? left : right, els: or ? right : left, has_else: true, line: bin.line, col: bin.col };
    typed_block(st, [bind, typed(st, pick, unfold(out))], unfold(out))
}

def logic_tests(st: TcSt, bin: Bin, lt: Type, rt: Type) -> TcSt {
    let l = typeof_cond(st, bin.l, lt, "'" + bin.op + "' left operand", bin.line, bin.col);
    let r = typeof_cond(l.st, bin.r, rt, "'" + bin.op + "' right operand", bin.line, bin.col);
    bin.l = l.node;
    bin.r = r.node;
    r.st
}

def typeof_logic(st: TcSt, bin: Bin, lt: Type, rt: Type) -> TcRes {
    // A self call's type may still be unknown, and with it whether this gives
    // a value: the body is checked again once it is known.
    let l = unfold(lt).k;
    let r = unfold(rt).k;
    if (l == K.tunk && r != K.tbool) || (r == K.tunk && l != K.tbool) { return tc_res(t_unk(), st) }
    if let some(out) = bin.op == "||" ? or_type(lt, rt, bin.r) : and_type(lt, rt, bin.r) {
        let value = logic_value(st, bin, lt, out);
        cond_sources[value.eid] = facts.keep_source(st.cu, bin);
        lower_site(st, bin, value);
        return tc_res(out, st)
    }
    tc_res(type_node({ k: K.tbool }), logic_tests(st, bin, lt, rt))
};

// Through a mutable container a callee could replace an element as well
// as read it. Require matching nested access unless the container itself
// is viewed read-only.
def view_mismatch(a: Type, b: Type) -> bool {
    view_mismatch_go(a, b, false)
};

// Invariant positions require both directions. Check them in one walk:
// branching on every mutable edge costs 2^depth on imported record shapes.
def view_mismatch_go(a: Type, b: Type, invariant: bool) -> bool {
    if (a == b || b.k == K.tunk || a.k == K.tunk) { return false; };
    if (is_readonly(b)) { return invariant && !is_readonly(a); };
    if (is_readonly(a)) { return true; };
    // An inline Result copies its descriptor, not the backing array.
    // Narrowing to Ok, or passing the whole Result through a declared
    // type, must not erase read access on the success payload.
    if (a.k == K.tunion && view_rank(a) && b.k in [K.tunion, K.trec]) ||
       (b.k == K.tunion && a.k == K.trec && view_rank(b)) {
        let x = a.k == K.tunion ? try_parts(a).ok : trec_field_type(a, "value");
        let y = b.k == K.tunion ? try_parts(b).ok : trec_field_type(b, "value");
        if x.k == K.tview && y.k == K.tview { return self(x, y, invariant) }
    }
    if (a.k != b.k || a.k == K.tref) { return false; };
    if a.k == K.tview || a.k == K.tarrfix {
        let x = (a as TFix).of;
        let y = (b as TFix).of;
        return self(x, y, true)
    }
    if (a.k == K.tarr || a.k == K.topt) {
        let x = (a as TOf).of;
        let y = (b as TOf).of;
        return self(x, y, invariant || a.k == K.tarr);
    };
    if (a.k == K.tmap) {
        let x = (a as TMap).of;
        let y = (b as TMap).of;
        return self(x, y, true);
    };
    if (a.k == K.trec) {
        foreach (field in (a as TRec).fields) {
            let other = trec_field_type(b, field.name);
            if (self(field.typ, other, true)) { return true; };
        };
    };
    if (a.k == K.tfunc) {
        let x = a as TFunc;
        let y = b as TFunc;
        if (self(x.ret, y.ret, invariant)) { return true; };
        if (len(x.args) == len(y.args)) {
            for i in 0..len(x.args) { if (self(y.args[i], x.args[i], invariant)) { return true; }; };
        };
    };
    false
};

// A function that returns an inline value writes it where its caller says. A
// caller that expects nothing says nothing, so the two can't meet as they are.
def drops_inline(got: Type, want: Type) -> bool {
    let g = unfold(got);
    let w = unfold(want);
    if g.k != K.tfunc || w.k != K.tfunc { return false }
    let f = g as TFunc;
    let ret = (w as TFunc).ret;
    ret.k == K.tvoid && inline_value(unfold(f.ret)) && tcompat({ ...f, ret }, w)
}

// Whether `got` can go where `want` is declared, perhaps through drop_inline.
def accepts(got: Type, want: Type) -> bool { tcompat(got, want) || drops_inline(got, want) }

def tcompat(got: Type, want: Type) -> bool {
    got = unfold(got);
    want = unfold(want);
    if (len(qualified_types) > 0 && got.k != K.tunk && want.k != K.tunk && got.k != K.tnone && want.k != K.tnone) {
        if (view_mismatch(got, want)) { return false; };
        if (want.k != K.tunion && nominal(got) != nominal(want)) { return false; };
    };
    if (teq(got, want)) { true }
    else if (got.k == K.tnone) { true }
    else if (want.k == K.tnone) { true }
    else if (got.k == K.tname) { true }
    else if (want.k == K.tname) { true }
    else if (got.k == K.tparams) { true }
    else if (want.k == K.tparams) { true }
    else if (got.k == K.tfunc && want.k == K.tfunc) {
        let g = got as TFunc;
        let w = want as TFunc;
        let ge = parser.promise_expand(g.eff);
        let we = parser.promise_expand(w.eff);
        ((ge & we) == we) && teq_list(g.args, w.args, 0) && (teq(g.ret, w.ret) || (w.ret.k == K.tvoid && !inline_value(unfold(g.ret))))
    }
    else if (want.k == K.tunion) {
        // A wider union has no caller storage for the inline descriptor.
        !(got.k == K.tunion && view_rank(got) > 0) && union_accepts(got, want)
    }
    else if (got.k == K.tunion) { false }
    else if (want.k == K.topt) {
        // `none` (the option of tunk) widens to any T? through teq; a
        // plain T does NOT -- use some(v), which is the explicit box
        // (options are 0-or-box, so some(0) differs from none).
        // Option-to-option unifies payloads.
        if (got.k == K.topt) {
            let gopt = got as TOf;
            let wopt = want as TOf;
            teq(gopt.of, wopt.of)
        }
        else { false }
    }
    else if (got.k == K.tpack) { pack_to_ptr_ok(got, want) }
    else if (want.k == K.tpack) { ptr_to_pack_ok(got, want) }
    else if (got.k == K.trec) { false }
    else if (want.k == K.trec) { false }
    else if (got.k == K.tstr) {
        if (want.k == K.tptr) { true } else { false }
    } else { widens(got, want) }
};

def arr_lit_adopts(got: Type, want: Type, n: long) -> bool {
    if (got.k == K.tarr) { arr_lit_adopts_go(got, want, n) }
    else if (got.k == K.tarrfix) { arr_lit_adopts_go(got, want, n) }
    else { false }
};

def arr_lit_adopts_go(got: Type, want: Type, n: long) -> bool {
    if (want.k == K.tarr) {
        let warr = want as TOf;
        let ge = arr_elem_of(got);
        tcompat(ge, warr.of)
    }
    else if (want.k == K.tarrfix) {
        let warr = want as TFix;
        if (got.k == K.tarrfix) {
            let garr = got as TFix;
            if (garr.n == warr.n) { tcompat(garr.of, warr.of) } else { false }
        } else {
            let garr = got as TOf;
            if (n != warr.n) { false } else { tcompat(garr.of, warr.of) }
        }
    }
    else { false }
};

let tci_keys: [long] = [];
let tci_typs: [Type] = [];
// A position is line * 65536 + column. A power-of-two bucket count
// discarded every line bit, so aligned expressions all shared a bucket.
const TCI_BUCKETS = 8191;
let tci_bkts: [[long]] = [];
let tci_bases: {long => long} = {};

def mmio_base_at(line: long, col: long) -> long? { tci_bases[line * 65536 + col] };

def tci_reset() -> void {
    let keys: [long] = [];
    let typs: [Type] = [];
    let bkts: [[long]] = [];
    for i in 0..TCI_BUCKETS {
        let b: [long] = [];
        bkts += b;
    };
    tci_keys = keys;
    tci_typs = typs;
    tci_bkts = bkts;
    tci_bases = {};
};

// Turn it on for one check_program, and start a fresh table. check_program
// resets it again on the way out, so two calls cannot see each other's types.
def type_index_on() -> void {
    tc_index = true;
    tci_reset();
};

def type_index_off() -> void { tc_index = false };

def alloc_conversion(got0: Type, want0: Type, literal: bool) -> bool {
    if (got0 == want0) { return false; };
    let got = unfold(got0);
    let want = unfold(want0);
    (want.k == K.tbigint && got.k != K.tbigint && got.k != K.tvoid && got.k != K.tnone && got.k != K.tunk)
        || (!literal && want.k == K.tunion && is_boxable_type(got))
};

def heap_context(st: TcSt, node: Node, got: Type, want: Type) -> void {
    if alloc_conversion(got, want, node.k == K.rec) {
        facts.checked_set_alloc(st.cu, node, unfold(want).k == K.tbigint ? 1 : 2)
    }
}

def output_alloc(name: str, t: Type) -> bool {
    let k = unfold(t).k;
    k != K.tstr && k != K.tbool && !(name == "println" && (k == K.tlong || k == K.tbyte || k == K.tfunc || (k == K.tint && !unsigned_word(t))))
};

// A label points to the declared parameter type, not the supplied value.
def tci_arguments(node: Call, args: [Type]) -> void {
    let sites = argbind.arg_sites(node);
    for i in 0..len(sites) {
        if (sites[i] > 0) { tci_note_key(sites[i], args[i]); };
    };
};

// One entry, unless the key is already there -- the FIRST type wins, as above.
def tci_note_key(key: long, t: Type) -> void {
    if (len(tci_bkts) > 0) {
        let bkt: [long] = tci_bkts[key % TCI_BUCKETS];
        let seen = false;
        let i = 0;
        while (i < len(bkt)) {
            if (tci_keys[bkt[i]] == key) { seen = true; i = len(bkt); }
            else { i++; };
        };
        if (!seen) {
            tci_keys += key;
            tci_typs += t;
            bkt += len(tci_keys) - 1;
        };
    };
};

// Only ever called when tc_index is set: the flag is tested at the call site in
// typeof_expr rather than here, so the off path costs a load and a branch and
// not a call. Measured: testing it inside made the call itself the cost, and
// the call is per EXPRESSION, which is the checker's hottest path.
def tci_note(node: Node, t: Type) -> void {

    if (len(tci_bkts) > 0) {
        if (node.line > 0 && node.col >= 0) {
            tci_note_key(node.line * 65536 + node.col, t);
        };
        let nk = node.k;
        if (nk == K.decl) {
            let d = node as Decl;
            if (d.nline > 0 && d.ncol > 0) { tci_note_key(d.nline * 65536 + d.ncol, t); };
        };
        if (nk == K.dot) {
            let d = node as Dot;
            if (d.nline > 0 && d.ncol > 0) { tci_note_key(d.nline * 65536 + d.ncol, t); };
        } else if (nk == K.dotassign) {
            let d = node as DotAssign;
            if (d.nline > 0 && d.ncol > 0) { tci_note_key(d.nline * 65536 + d.ncol, t); };
        };
    };
};

// The type inferred for the expression at (line, col), or tunk() when nothing
// was indexed there. tunk rather than tnone: tnone is a real type a program can
// write, and a consumer must be able to tell "the checker says none" from "there
// is nothing here", or it will print a type it did not get from the checker.
def expr_type(line: long, col: long) -> Type {
    let found: Type = t_unk();
    if (len(tci_bkts) > 0) {
        let key = line * 65536 + col;
        let bkt: [long] = tci_bkts[key % TCI_BUCKETS];
        let i = 0;
        while (i < len(bkt)) {
            if (tci_keys[bkt[i]] == key) { found = tci_typs[bkt[i]]; i = len(bkt); }
            else { i++; };
        };
    };
    found
};

// The JSON inference pass records only expressions that need lowering.
// The ordinary checker sees the resulting calls, never a dynamic Y type.
type JsonSites = { value: Type, sites: {long => long}, shapes: [Type], direct: bool };
def json_site(st: TcSt, n: Node, shape: Type) -> void {
    if n.eid == 0 { return }
    st.json.sites[n.eid] = len(st.json.shapes);
    st.json.shapes += shape;
};

def json_receiver(st: TcSt, t: Type) -> bool {
    st.json.value.k != K.tnone && unfold(t).k == K.tunion && teq(t, st.json.value)
};

def json_subscript(st: TcSt, index: Index) -> TcRes {
    let key = typeof_expr(st, index.idx);
    json_site(st, index, key.typ);
    tc_res(type_node({ k: K.topt, of: st.json.value }), key.st)
};

def json_infer(tree: Block, ext: [Sym], value: Type, max_eid: long) -> JsonSites {
    let cu = facts.checked_new(max_eid);
    let result: JsonSites = { value, sites: {}, shapes: [], direct: false };
    check_tree(tree, ext, cu, result, check_definition, true);
    result
};

def typeof_expr(st: TcSt, node: Node) -> TcRes {
    nest++;
    if (nest > MAX_NEST) { too_deep("an expression", node.line, node.col); };
    let r = typeof_expr_go(st, node);
    nest--;
    let t: Type = r.typ;
    facts.checked_set_type(st.cu, node, unfold(t));
    if (t.k == K.tref) {
        let out = tc_res(unfold(t), r.st);
        // the UNWRAPPED type: a tref is the checker's own recursive-alias
        // placeholder, and a hover that printed one would be showing the
        // implementation rather than the answer.
        if (tc_index) { tci_note(node, out.typ); };
        out
    } else {
        if (tc_index) { tci_note(node, t); };
        r
    }
};

def typeof_special_node(st: TcSt, node: Node) -> TcRes {
    let k = node.k;
    if (k == K.bignum) {
        // 1000n always has the built-in bigint type; the value is built at
        // run time (native.y gen_biglit).
        tc_res(type_node({ k: K.tbigint }), st)
    } else if (k == K.num) {
        let lit = node as Leaf;
        if (num_is_float(lit.v)) {
            let single = num_is_f32(lit.v);
            let raw = single ? lit.v[:len(lit.v) - 1] : lit.v;
            let dp = num_net_exp(raw);
            if (dp > 100000 || dp < 0 - 100000) && !num_mantissa_zero(raw) {
                let msg = single ? "f32 literal magnitude out of range" : "float literal magnitude out of range (a double holds 10^-308 to 10^308)";
                st = fail(st, msg, lit.line, lit.col);
            };
            tc_res(type_node({ k: single ? K.tf32 : K.tfloat }), st)
        } else {
            let size = int_lit_class(lit.v);
            if (size == 2) {
                st = fail(st, "integer literal '" + lit.v + "' does not fit in 64 bits; add 'n' for a bigint", lit.line, lit.col);
            };
            tc_res(if (size == 1) { type_node(litt.u64_type()) } else { type_node({ k: K.tlong }) }, st)
        }
    } else if (k == K.str) {
        tc_res(type_node({ k: K.tstr }), st)
    } else if (k == K.bstr) {
        // b"..." is a [byte] literal (packed bytes, like a Python bytes)
        tc_res(type_node({ k: K.tarr, of: type_node({ k: K.tbyte }) }), st)
    } else if (k == K.convdef) {
        // The registration pass removed all top-level declarations.
        tc_res(t_unk(), fail(st, "'convert' must be declared at top level", node.line, node.col))
    } else if (k == K.err) {
        // Planted by the parser where the token stream stopped making
        // sense (parser.y has no error channel of its own).
        let err = node as Err;
        st.errors += err_at(err.msg, err.line, err.col, "Y100");
        tc_res(t_unk(), st)
    } else if (k == K.bool) {
        tc_res(type_node({ k: K.tbool }), st)
    } else if (k == K.void) {
        // An absent expression (bare `return;`, a missing else, an empty
        // for-clause): it computes nothing. The empty option is `none`
        // (an id, see below), never this node.
        tc_res(type_node({ k: K.tvoid }), st)
    } else if (k == K.id) {
        let id = node as Leaf;
        if argbind.overloaded(id.v) || numeric_name(id.v) != "" {
            return tc_res(t_unk(), fail(st, "overloaded function '" + disp(id.v) + "' needs a function type", id.line, id.col))
        }
        let db = tc_dotbase;
        tc_dotbase = false;
        if (id.v == "self") {
            // resolved by the enclosing def pre-pass (stored as _self in st)
            if (st.self.k == K.tnone) {
                st = fail(st, "'self' outside of a function", id.line, id.col);
                tc_res(t_unk(), st)
            } else if (ret_unknown(st.self)) {
                st = fail(st, "'self' is used before its return type is known (annotate it)", id.line, id.col);
                tc_res(t_unk(), st)
            } else {
                tc_res(st.self, st)
            }
        } else {
            let got = lookup(st.bindings, id.v);
            facts.checked_set_type(st.cu, id, got.typ);
            if got.typ.k == K.twork {
                return tc_res(t_unk(), fail(st, "WorkItem cannot escape; use its methods directly in the compute kernel", id.line, id.col))
            }
            if (got.kind == "") {
                if (id.v == "none") {
                    // the empty option (type from context via unification)
                    tc_res(type_node({ k: K.topt, of: t_free() }), st)
                } else {
                    let sm = str_method(id.v);
                    if sm.fn != "" && !sm.last {
                        let member = string_member(st, id.v, sm);
                        let chosen: Node = { ...id, v: member.name };
                        lower_site(st, node, chosen);
                        return tc_res(lookup(member.st.bindings, member.name).typ, member.st)
                    }
                    st = fail(st, "undefined variable '" + id.v + "'", id.line, id.col);
                    tc_res(t_unk(), st)
                }
            } else if (ret_unknown(got.typ)) {
                st = fail(st, "'" + disp(id.v) + "' is used before its return type is known (annotate it)", id.line, id.col);
                tc_res(t_unk(), st)
            } else {
                st = check_visible(st, got, id.v, id.line, id.col);
                if (!db && got.kind == "const" && !is_prim_type(got.typ)) { tc_esc += id.v; };
                tc_res(len(proved) > 0 ? flow_read(st, id, got.typ) : got.typ, st)
            }
        }
    } else if (k == K.un) {
        let un = node as Un;
        if (long_min_literal(un)) {
            facts.checked_set_type(st.cu, un.e, type_node({ k: K.tlong }));
            return tc_res(type_node({ k: K.tlong }), st);
        };
        if len(proved) > 0 && un.op == "!" { flow_declared(st, un.e) }
        let late = flow_late;
        if un.op == "defer" && un.e.k == K.block { flow_late = len(proved) }
        let r = typeof_expr(st, un.e);
        flow_late = late;
        st = r.st;
        if (un.op == "-" && wide_literal(un.e)) {
            let lit = un.e as Leaf;
            st = fail(st, "integer literal '-" + lit.v + "' does not fit in a long; add 'n' for a bigint", un.line, un.col);
            return tc_res(type_node({ k: K.tlong }), st);
        };
        if un.op == "-" || un.op == "~" {
            if let some(made) = typeof_operator(st, un, un.op, [un.e], [r.typ]) { return made }
            if operand_name(r.typ) != "" && unfold(r.typ).k in [K.trec, K.tunion] {
                let shown = operand_shown(r.typ);
                return tc_res(t_unk(), fail(st, "unary '" + un.op + "' is not defined on " + shown + "; define it with 'def " + un.op + "(a: " + shown + ") { ... }'", un.line, un.col))
            }
        }
        if (un.op == "defer") {
            tc_res(type_node({ k: K.tvoid }), st)
        } else if (un.op == "try") {
            let src = try_parts(r.typ);
            if (src.err.k == K.tnone) {
                if (r.typ.k != K.tunk) {
                    st = fail(st, "'try' needs a Result<T, E> operand; handle options with if let or match, got " + tstr(r.typ), un.line, un.col);
                };
                return tc_res(t_unk(), st);
            };
            if (len(tc_catch_stack) > 0 && tc_catch_depth[len(tc_catch_depth) - 1] == st.fdepth) {
                let top = len(tc_catch_stack) - 1;
                let dst_p = tc_catch_stack[top];
                if (!tc_catch_open[top] && !teq(src.err_payload, dst_p) && !tcompat(src.err_payload, dst_p)) {
                    st = fail(st, "'try' cannot propagate " + tstr(src.err_payload) + " into catch handler expecting " + tstr(dst_p), un.line, un.col);
                } else if (tc_catch_open[top]) {
                    tc_catch_seen[top] += src.err_payload;
                };
                return tc_res(src.ok, st);
            };
            if st.ret.k == K.tinfer {
                add_error_type((st.ret as TInfer).failures, src.err_payload);
                return tc_res(src.ok, st)
            }
            let dst = try_parts(st.ret);
            if (dst.err.k == K.tnone) {
                st = fail(st, "'try' needs an enclosing function returning Result<T, E>", un.line, un.col);
            } else if (!teq(src.err_payload, dst.err_payload) && !tcompat(src.err_payload, dst.err_payload)) {
                st = fail(st, "'try' cannot propagate " + tstr(src.err_payload) + " as " + tstr(dst.err_payload), un.line, un.col);
            };
            tc_res(src.ok, st)
        } else if ((un.op == "-" || un.op == "~") && unsigned_word(r.typ)) {
            tc_res(r.typ, st)
        } else if (un.op == "-") {
            if (r.typ.k == K.tfloat || r.typ.k == K.tf32) {
                tc_res(r.typ, st)
            } else if (r.typ.k == K.tbigint) {
                tc_res(type_node({ k: K.tbigint }), st)
            } else {
                st = expect_type(st, r.typ, type_node({ k: K.tlong }), "unary '-'", un.line, un.col);
                tc_res(type_node({ k: K.tlong }), st)
            }
        } else if (un.op == "~") {
            st = expect_type(st, r.typ, type_node({ k: K.tlong }), "unary '~'", un.line, un.col);
            tc_res(type_node({ k: K.tlong }), st)
        } else {
            let c = typeof_cond(st, un.e, r.typ, "unary '!'", un.line, un.col);
            un.e = c.node;
            tc_res(type_node({ k: K.tbool }), c.st)
        }
    } else if (k == K.addr) {
        let addr = node as Wrap;
        // &x (plain local/param) or &a[i] (element address, either array).
        // NOTE: nested ifs, not a `&&` guard (house style — one failure
        // message per shape, and `&&` would be short-circuit anyway).
        if (addr.e.k == K.id) {
            let id = addr.e as Leaf;
            if (id.v != "self") {
                let got = lookup(st.bindings, id.v);
                facts.checked_set_type(st.cu, id, got.typ);
                if (got.kind == "const") { tc_esc += id.v; };
                if (got.kind == "") {
                    st = fail(st, "undefined variable '" + id.v + "'", addr.line, addr.col);
                    tc_res(t_unk(), st)
                } else if (got.kind == "func" || got.kind == "intrinsic") {
                    st = fail(st, "cannot take the address of function '" + id.v + "'", addr.line, addr.col);
                    tc_res(t_unk(), st)
                } else if is_value_record(got.typ) {
                    tc_res(t_unk(), fail(st, "cannot take the address of a value record", addr.line, addr.col))
                } else if view_rank(got.typ) {
                    tc_res(t_unk(), fail(st, "cannot take the address of an inline view", addr.line, addr.col))
                } else if (got.typ.k == K.tarr || got.typ.k == K.tarrfix) {
                    st = fail(st, "cannot take the address of a whole array (use &" + disp(id.v) + "[i] for elements)", addr.line, addr.col);
                    tc_res(t_unk(), st)
                } else {
                    st = check_visible(st, got, id.v, addr.line, addr.col);
                    tc_res(type_node({ k: K.tptr, to: got.typ }), st)
                }
            } else {
                st = fail(st, "'&' needs a plain variable (only a local, a parameter or a global has an address)", addr.line, addr.col);
                tc_res(t_unk(), st)
            }
        } else if (addr.e.k == K.index) {
            let index = addr.e as Index;
            let ix = index.idx;
            let arr = index.arr;
            if (arr.k == K.id && !flow_known(arr)) {
                let id = arr as Leaf;
                let got = lookup(st.bindings, id.v);
                facts.checked_set_type(st.cu, id, got.typ);
                if (got.kind == "") {
                    st = fail(st, "undefined variable '" + id.v + "'", addr.line, addr.col);
                    tc_res(t_unk(), st)
                } else if (is_readonly(got.typ)) {
                    tc_res(t_unk(), fail(st, "cannot take an element address through readonly view", addr.line, addr.col))
                } else if type_is_array(got.typ) && is_value_record(arr_elem_of(got.typ)) {
                    tc_res(t_unk(), fail(st, "cannot take the address of a value record", addr.line, addr.col))
                } else if type_is_array(got.typ) && view_rank(arr_elem_of(got.typ)) > 0 {
                    tc_res(t_unk(), fail(st, "cannot take the address of an inline view", addr.line, addr.col))
                } else if (got.typ.k == K.tarrfix || got.typ.k == K.tarr) {
                    st = check_visible(st, got, id.v, addr.line, addr.col);
                    let r = typeof_expr(st, ix);
                    st = r.st;
                    st = expect_type(st, r.typ, type_node({ k: K.tlong }), "array index", addr.line, addr.col);
                    let elem = arr_elem_of(got.typ);
                    facts.checked_set_type(st.cu, index, elem);
                    tc_res(type_node({ k: K.tptr, to: elem }), st)
                } else {
                    st = fail(st, "cannot index " + tstr(got.typ) + " (only arrays)", addr.line, addr.col);
                    tc_res(t_unk(), st)
                }
            } else {
                // general base (`&grid[0][i]`, `&rec.v[i]`): an element
                // address of any array expression.
                let br = typeof_expr(st, arr);
                st = br.st;
                if type_is_array(br.typ) && is_value_record(arr_elem_of(br.typ)) {
                    tc_res(t_unk(), fail(st, "cannot take the address of a value record", addr.line, addr.col))
                } else if type_is_array(br.typ) && view_rank(arr_elem_of(br.typ)) > 0 {
                    tc_res(t_unk(), fail(st, "cannot take the address of an inline view", addr.line, addr.col))
                } else if (br.typ.k == K.tarrfix || br.typ.k == K.tarr) {
                    let r = typeof_expr(st, ix);
                    st = r.st;
                    st = expect_type(st, r.typ, type_node({ k: K.tlong }), "array index", addr.line, addr.col);
                    let elem = arr_elem_of(br.typ);
                    facts.checked_set_type(st.cu, index, elem);
                    tc_res(type_node({ k: K.tptr, to: elem }), st)
                } else {
                    st = fail(st, "cannot index " + tstr(br.typ) + " (only arrays)", addr.line, addr.col);
                    tc_res(t_unk(), st)
                }
            }
        } else {
            st = fail(st, "'&' needs a plain variable (only a local, a parameter or a global has an address)", addr.line, addr.col);
            tc_res(t_unk(), st)
        }
    } else if (k == K.deref) {
        let deref = node as Wrap;
        st = no_direct_ptr_from(st, deref.e, deref.line, deref.col);
        let r = typeof_expr(st, deref.e);
        st = r.st;
        if (r.typ.k == K.tptr) {
            let ptr = r.typ as TPtr;
            tc_res(pointee_value(ptr.to), st)
        } else if (r.typ.k == K.tunk) {
            tc_res(t_unk(), st)
        } else {
            st = fail(st, "cannot dereference " + tstr(r.typ) + " (need *T)", deref.line, deref.col);
            tc_res(t_unk(), st)
        }
    } else if (k == K.bin) {
        let bin = node as Bin;
        let op = bin.op;
        let logic = op == "&&" || op == "||";
        if len(proved) > 0 {
            if logic { flow_declared(st, bin.l) }
            else if (op == "==" || op == "!=") && is_none(bin.r) { flow_declared(st, bin.l) }
            else if (op == "==" || op == "!=") && is_none(bin.l) { flow_declared(st, bin.r) }
        }
        let l = typeof_expr(st, bin.l);
        // the right side runs where the left was true, or for `||` false
        let mark = len(proved);
        if logic { flow_assume(st, bin.l, op == "&&", [bin.l, bin.r]) }
        let left = unfold(l.typ);
        // the right side of an option's `||` goes where its payload would
        let r = op == "||" && left.k == K.topt && arm_want((left as TOf).of) ? typeof_arm(l.st, bin.r, (left as TOf).of) : typeof_expr(l.st, bin.r);
        flow_end(mark);
        st = r.st;
        if let some(made) = typeof_operator(st, bin, op, [bin.l, bin.r], [l.typ, r.typ]) { return made }
        if (len(qualified_types) > 0 && (is_num_kind(l.typ) || l.typ.k == K.tstr) && (is_num_kind(r.typ) || r.typ.k == K.tstr) && nominal(l.typ) != nominal(r.typ)) {
            return tc_res(t_unk(), fail(st, "cannot mix " + tstr(l.typ) + " and " + tstr(r.typ) + " without an explicit conversion", bin.line, bin.col));
        };
        if (op in ["+", "-", "*", "/", "%"]) { typeof_arith(st, bin, l.typ, r.typ) }
        else if (op in ["<", ">", "<=", ">="]) { typeof_cmp(st, bin, l.typ, r.typ) }
        else if (op == "in") {
            if (unfold(r.typ).k == K.tmap) {
                typeof_in_map(st, l.typ, r.typ, bin)
            } else if (unfold(r.typ).k == K.tset) {
                typeof_in_set(st, l.typ, r.typ, bin)
            } else if (!(unfold(r.typ).k in [K.tarr, K.tarrfix, K.tstr, K.tunk])) {
                typeof_in_hook(st, l.typ, r.typ, bin)
            } else {
                typeof_in(st, l.typ, r.typ, bin.line, bin.col)
            }
        }
        else if (op == "==" || op == "!=") { typeof_eq(st, bin, flow_match(st, bin.l, l.typ, r.typ), flow_match(st, bin.r, r.typ, l.typ)) }
        else if (op == "&&" || op == "||") { typeof_logic(st, bin, l.typ, r.typ) }
        else if (op == "::") { typeof_cons(st, l.typ, r.typ, bin) }
        else if (is_bits_op(op)) {
            if ((op == "|" || op == "&") && unfold(l.typ).k == K.tset) {
                tc_res(l.typ, expect_type(st, r.typ, l.typ, "set operation '" + op + "'", bin.line, bin.col))
            } else {
                let result = binary_result(bin, l.typ, r.typ);
                tc_res(result, type_operands(st, bin, l.typ, r.typ, result))
            }
        }
        else {
            st = fail(st, "operator '" + op + "' is unsupported in native mode", bin.line, bin.col);
            tc_res(t_unk(), st)
        }
    } else if (k == K.trycatch) {
        let tc = node as TryCatch;
        if (!tc.block) {
            let br = typeof_expr(st, tc.body);
            st = br.st;
            let src = try_parts(br.typ);
            if (src.err.k == K.tnone) {
                if (br.typ.k != K.tunk) {
                    st = fail(st, "'try ... catch' needs a Result<T, E> operand; handle options with if let or match, got " + tstr(br.typ), tc.line, tc.col);
                };
                return tc_res(t_unk(), st);
            };
            st = st_bind(st, tc.name, src.err_payload, "local", tc.line, tc.col);
            let hr = typeof_want(st, tc.handler, src.ok);
            st = hr.st;
            if !tc.binding { st = check_match_cases(st, unfold(src.err_payload), tc.handler) }
            if !flow_leaves(tc.handler) {
                st = expect_value(st, hr.typ, src.ok, arm_tail(tc.handler), "catch handler", tc.handler.line, tc.handler.col);
            }
            tc_res(src.ok, st)
        } else {
            let ts: [Type] = [];
            let has_wild = tc.binding || collect_catch_types(tc.handler, ts);
            let catch_err: Type = t_unk();
            if (len(ts) == 1) { catch_err = ts[0]; }
            else if (len(ts) > 1) { catch_err = type_node({ k: K.tunion, ts: ts }); };
            let seen_errs: [Type] = [];
            tc_catch_depth += st.fdepth;
            tc_catch_stack += catch_err;
            tc_catch_open += has_wild;
            tc_catch_seen += seen_errs;
            let br = typeof_expr(st, tc.body);
            st = br.st;
            let collected = tc_catch_seen[len(tc_catch_seen) - 1];
            tc_catch_depth.pop();
            tc_catch_stack.remove(len(tc_catch_stack) - 1);
            tc_catch_open.remove(len(tc_catch_open) - 1);
            tc_catch_seen.remove(len(tc_catch_seen) - 1);
            if has_wild {
                for payload in collected { add_error_type(ts, payload); }
                if len(ts) { catch_err = len(ts) == 1 ? ts[0] : type_node({ k: K.tunion, ts }); }
            }
            // Emission must widen to the very same union the handler saw,
            // including nested catch handlers and excluding closure bodies.
            st.cu.catch_types[tc.eid] = catch_err;
            st = st_bind(st, tc.name, catch_err, "local", tc.line, tc.col);
            let hr = typeof_expr(st, tc.handler);
            st = hr.st;
            tc_res(type_node({ k: K.tvoid }), st)
        }
    } else if (k == K.kw_if) {
        typeof_if(st, node as If, type_node({ k: K.tnone }))
    } else if (k == K.kw_while) {
        let loop = node as While;
        if len(proved) > 0 { flow_declared(st, loop.cond) }
        let c = typeof_expr(st, loop.cond);
        let test = typeof_cond(c.st, loop.cond, c.typ, "'while' condition", loop.line, loop.col);
        st = test.st;
        loop.cond = test.node;
        // The BODY is what `break` may leave. The condition is checked outside
        // the loop context on purpose: `while break { }` is not a jump out of
        // this loop, it is a jump out of an enclosing one, and treating it as
        // this loop's would be a jump to a label that does not exist yet.
        let saved_loops = st.loops;
        let saved_fd = st.loop_fd;
        st = st_loop(st, saved_loops + 1, st.fdepth);
        let mark = len(proved);
        flow_assume(st, loop.cond, true, [loop.cond]);
        st = st_loop((typeof_block(st, loop.body as Block)).st, saved_loops, saved_fd);
        flow_end(mark);
        tc_res(type_node({ k: K.tvoid }), st)
    } else if (k == K.kw_for) {
        let loop = node as For;
        // for (init; cond; step) body — init/step are statements, and the
        // loop variable stays visible afterwards (same scope rule as `let`).
        st = (typeof_expr(st, loop.init)).st;
        if len(proved) > 0 { flow_declared(st, loop.cond) }
        let fc = typeof_expr(st, loop.cond);
        let test = typeof_cond(fc.st, loop.cond, fc.typ, "'for' condition", loop.line, loop.col);
        st = test.st;
        loop.cond = test.node;
        let saved_loops = st.loops;
        let saved_fd = st.loop_fd;
        st = st_loop(st, saved_loops + 1, st.fdepth);
        let mark = len(proved);
        flow_assume(st, loop.cond, true, [loop.cond]);
        st = st_loop((typeof_block(st, loop.body as Block)).st, saved_loops, saved_fd);
        // the step runs under the same test, unless the body wrote the variable
        flow_drop(mark, [loop.body]);
        if len(proved) > 0 { flow_before(st, loop.step) }
        let step = typeof_expr(st, loop.step);
        flow_end(mark);
        tc_res(type_node({ k: K.tvoid }), step.st)
    } else if (k == K.kw_foreach) {
        let loop = node as Foreach;
        if loop.other != "" { return typeof_pairs(st, loop) }
        // foreach (x in arr) body — x takes the array's element type.
        let fe = typeof_expr(st, loop.iter);
        st = fe.st;
        let elt: Type = t_unk();
        // A recursive alias used as a variable's OWN type is a tref (`type Ids = [Ids]` is legal),
        // so what the iterable IS has to
        // be read through the alias -- as the emitter's own infer does, and as
        // every other shape test here already does.
        let fu = unfold(fe.typ);
        if fu.k == K.tview {
            let other = loop.name + "@" + (loop.line * 65536 + loop.col) as str;
            return typeof_pairs(st, { ...loop, other, name: "$axis" + loop.eid as str })
        }
        if (fu.k == K.tarr) { let arr = fu as TOf; elt = arr.of; }
        else if (fu.k == K.tarrfix) { let arr = fu as TFix; elt = arr.of; }
        else if (fu.k == K.tmap) { let mp = fu as TMap; elt = mp.key; }
        else if (fu.k == K.tset) { let stp = fu as TOf; elt = stp.of; }
        else if (fu.k == K.tstr) { elt = type_node({ k: K.tbyte }); }
        else if (fu.k == K.tunk) { }
        else if (has_iter_method(fe.typ, loop.line)) {
            return typeof_iter_foreach(st, loop, fe.typ, false);
        }
        else {
            st = fail(st, "'foreach' needs an array, a map or a string, got " + tstr(fe.typ), loop.line, loop.col);
        };
        st = st_bind(st, loop.name, elt, "local", loop.line, loop.col);
        let saved_loops = st.loops;
        let saved_fd = st.loop_fd;
        st = st_loop(st, saved_loops + 1, st.fdepth);
        st = st_loop((typeof_block(st, loop.body as Block)).st, saved_loops, saved_fd);
        tc_res(type_node({ k: K.tvoid }), st)
    } else if (k == K.forrange) {
        let loop = node as ForRange;
        // for x in lo..hi { body } — x is a long.
        let rl = typeof_expr(st, loop.lo);
        st = expect_type(rl.st, rl.typ, type_node({ k: K.tlong }), "'for' range start", loop.line, loop.col);
        let rh = typeof_expr(st, loop.hi);
        st = expect_type(rh.st, rh.typ, type_node({ k: K.tlong }), "'for' range end", loop.line, loop.col);
        st = st_bind(st, loop.name, type_node({ k: K.tlong }), "local", loop.line, loop.col);
        let saved_loops = st.loops;
        let saved_fd = st.loop_fd;
        st = st_loop(st, saved_loops + 1, st.fdepth);
        st = st_loop((typeof_block(st, loop.body as Block)).st, saved_loops, saved_fd);
        tc_res(type_node({ k: K.tvoid }), st)
    } else if (k == K.assign) {
        let assign = node as Assign;
        let got = lookup(st.bindings, assign.name);
        let r = typeof_want(st, assign.v, got.typ);
        st = r.st;
        if (got.kind == "") {
            st = fail(st, "undefined variable '" + disp(assign.name) + "'", assign.line, assign.col);
            tc_res(t_unk(), st)
        } else if (got.kind == "func" || got.kind == "intrinsic") {
            st = fail(st, "cannot assign to function '" + disp(assign.name) + "'", assign.line, assign.col);
            tc_res(t_unk(), st)
        } else if (got.kind == "const") {
            st = fail(st, "cannot assign to constant '" + disp(assign.name) + "'", assign.line, assign.col);
            tc_res(got.typ, st)
        } else if (got.typ.k == K.tarrfix) {
            st = check_visible(st, got, assign.name, assign.line, assign.col);
            st = expect_value(st, r.typ, got.typ, assign.v, "assignment to '" + disp(assign.name) + "'", assign.line, assign.col);
            tc_res(got.typ, st)
        } else {
            st = check_visible(st, got, assign.name, assign.line, assign.col);
            st = expect_value(st, r.typ, got.typ, assign.v, "assignment to '" + disp(assign.name) + "'", assign.line, assign.col);
            tc_res(got.typ, st)
        }
    } else if (k == K.incdec) {
        let incdec = node as IncDec;
        // ++x / x++: numbers only — `s++` on a string would silently
        // concatenate, so it is a type error instead.
        let t = typeof_expr(st, incdec.tgt);
        let pc = place_check(t.st, incdec.tgt, t.typ, incdec.op, incdec.line, incdec.col);
        st = const_check(pc.st, incdec.tgt, pc.typ, incdec.op, incdec.line, incdec.col);
        let checked = incdec_check(st, incdec, pc.typ);
        if let some(p) = property_at(st, incdec.tgt) {
            let one = made_leaf(st, node, K.num, "1");
            return lower_property_store(checked.st, node, incdec.tgt as Dot, p, one, incdec.op == "++" ? "+" : "-", !incdec.pre)
        }
        if value_member(st, incdec.tgt) {
            let one = made_leaf(st, node, K.num, "1");
            return lower_value_store(checked.st, node, incdec.tgt as Dot, pc.typ, one, incdec.op == "++" ? "+" : "-", !incdec.pre)
        }
        checked
    } else if (k == K.opassign) {
        let assign = node as OpAssign;
        // `x op= e`: the rules live in opassign_check.
        let t = typeof_expr(st, assign.tgt);
        st = t.st;
        if let some(p) = property_at(st, assign.tgt) {
            st = const_check(st, assign.tgt, t.typ, assign.op + "=", assign.line, assign.col);
            return lower_property_store(st, node, assign.tgt as Dot, p, assign.v, assign.op, false)
        }
        // `arr += {...}` / `arr *= {...}`: a record literal is an element
        let tt: Type = t.typ;
        let vw: Type = type_node({ k: K.tnone });
        if (tt.k == K.tarr) { let arr = tt as TOf; vw = arr.of; }
        else if (tt.k == K.tarrfix) { let arr = tt as TFix; vw = arr.of; }

        // [[T]] += [x] may push a row or extend by rows. Do not
        // force x to be a scalar before resolving the overload.
        if (assign.op == "+" && assign.v.k == K.array && type_is_array(vw) && is_num_kind(arr_elem_of(vw))) {
            vw = type_node({ k: K.tnone });
        };
        // `fs += [() => x]`: each element is a callback that returns nothing
        if assign.op == "+" && assign.v.k == K.array && void_func(vw) { vw = tt }
        let v = typeof_want(st, assign.v, vw);
        let pc = place_check(v.st, assign.tgt, t.typ, assign.op + "=", assign.line, assign.col);
        st = const_check(pc.st, assign.tgt, pc.typ, assign.op + "=", assign.line, assign.col);
        if value_member(st, assign.tgt) {
            return lower_value_store(st, node, assign.tgt as Dot, pc.typ, assign.v, assign.op, false)
        }
        if let some(made) = typeof_operator_assign(st, assign, pc.typ, v.typ) { return made }
        opassign_check(st, assign, pc.typ, v.typ)
    } else if (k == K.store) {
        let store = node as Store;
        st = no_direct_ptr_from(st, store.p, store.line, store.col);
        let p = typeof_expr(st, store.p);
        if (is_readonly(p.typ)) {
            return tc_res(t_unk(), fail(p.st, "cannot modify through readonly view", store.line, store.col));
        };
        let pt: Type = p.typ;
        let pw: Type = type_node({ k: K.tnone });
        if (pt.k == K.tptr) { let ptr = pt as TPtr; pw = pointee_value(ptr.to); }
        let v = typeof_want(p.st, store.v, pw);
        st = v.st;
        if (p.typ.k == K.tptr) {
            let ptr = p.typ as TPtr;
            st = expect_value(st, v.typ, pw, store.v, "store through pointer", store.line, store.col);
            tc_res(pointee_value(ptr.to), st)
        } else if (p.typ.k == K.tunk || v.typ.k == K.tunk) {
            tc_res(t_unk(), st)
        } else {
            st = fail(st, "store target must be *T, got " + tstr(p.typ), store.line, store.col);
            tc_res(t_unk(), st)
        }
    } else if (k == K.kw_break || k == K.kw_continue) {
        let word = "break";
        if (k == K.kw_continue) { word = "continue"; };
        if (st.loops <= 0) {
            st = fail(st, "'" + word + "' outside of a loop", node.line, node.col);
        } else if (st.loop_fd != st.fdepth) {
            st = fail(st, "'" + word + "' cannot cross a function boundary", node.line, node.col);
        };
        tc_res(type_node({ k: K.tvoid }), st)
    } else if (k == K.ret) {
        let ret = node as Wrap;
        if (st.ret.k == K.tnone) {
            st = fail(st, "'return' outside of a function", ret.line, ret.col);
            tc_res(t_unk(), st)
        } else {
            if ret.e.k == K.un && (ret.e as Un).op == "fail" {
                let value = (ret.e as Un).e;
                let parts = try_parts(st.ret);
                let r = typeof_want(st, value, parts.err_payload);
                st = r.st;
                if st.ret.k == K.tinfer {
                    add_error_type((st.ret as TInfer).failures, r.typ);
                } else if parts.err.k == K.tnone {
                    st = fail(st, "'fail' requires a Result return type", ret.line, ret.col);
                } else {
                    st = expect_value(st, r.typ, parts.err_payload, value, "failure", ret.line, ret.col);
                }
                let wrapper = result_record(st, value, "error", r.typ);
                if view_rank(st.ret) { st.cu.inline_results[wrapper.eid] = true }
                lower_site(st, ret, { ...ret, e: wrapper });
                return tc_res(t_unk(), st)
            }
            let r = typeof_want(st, ret.e, st.ret);
            let rk: long = st.ret.k;
            if (rk == K.tinfer) {
                // The def's return type is still being inferred: note the
                // value's type, which typeof_def checks once the body's
                // trailing type is known. A bare `return;` returns nothing,
                // so as the body's tail it makes the def void.
                ret_note(st.ret as TInfer, r.typ, ret);
                tc_res(r.typ, r.st)
            } else {
                if rk == K.tunion && !tcompat(r.typ, st.ret) {
                    let parts = try_parts(st.ret);
                    if parts.err.k != K.tnone && converts(r.typ, parts.ok, ret.e) {
                        lower_site(r.st, ret, { ...ret, e: success_expr(r.st, ret.e, st.ret) });
                        return tc_res(st.ret, r.st)
                    }
                }
                st = expect_value(r.st, r.typ, st.ret, ret.e, "'return'", ret.line, ret.col);
                if (rk == K.tunk) { tc_res(r.typ, st) } else { tc_res(st.ret, st) }
            }
        }
    } else if (k == K.rec) {
        // Record literal { k: v, ... }: every value checked, the type is a
        // trec with field names in order.
        let rec = node as RecLit;
        let mkeys: [str] = rec.keys;
        let mvals: [Node] = rec.vals;
        if (len(mkeys) == 0) {
            // The empty literal `{}` is an empty record ({} prints as {}).
            // Under a map annotation it IS the map instead -- that adoption
            // happens in typeof_decl (and the emitter lowers it there).
            let empty: [Field] = [];
            tc_res(type_node({ k: K.trec, fields: empty }), st)
        } else {
            let fields: [Field] = [];
            let i = 0;
            let ok = true;
            while (i < len(mkeys)) {
                let mvv = mvals[i];
                let mkey = mkeys[i];
                let r = typeof_expr(st, mvv);
                st = r.st;
                if (mkey == "...") {
                    // Static spread `...obj`: the union of the two shapes
                    // (field_merge: later wins the value, first appearance
                    // keeps the position). No dynamic shape is involved.
                    if (r.typ.k == K.trec) {
                        let record = r.typ as TRec;
                        let sfs: [Field] = record.fields;
                        sfs.foreach((sf) => {
                            fields = field_merge(fields, sf.name, sf.typ);
                        });
                    } else if (r.typ.k == K.tunk || r.typ.k == K.tnone || r.typ.k == K.tname) {
                        // poison quietly (tcompat law)
                        ok = false;
                    } else {
                        st = fail(st, "'...' spread needs a record, got " + tstr(r.typ), rec.line, rec.col);
                        ok = false;
                    };
                } else if (r.typ.k == K.tnone) {
                    // unannotated value shape (tcompat law): the missing
                    // annotation errors once at its own site; don't cascade
                    // here, but poison the record so uses don't mistype.
                    ok = false;
                } else if (r.typ.k == K.tname) {
                    ok = false;
                } else if (!is_value_type(r.typ)) {
                    st = fail(st, "record field '" + mkey + "' has unsupported type " + tstr(r.typ), rec.line, rec.col);
                    ok = false;
                }
                if (mkey == "...") {
                } else {
                    fields = field_merge(fields, mkey, r.typ);
                };
                i++;
            };
            if (ok) {
                tc_res(type_node({ k: K.trec, fields: fields }), st)
            } else {
                tc_res(t_unk(), st)
            }
        }
    } else if (k == K.map) {
        let map = node as RecLit;
        let gkeys: [str] = map.keys;
        let gvals: [Node] = map.vals;
        let gok = true;
        let gi = 0;
        let gt: Type = t_unk();
        while (gi < len(gvals)) {
            let gk: str = gkeys[gi];
            let gr = typeof_expr(st, gvals[gi]);
            st = gr.st;
            if (gk == "...") {
                st = fail(st, "'...' spread is record-only (a map literal takes key: value entries)", map.line, map.col);
                gok = false;
            } else if (gi == 0) {
                gt = gr.typ;
            } else {
                st = expect_value(st, gr.typ, gt, gvals[gi], "map value", map.line, map.col);
            };
            gi++;
        };
        if (gok) {
            tc_res(map_type_of(gt), st)
        } else {
            tc_res(t_unk(), st)
        }
    } else if (k == K.setlit) {
        let sl = node as ArrLit;
        let elems: [Node] = sl.elems;
        if (len(elems) == 0) {
            tc_res(type_node({ k: K.tset, of: t_free() }), st)
        } else {
            let er = typeof_expr(st, elems[0]);
            st = er.st;
            let et = er.typ;
            if (et.k != K.tunk && !is_hash_key(et)) {
                st = fail(st, "set element type " + tstr(et) + " is not hashable", sl.line, sl.col);
            };
            for i in 1..len(elems) {
                let ri = typeof_want(st, elems[i], et);
                st = expect_value(ri.st, ri.typ, et, elems[i], "set element", sl.line, sl.col);
            };
            tc_res(type_node({ k: K.tset, of: et }), st)
        }
    } else if (k == K.dot) {
        let dot = node as Dot;
        let dobj = dot.obj;
        let dkey = dot.key;
        tc_dotbase = dobj.k == K.id;
        let r = typeof_expr(st, dobj);
        if (json_receiver(st, r.typ)) {
            json_site(st, node, type_node({ k: K.tstr }));
            return tc_res(type_node({ k: K.topt, of: st.json.value }), r.st);
        };
        if let some(p) = property_of(r.typ, dkey, dot.line) {
            if p.getter == "" {
                return tc_res(t_unk(), fail(r.st, "property '" + dkey + "' is write-only", dot.line, dot.col))
            }
            lower_site(r.st, dot, property_call(r.st, dot, p, dobj, []));
            return tc_res(p.typ, r.st)
        }
        typeof_field(r.st, r.typ, dkey, dot.line, dot.col)
    } else if (k == K.func) {
        let func = node as Func;
        // Anonymous function literal in expression position. Check the body
        // like a named def would be, and give the expression its tfunc type;
        // the emitter closure-converts it with a generated label.
        let ra = typeof_def(st, "", func, func.line, func.col, func.line, func.col, false);
        tc_res(ra.typ, ra.st)
    } else if (k == K.arrrep) {
        let rep = node as ArrRep;
        // [v; n]: n stack slots filled with v (the native array form)
        let r = typeof_expr(st, rep.v);
        st = r.st;
        if (!is_value_type(r.typ)) {
            st = fail(st, "array element type " + tstr(r.typ) + " is unsupported in native mode", rep.line, rep.col);
            tc_res(t_unk(), st)
        } else {
            // n is a literal from 0 to 2^31 - 1 (parser.y size_lit)
            tc_res(type_node({ k: K.tarrfix, of: r.typ, n: rep.n }), st)
        }
    } else if (k == K.index) {
        let index = node as Index;
        if (index.arr.k == K.id && !flow_known(index.arr)) {
            let id = index.arr as Leaf;
            let got = lookup(st.bindings, id.v);
            facts.checked_set_type(st.cu, id, got.typ);
            if (got.kind == "") {
                st = fail(st, "undefined variable '" + id.v + "'", index.line, index.col);
                tc_res(t_unk(), st)
            } else if (json_receiver(st, got.typ)) {
                json_subscript(st, index)
            } else if (unfold(got.typ).k in [K.tarrfix, K.tarr, K.tview]) {
                st = check_visible(st, got, id.v, index.line, index.col);
                let r = typeof_expr(st, index.idx);
                st = r.st;
                st = expect_type(st, r.typ, type_node({ k: K.tlong }), "array index", index.line, index.col);
                let elem = arr_elem_of(unfold(got.typ));
                tc_res(elem, st)
            } else if (unfold(got.typ).k == K.tmap) {
                // m[k]: the key must match K; a read is ALWAYS optional --
                // V? for any V (none when the key is missing).
                st = check_visible(st, got, id.v, index.line, index.col);
                let map = unfold(got.typ) as TMap;
                let r = typeof_expr(st, index.idx);
                st = r.st;
                st = expect_value(st, r.typ, map.key, index.idx, "map key", index.line, index.col);
                tc_res(type_node({ k: K.topt, of: map.of }), st)
            } else if (unfold(got.typ).k == K.tstr) {
                // s[i]: the byte at i (trapped when out of bounds)
                st = check_visible(st, got, id.v, index.line, index.col);
                let r = typeof_expr(st, index.idx);
                st = r.st;
                st = expect_type(st, r.typ, type_node({ k: K.tlong }), "string index", index.line, index.col);
                tc_res(type_node({ k: K.tbyte }), st)
            } else if (unfold(got.typ).k == K.tunk || unfold(got.typ).k == K.tnone || unfold(got.typ).k == K.tname) {
                st = (typeof_expr(st, index.idx)).st;
                tc_res(t_unk(), st)
            } else {
                st = fail(st, "cannot index " + tstr(got.typ) + " (only arrays and maps)", index.line, index.col);
                tc_res(t_unk(), st)
            }
        } else {
            // Any expression of array type: `grid[0][1]`, `rec.v[i]`,
            // `f()[i]`. The base runs once at runtime; its static type
            // carries the element type.
            let barr = index.arr;
            let br = typeof_expr(st, barr);
            st = br.st;
            if (json_receiver(st, br.typ)) { return json_subscript(st, index); };
            if (unfold(br.typ).k in [K.tarrfix, K.tarr, K.tview]) {
                let ri = typeof_expr(st, index.idx);
                st = ri.st;
                st = expect_type(st, ri.typ, type_node({ k: K.tlong }), "array index", index.line, index.col);
                let elem = arr_elem_of(unfold(br.typ));
                tc_res(elem, st)
            } else if (unfold(br.typ).k == K.tmap) {
                let map = unfold(br.typ) as TMap;
                let ri = typeof_expr(st, index.idx);
                st = ri.st;
                st = expect_value(st, ri.typ, map.key, index.idx, "map key", index.line, index.col);
                tc_res(type_node({ k: K.topt, of: map.of }), st)
            } else if (unfold(br.typ).k == K.tstr) {
                let ri = typeof_expr(st, index.idx);
                st = ri.st;
                st = expect_type(st, ri.typ, type_node({ k: K.tlong }), "string index", index.line, index.col);
                tc_res(type_node({ k: K.tbyte }), st)
            } else if (unfold(br.typ).k == K.tunk || unfold(br.typ).k == K.tnone || unfold(br.typ).k == K.tname) {
                // poison quietly (tcompat law) — the missing annotation
                // reports at its own site.
                st = (typeof_expr(st, index.idx)).st;
                tc_res(t_unk(), st)
            } else if (unfold(br.typ).k == K.tvoid && (barr.k == K.kw_if || barr.k == K.block)) {
                st = fail(st, "cannot index this '" + ktag(barr.k) + "', which has no value: add a ';' after it to make it a statement", index.line, index.col);
                tc_res(t_unk(), st)
            } else {
                st = fail(st, "cannot index " + tstr(br.typ) + " (only arrays and maps)", index.line, index.col);
                tc_res(t_unk(), st)
            }
        }
    } else if (k == K.slice) {
        let slice = node as Slice;
        // arr[lo:hi] -> a new array of the same element type. Missing
        // bounds default to 0 / len; the result is always a heap [T],
        // even when slicing a fixed [T; N].
        let sr = typeof_expr(st, slice.arr);
        st = sr.st;
        let slo: Node = slice.lo;
        let shi: Node = slice.hi;
        if (slo.k == K.void) { } else {
            let rl = typeof_expr(st, slo);
            st = expect_type(rl.st, rl.typ, type_node({ k: K.tlong }), "slice start", slice.line, slice.col);
        };
        if (shi.k == K.void) { } else {
            let rh = typeof_expr(st, shi);
            st = expect_type(rh.st, rh.typ, type_node({ k: K.tlong }), "slice end", slice.line, slice.col);
        };
        if (sr.typ.k == K.tarr) {
            let arr = sr.typ as TOf;
            tc_res(type_node({ k: K.tarr, of: arr.of }), st)
        } else if (sr.typ.k == K.tarrfix) {
            let arr = sr.typ as TFix;
            tc_res(type_node({ k: K.tarr, of: arr.of }), st)
        } else if (sr.typ.k == K.tstr) {
            // s[lo:hi] -> the substring (bounds clamped, like an array slice)
            tc_res(type_node({ k: K.tstr }), st)
        } else if (sr.typ.k == K.tunk) {
            tc_res(t_unk(), st)
        } else {
            st = fail(st, "cannot slice " + tstr(sr.typ) + " (only arrays)", slice.line, slice.col);
            tc_res(t_unk(), st)
        }
    } else if (k == K.dotassign) {
        let assign = node as DotAssign;
        // s.f = v — in-place record field write. The object may be a plain
        // variable (`id` arm) or any record-valued expression (`a[0].f`,
        // `x.y.f` — else arm); the field must exist in its static shape
        // (checked at the record literal / annotation site).
        if (assign.obj.k == K.id && !flow_known(assign.obj)) {
            let id = assign.obj as Leaf;
            let got = lookup(st.bindings, id.v);
            st = const_store_typed(st, assign.obj, got.typ, assign.line, assign.col);
            facts.checked_set_type(st.cu, id, got.typ);
            // The assignment shares the receiver's start position. As for a
            // general receiver expression, index the id before its member.
            if tc_index { tci_note(id, unfold(got.typ)) }
            if let some(p) = property_of(got.typ, assign.key, assign.line) {
                return property_assign(st, assign, p)
            }
            if (got.kind == "") {
                st = fail(st, "undefined variable '" + id.v + "'", assign.line, assign.col);
                tc_res(t_unk(), st)
            } else if (unfold(got.typ).k == K.trec) {
                let ft = trec_field_type(unfold(got.typ), assign.key);
                if (ft.k == K.tnone) {
                    st = fail(st, "record has no field '" + assign.key + "'", assign.line, assign.col);
                    tc_res(t_unk(), st)
                } else {
                    let v = typeof_want(st, assign.v, ft);
                    st = v.st;
                    st = expect_value(st, v.typ, ft, assign.v, "record field '" + assign.key + "'", assign.line, assign.col);
                    tc_res(ft, st)
                }
            } else if (pack_of(got.typ).k == K.tpack) {
                dotassign_pack(st, pack_of(got.typ), assign)
            } else if (unfold(got.typ).k == K.tunion) {
                dotassign_union(st, unfold(got.typ), assign)
            } else if (unfold(got.typ).k == K.tmap) {
                dotassign_map(st, unfold(got.typ), assign)
            } else {
                st = fail(st, "cannot field-assign " + tstr(got.typ) + " (only records)", assign.line, assign.col);
                tc_res(t_unk(), st)
            }
        } else {
            // General object (`a[0].f = v`, `x.y.f = v`): the object
            // expression's static type must be a record with the field.
            let obr = typeof_expr(st, assign.obj);
            st = const_store_typed(obr.st, assign.obj, obr.typ, assign.line, assign.col);
            if let some(p) = property_of(obr.typ, assign.key, assign.line) {
                return property_assign(st, assign, p)
            }
            if (obr.typ.k == K.trec) {
                let ft = trec_field_type(obr.typ, assign.key);
                if (ft.k == K.tnone) {
                    st = fail(st, "record has no field '" + assign.key + "'", assign.line, assign.col);
                    tc_res(t_unk(), st)
                } else {
                    let v = typeof_want(st, assign.v, ft);
                    st = v.st;
                    st = expect_value(st, v.typ, ft, assign.v, "record field '" + assign.key + "'", assign.line, assign.col);
                    tc_res(ft, st)
                }
            } else if (pack_of(obr.typ).k == K.tpack) {
                dotassign_pack(st, pack_of(obr.typ), assign)
            } else if (obr.typ.k == K.tunion) {
                dotassign_union(st, obr.typ, assign)
            } else if (obr.typ.k == K.tmap) {
                dotassign_map(st, obr.typ, assign)
            } else {
                st = fail(st, "cannot field-assign " + tstr(obr.typ) + " (only records)", assign.line, assign.col);
                tc_res(t_unk(), st)
            }
        }
    } else if (k == K.idxassign) {
        let assign = node as IdxAssign;
        if (assign.arr.k == K.id && !flow_known(assign.arr)) {
            let id = assign.arr as Leaf;
            let got = lookup(st.bindings, id.v);
            st = const_store_typed(st, assign.arr, got.typ, assign.line, assign.col);
            facts.checked_set_type(st.cu, id, got.typ);
            if (got.kind == "") {
                st = fail(st, "undefined variable '" + id.v + "'", assign.line, assign.col);
                tc_res(t_unk(), st)
            } else if (unfold(got.typ).k in [K.tarrfix, K.tarr, K.tview]) {
                st = check_visible(st, got, id.v, assign.line, assign.col);
                let ix = typeof_expr(st, assign.idx);
                st = ix.st;
                st = expect_type(st, ix.typ, type_node({ k: K.tlong }), "array index", assign.line, assign.col);
                let elem = arr_elem_of(unfold(got.typ));
                st = view_store_check(st, unfold(got.typ), assign);
                let v = typeof_want(st, assign.v, elem);
                st = v.st;
                st = expect_value(st, v.typ, elem, assign.v, "array element", assign.line, assign.col);
                tc_res(elem, st)
            } else if (unfold(got.typ).k == K.tmap) {
                let map = unfold(got.typ) as TMap;
                // m[k] = v: the key matches K and the value V (the store is
                // in place -- every alias of the map sees it).
                st = check_visible(st, got, id.v, assign.line, assign.col);
                let ix = typeof_expr(st, assign.idx);
                st = ix.st;
                st = expect_value(st, ix.typ, map.key, assign.idx, "map key", assign.line, assign.col);
                let v = typeof_want(st, assign.v, map.of);
                st = v.st;
                st = expect_value(st, v.typ, map.of, assign.v, "map value", assign.line, assign.col);
                tc_res(map.of, st)
            } else {
                st = fail(st, "cannot index " + tstr(got.typ) + " (only arrays and maps)", assign.line, assign.col);
                tc_res(t_unk(), st)
            }
        } else {
            // General base (`grid[0][1] = v`, `rec.v[i] = v`): the base
            // expression's static type must be an array of the value type.
            let br = typeof_expr(st, assign.arr);
            st = const_store_typed(br.st, assign.arr, br.typ, assign.line, assign.col);
            if (unfold(br.typ).k in [K.tarrfix, K.tarr, K.tview]) {
                let ix = typeof_expr(st, assign.idx);
                st = ix.st;
                st = expect_type(st, ix.typ, type_node({ k: K.tlong }), "array index", assign.line, assign.col);
                let elem = arr_elem_of(unfold(br.typ));
                st = view_store_check(st, unfold(br.typ), assign);
                let v = typeof_want(st, assign.v, elem);
                st = v.st;
                st = expect_value(st, v.typ, elem, assign.v, "array element", assign.line, assign.col);
                tc_res(elem, st)
            } else if (unfold(br.typ).k == K.tmap) {
                let map = unfold(br.typ) as TMap;
                let ix = typeof_expr(st, assign.idx);
                st = ix.st;
                st = expect_value(st, ix.typ, map.key, assign.idx, "map key", assign.line, assign.col);
                let v = typeof_want(st, assign.v, map.of);
                st = v.st;
                st = expect_value(st, v.typ, map.of, assign.v, "map value", assign.line, assign.col);
                tc_res(map.of, st)
            } else if (unfold(br.typ).k == K.tunk || unfold(br.typ).k == K.tnone || unfold(br.typ).k == K.tname) {
                // poison quietly (tcompat law) — the missing annotation
                // reports at its own site.
                st = (typeof_expr(st, assign.idx)).st;
                st = (typeof_expr(st, assign.v)).st;
                tc_res(t_unk(), st)
            } else {
                st = fail(st, "cannot index " + tstr(br.typ) + " (only arrays and maps)", assign.line, assign.col);
                tc_res(t_unk(), st)
            }
        }
    } else if (k == K.array) {
        let array = node as ArrLit;
        let elems: [Node] = array.elems;
        if (len(elems) == 0) {
            tc_res(type_node({ k: K.tarr, of: t_free() }), st)
        } else {
            let r0 = typeof_expr(st, elems[0]);
            st = r0.st;
            if (r0.typ.k == K.tnone) {
                tc_res(type_node({ k: K.tarr, of: t_unk() }), st)
            } else if (r0.typ.k == K.tname) {
                tc_res(type_node({ k: K.tarr, of: t_unk() }), st)
            } else if (r0.typ.k != K.tunk && t_poisoned(r0.typ)) {
                // An empty first row can contain a free type without errors.
                // Later rows still need checking and their own expression facts.
                if len(st.errors) == 0 {
                    for i in 1..len(elems) { st = typeof_expr(st, elems[i]).st }
                }
                // A nested literal that already reported its own error: its
                // type is [[<error>]], and checking later elements against it
                // would only echo that error back. Report once, here.
                tc_res(type_node({ k: K.tarr, of: r0.typ }), st)
            } else if (!is_value_type(r0.typ)) {
                st = fail(st, "array element type " + tstr(r0.typ) + " is unsupported in native mode", array.line, array.col);
                tc_res(t_unk(), st)
            } else {
                let i = 1;
                let elt = r0.typ;
                while (i < len(elems)) {
                    let r = typeof_expr(st, elems[i]);
                    st = r.st;
                    if (elt.k == K.tunk) {
                        if (r.typ.k == K.tlong) { elt = r.typ; }
                        if (r.typ.k == K.tbool) { elt = r.typ; }
                        if (r.typ.k == K.tstr) { elt = r.typ; }
                    } else {
                        st = expect_value(st, r.typ, elt, elems[i], "array element", array.line, array.col);
                    };
                    i++;
                };
                tc_res(type_node({ k: K.tarr, of: elt }), st)
            }
        }
    } else if (k == K.char) {
        tc_res(type_node({ k: K.tbyte }), st)
    } else {
        st = fail(st, "'" + ktag(k) + "' is not a supported expression form", node.line, node.col);
        tc_res(t_unk(), st)
    }
};

// `T` / `{f: v}` pattern test: the subject must be a record or a union,
// and the pattern must be able to match one of its members.
def typeof_rectest(st: TcSt, node: Narrow) -> TcRes {
    let r = typeof_expr(st, node.e);
    if r.typ.k == K.tunion && view_rank(r.typ) { st.cu.saw_view_cases = true }
    st = r.st;
    node.typ = pattern_case(r.typ, node.typ);
    let t = node.typ;
    let s = pat_subject(r.typ, t);
    let unknown = (t.k == K.tunion ? (t as TList).ts : [t]).find(m => m.k == K.tname);
    if unknown != none {
        let name = (unknown! as TName).name;
        st = of_enum(r.typ) ? fail(st, tstr(r.typ) + " has no case '" + name + "'" + case_list(r.typ), node.line, node.col)
            : fail(st, "unknown type '" + name + "'", node.line, node.col);
        return tc_res(type_node({ k: K.tbool }), st)
    }
    let sk: long = s.k;
    let tu = unfold(t);
    let tk: long = tu.k;
    if (tk == K.tunk) {
        // an alias that stands for no type (rename.y reported it)
    } else if (is_prim_type(tu)) {
        if (sk == K.tunk) {
        } else if (sk == K.tunion) {
            if (!pattern_fits(s, t)) {
                st = fail(st, "pattern type " + tstr(t) + " can never match " + tstr(s), node.line, node.col);
            };
        } else if (sk == K.trec) {
            st = fail(st, "match pattern type " + tstr(t) + " is not a record type", node.line, node.col);
        } else if (sk == K.topt) {
            // `if let long n = v`: the subject is an option, so the test is
            // the option's own and the type is its payload's.
            let inner = scalar_pat_narrow(s);
            let iu = unfold(inner);
            if (iu.k != K.tunk && !tcompat(iu, t) && !teq(iu, t)) {
                st = fail(st, "pattern type " + tstr(t) + " can never match " + tstr(s), node.line, node.col);
            };
        } else {
            if (!pattern_fits(s, t)) {
                st = fail(st, "pattern type " + tstr(t) + " can never match " + tstr(s), node.line, node.col);
            };
        };
    } else if tk == K.tunion {
        let ms = sk == K.tunion ? union_parts(s) : [s];
        for m in union_parts(tu) {
            if !ms.some(e => teq(e, m)) { st = fail(st, "pattern type " + tstr(m) + " can never match " + tstr(s), node.line, node.col) }
        }
    } else if (tk == K.tarr || tk == K.tmap) && sk == K.tunion {
        if union_member(s, t).k == K.tnone { st = fail(st, "pattern type " + tstr(t) + " can never match " + tstr(s), node.line, node.col) }
    } else if (tk != K.trec && tk != K.tpat) {
        st = fail(st, "match pattern type " + tstr(t) + " is not a record or primitive type", node.line, node.col);
    } else if (sk == K.tunk) {
    } else if (sk == K.trec || sk == K.tunion) {
        if (tk == K.tpat) {
            let names = (tu as TPat).names;
            if len(names) > 0 && names[0] == "$0" && sk == K.trec && !rec_has_names(s, names) {
                st = fail(st, "a pattern of " + len(names) as str + " values can never match " + tstr(s), node.line, node.col)
            } else if ((narrow_type(s, t)).k == K.tunk) {
                st = fail(st, "no record in " + tstr(s) + " has the fields of pattern " + tstr(t), node.line, node.col);
            }
        } else if (!pattern_fits(s, t)) {
            st = fail(st, "pattern type " + tstr(t) + " can never match " + tstr(s), node.line, node.col);
        }
    } else {
        let there = sk == K.topt && unfold((s as TOf).of).k == K.tunion;
        st = fail(st, "cannot match a record pattern against " + tstr(s) + (there ? "; check that it is there first (`x && x is T`)" : ""), node.line, node.col);
    };
    tc_res(type_node({ k: K.tbool }), st)
};

// The type a pattern names in a value of type s. A case may go without its
// enum, and then comes before another type of that name.
def pattern_case(s: Type, t: Type) -> Type {
    if t.k == K.tunion && type_identity(t) == "" && (t as TList).ts.some(m => m.k == K.tname) {
        return type_node({ k: K.tunion, ts: (t as TList).ts.map(m => pattern_case(s, m)) })
    }
    let u = unfold(s);
    let of = u.k == K.topt ? unfold((u as TOf).of) : u;
    if of.k != K.tunion && of.k != K.trec { return t }
    let name = t.k == K.tname ? (t as TName).name : "";
    if name == "" && of.k == K.tunion && of_enum(of) && !pattern_fits(of, t) { name = type_identity(t) }
    if name == "" { return t }
    name = name[last_index_of(name, ".") + 1:];
    let found = of.k == K.trec ? (of_enum(of) && case_name(of) == name ? of : t) : enum_case(of, name);
    found.k == K.tnone ? t : found
}

// The type a pattern is tested against. A record pattern on an option whose
// payload is a record tests the payload (`if let Lvl c = o`, `o: Lvl?`: the
// option's own none test, then the record), as a scalar pattern does
// (scalar_pat_narrow); any other subject is itself.
def pat_subject(s: Type, t: Type) -> Type {
    let su = unfold(s);
    if (su.k == K.topt && !is_prim_type(unfold(t))) {
        let inner = scalar_pat_narrow(su);
        if (unfold(inner).k == K.trec) { unfold(inner) } else { s }
    } else {
        s
    }
};

def scalar_pat_narrow(s: Type) -> Type {
    let u = unfold(s);
    if (u.k == K.topt) { let opt = u as TOf; opt.of } else { s }
};

// The record type t is the subject s (a record) or one of its members (a
// union): membership is exact.
def pattern_fits(s: Type, t: Type) -> bool {
    let sk: long = s.k;
    if (sk == K.tunion) {
        (union_member(s, t)).k != K.tnone
    } else {
        teq(s, t)
    }
};

def typeof_narrow(st: TcSt, node: Narrow) -> TcRes {
    // errors about the pattern itself are reported once, by its rectest
    let r = typeof_expr(st, node.e);
    if r.typ.k == K.tunion && view_rank(r.typ) { st.cu.saw_view_cases = true }
    node.typ = pattern_case(r.typ, node.typ);
    let t = node.typ;
    let tu = unfold(t);
    let tk: long = tu.k;
    if (is_prim_type(tu)) {
        // The PATTERN's type is what is bound, not the subject's: for a union
        // subject (a primitive member is boxed in a hidden one-field record) the
        // member is `long`, and for an option subject the payload is. Taking
        // the subject instead would bind the whole union.
        tc_res(tu, r.st)
    } else if (tk == K.trec || tk == K.tpat) {
        let ps = pat_subject(r.typ, t);
        let bound = narrow_type(ps, t);
        let mem = unfold(ps).k == K.tunion && tk != K.tpat ? union_member(unfold(ps), t) : ps;
        if mem.k == K.trec && view_rank(ps) { bound = mem; }
        let ro = is_readonly(r.typ) || is_readonly(ps) || is_readonly(bound) || (mem.k != K.tnone && is_readonly(mem));
        tc_res(ro ? read_view(bound) : bound, r.st)
    } else if tk == K.tarr || tk == K.tmap || tk == K.tset {
        let ps = pat_subject(r.typ, t);
        let mem = unfold(ps).k == K.tunion ? union_member(unfold(ps), t) : ps;
        let ro = is_readonly(r.typ) || is_readonly(ps) || (mem.k != K.tnone && is_readonly(mem));
        tc_res(ro ? read_view(tu) : tu, r.st)
    } else {
        tc_res(t_unk(), r.st)
    }
};

// Where a match without a `_` arm ends: check_match_arms says what gets here.
def typeof_matchend(st: TcSt, node: Wrap) -> TcRes { tc_res(t_unk(), typeof_expr(st, node.e).st) };

// a[lo:hi] = src: a is an array, src an array of the same element type.
def typeof_sliceassign(st: TcSt, node: SliceAssign) -> TcRes {
    let ar = typeof_expr(st, node.arr);
    st = const_store_typed(ar.st, node.arr, ar.typ, node.line, node.col);
    let slo = node.lo;
    let shi = node.hi;
    if (!(slo.k == K.void)) {
        let rl = typeof_expr(st, slo);
        st = expect_type(rl.st, rl.typ, { k: K.tlong }, "slice start", node.line, node.col);
    };
    if (!(shi.k == K.void)) {
        let rh = typeof_expr(st, shi);
        st = expect_type(rh.st, rh.typ, { k: K.tlong }, "slice end", node.line, node.col);
    };
    let at = ar.typ;
    let vr = typeof_want(st, node.v, at);
    st = vr.st;
    let vt = vr.typ;
    let akk: long = at.k;
    let vkk: long = vt.k;
    if (akk == K.tarr || akk == K.tarrfix) {
        if (vkk == K.tarr || vkk == K.tarrfix) {
            let ae: Type = t_unk();
            let ve: Type = t_unk();
            ae = arr_elem_of(at);
            ve = arr_elem_of(vt);
            if (!(teq(ve, ae))) {
                st = fail(st, "slice assignment: cannot store " + tstr(vt) + " into " + tstr(at), node.line, node.col);
            };
        } else if (vkk == K.tunk) {
        } else {
            st = fail(st, "slice assignment needs an array on the right, got " + tstr(vt), node.line, node.col);
        };
    } else if (akk == K.tstr) {
        st = fail(st, "cannot assign to a slice of str (strings are immutable)", node.line, node.col);
    } else if (akk == K.tunk) {
    } else {
        st = fail(st, "cannot slice-assign " + tstr(at) + " (only arrays)", node.line, node.col);
    };
    tc_res(type_node({ k: K.tvoid }), st)
};

// The tpack under t: t itself, or the target of a pointer to one. Anything else
// answers some node that is not a tpack (callers test `.k == K.tpack`), so the
// common case, a field of an ordinary record, allocates nothing.
def pack_of(t: Type) -> Type {
    let u = unfold(t);
    if (u.k == K.tpack) { u }
    else if (u.k == K.tptr || u.k == K.tmmio) {
        let p = u as TPtr;
        let v = unfold(p.to);
        if (v.k == K.tpack) { v } else { u }
    } else { u }
};

// A value record shares the field-layout machinery with packed records,
// never their address semantics. A recursive reference is not a value.
def is_value_record(t: Type) -> bool {
    t.k == K.tpack && (t as TPack).bk < 0
}

def inline_value(t: Type) -> bool {
    is_value_record(t) || view_rank(t) > 0
}

// A pack converts to a pointer to an identical pack: the same address.
def pack_to_ptr_ok(got: Type, want: Type) -> bool {
    if (want.k == K.tptr && !is_value_record(got)) {
        let wp = want as TPtr;
        teq(unfold(wp.to), got)
    } else { false }
};

// ... and a pointer to an identical pack converts back to the pack.
def ptr_to_pack_ok(got: Type, want: Type) -> bool {
    if (got.k == K.tptr && !is_value_record(want)) {
        let gp = got as TPtr;
        teq(unfold(gp.to), want)
    } else { false }
};

// Bytes a scalar field takes in memory; -1 when the type cannot be one.
def pack_scalar_size(t: Type) -> long {
    let u = unfold(t);
    if (u.k == K.tint) { let ti = u as TInt; ti.w }
    else if (u.k == K.tbyte || u.k == K.tbool) { 1 }
    else if (u.k == K.tf32) { 4 }
    else if (u.k == K.tlong || u.k == K.tfloat || u.k == K.tptr) { 8 }
    else { -1 }
};

def pack_field_size(t: Type) -> long {
    let u = unfold(t);
    if (u.k == K.tpack) { pack_size(u) }
    else if (u.k == K.tarrfix) {
        let a = u as TFix;
        let es = pack_scalar_size(a.of);
        if (es < 0) { -1 } else { es * a.n }
    }
    else { pack_scalar_size(u) }
};

// Scalars are naturally aligned. Every value (including a nested one)
// starts on a word boundary and occupies a whole number of words.
def aligned_at(n: long, alignment: long) -> long {
    (n + alignment - 1) & -alignment
}

def value_align(t: Type) -> long {
    is_value_record(t) ? 8 : pack_scalar_size(t)
}

// Bytes of a packed record or bitmap; -1 when a field cannot live in one.
def pack_size(t: Type) -> long {
    let pk = t as TPack;
    if (pk.bk > 0) { pk.bk } else {
        let fs: [Field] = pk.fields;
        let n = 0;
        let ok = true;
        for i in 0..len(fs) {
            let ft = fs[i].typ;
            if pk.bk < 0 {
                let alignment = value_align(ft);
                if ft.k == K.tref || alignment < 1 { return -1 }
                n = aligned_at(n, alignment);
            }
            let s = pack_field_size(ft);
            if (s < 0) { ok = false; } else { n = n + s; };
        };
        if !ok { -1 } else if pk.bk < 0 { aligned_at(n, 8) } else { n }
    }
};

// Where field `key` starts: a byte offset, or for a bitmap a bit offset. -1 when
// there is no such field (`_` is padding, never a field).
def pack_offset(t: Type, key: str) -> long {
    let pk = t as TPack;
    let fs: [Field] = pk.fields;
    let at = 0;
    let found = -1;
    for i in 0..len(fs) {
        let f = fs[i];
        let fname: str = f.name;
        if pk.bk < 0 { at = aligned_at(at, value_align(f.typ)); }
        if (found < 0 && fname == key && key != "_") { found = at; };
        if (pk.bk > 0) { let bi = f.typ as TInt; at = at + bi.w; }
        else { at = at + pack_field_size(f.typ); };
    };
    found
};

// The declared type of field `key` (tnone when missing).
def pack_ftype(t: Type, key: str) -> Type {
    let pk = t as TPack;
    let fs: [Field] = pk.fields;
    let out: Type = type_node({ k: K.tnone });
    for i in 0..len(fs) {
        let f = fs[i];
        let fname: str = f.name;
        if (fname == key && key != "_") { out = f.typ; };
    };
    out
};

// What reading field `ft` of pack `t` gives: a number or bool for a scalar or a bit
// field, the address (a view) for a nested pack, a pointer for a fixed array.
def pack_value_type(t: Type, ft: Type) -> Type {
    let pk = t as TPack;
    if (pk.bk > 0) {
        let bi = ft as TInt;
        if (bi.w == 1) { type_node({ k: K.tbool }) } else { type_node({ k: K.tlong }) }
    } else {
        let u = unfold(ft);
        if (u.k == K.tint) { pointee_value(u) }
        else if (u.k == K.tarrfix) { let a = u as TFix; type_node({ k: K.tptr, to: a.of }) }
        else { u }
    }
};

// Check the graph before asking for offsets. In particular do not unfold
// a back edge and then try to compute the size of the same record again.
def value_bad(t: Type, path: str) -> str {
    let fields = (t as TPack).fields;
    if !len(fields) { return "value records require at least one field" }
    for f in fields {
        let key = path + f.name;
        if f.name == "_" { return "value records do not support explicit padding" }
        if f.typ.k == K.tref { return "recursive value layout at field '" + key + "'" }
        if is_value_record(f.typ) {
            let bad = value_bad(f.typ, key + ".");
            if bad != "" { return bad }
        } else if f.typ.k == K.tptr || pack_scalar_size(f.typ) <= 0 {
            return "value field '" + key + "' cannot contain " + tstr(f.typ) + " (use a scalar or another value record)"
        }
    }
    if pack_size(t) > 1024 { return "value record exceeds 1024 bytes" }
    ""
}

// "" when every field fits in a packed record, else why not.
def pack_bad(t: Type) -> str {
    if is_value_record(t) { return value_bad(t, "") }
    let pk = t as TPack;
    let out = "";
    if (pk.bk == 0) {
        let fs: [Field] = pk.fields;
        for i in 0..len(fs) {
            let f = fs[i];
            let fname: str = f.name;
            if (out == "" && pack_field_size(f.typ) < 0) {
                out = "field '" + fname + "' of type " + tstr(f.typ) + " cannot live in a packed record (integers, bool, float, pointers, fixed arrays of those, and other packed records can)";
            };
        };
    };
    out
};

def typeof_pack_field(st: TcSt, pk: Type, key: str, line: long, col: long) -> TcRes {
    let bad = pack_bad(pk);
    let ft = pack_ftype(pk, key);
    if (bad != "") {
        st = fail(st, "packed record: " + bad, line, col);
        tc_res(t_unk(), st)
    } else if (ft.k == K.tnone) {
        st = fail(st, "packed record has no field '" + key + "'", line, col);
        tc_res(t_unk(), st)
    } else {
        tc_res(pack_value_type(pk, ft), st)
    }
};

// obj.key = v on a packed record: a scalar or a bit field only -- a nested pack
// or an array is written through its own fields.
def dotassign_pack(st: TcSt, pk: Type, assign: DotAssign) -> TcRes {
    let mmio = base_type(st, assign.obj).k == K.tmmio;
    let bad = mmio ? mmio_bad(pk) : pack_bad(pk);
    let ft = pack_ftype(pk, assign.key);
    if (bad != "") {
        st = fail(st, "packed record: " + bad, assign.line, assign.col);
        tc_res(t_unk(), st)
    } else if (ft.k == K.tnone) {
        st = fail(st, "packed record has no field '" + assign.key + "'", assign.line, assign.col);
        tc_res(t_unk(), st)
    } else {
        let vt = pack_value_type(pk, ft);
        if ((vt.k == K.tpack && !is_value_record(vt)) || unfold(ft).k == K.tarrfix) {
            st = fail(st, "cannot assign the whole of field '" + assign.key + "' (" + tstr(ft) + "): write its parts", assign.line, assign.col);
            tc_res(t_unk(), st)
        } else {
            let v = typeof_want(st, assign.v, vt);
            st = v.st;
            st = expect_value(st, v.typ, vt, assign.v, "packed field '" + assign.key + "'", assign.line, assign.col);
            if is_value_record(pk) && assign.obj.k != K.id {
                let place: Dot = { eid: facts.fresh_eid(st.cu), k: K.dot, obj: assign.obj, key: assign.key,
                    line: assign.line, col: assign.col, nline: assign.nline, ncol: assign.ncol };
                return lower_value_store(st, assign, place, vt, assign.v, "", false)
            }
            tc_res(vt, st)
        }
    }
};

// A record literal where a packed record is expected: fields by name, in any
// order, the rest zero; a nested pack or bitmap is a literal in turn.
def typeof_packlit(st: TcSt, node: Node, target: Type) -> TcRes {
    let lit = node as RecLit;
    if is_value_record(target) { st.cu.inline_results[node.eid] = true }
    let bad = pack_bad(target);
    if (bad != "") {
        st = fail(st, "packed record: " + bad, lit.line, lit.col);
    };
    let seen: [str] = [];
    let keys: [str] = lit.keys;
    let vals: [Node] = lit.vals;
    for i in 0..len(keys) {
        let key: str = keys[i];
        let val: Node = vals[i];
        let ft = pack_ftype(target, key);
        if (key == "...") {
            st = fail(st, "a packed record literal cannot spread", lit.line, lit.col);
        } else if (key in seen) {
            st = fail(st, "field '" + key + "' is given twice", lit.line, lit.col);
        } else if (ft.k == K.tnone) {
            st = fail(st, "packed record has no field '" + key + "'", lit.line, lit.col);
        } else if (bad == "") {
            seen += key;
            let vt = pack_value_type(target, ft);
            if (vt.k == K.tpack && !is_value_record(vt)) {
                if (val.k == K.rec) {
                    let r = typeof_packlit(st, val, vt);
                    st = r.st;
                } else {
                    st = fail(st, "field '" + key + "' is a packed record: give it a literal { .. }", lit.line, lit.col);
                };
            } else if (unfold(ft).k == K.tarrfix) {
                st = fail(st, "field '" + key + "' is an array: set its elements through the pointer after creating the record", lit.line, lit.col);
            } else {
                let v = typeof_want(st, val, vt);
                st = v.st;
                st = expect_value(st, v.typ, vt, val, "packed field '" + key + "'", lit.line, lit.col);
            };
        };
    };
    if is_value_record(target) {
        for f in (target as TPack).fields {
            if !(f.name in seen) {
                st = fail(st, "missing value field '" + f.name + "'", lit.line, lit.col);
            }
        }
    }
    tc_res(target, st)
};

// MMIO is an address, not an implicitly convertible *T or a packed
// value. Only scalar integer registers support single-width volatile IO.
// Unnamed padding has no access, so it need not be naturally aligned.
def mmio_bad(pk: Type) -> str {
    if ktgt.target_is_web() || ktgt.target_is_aarch64() { return "MMIO requires a native x64 target" }
    if pk.k != K.tpack || (pk as TPack).bk != 0 { return "MMIO requires a packed register block, not " + tstr(pk) }
    let bad = pack_bad(pk);
    if bad != "" { return "MMIO: " + bad }
    let size = pack_size(pk);
    if size <= 0 || size > 2147483647 { return "MMIO register block size is out of range" }
    for f in (pk as TPack).fields {
        if f.name == "_" { continue }
        let width = int_width(unfold(f.typ));
        if width == 0 { return "MMIO register '" + f.name + "' must be an 8, 16, 32 or 64-bit integer" }
        let n = abs(width) / 8;
        let off = pack_offset(pk, f.name);
        if off % n != 0 {
            return "misaligned MMIO register '" + f.name + "' at offset " + off as str + " (requires " + n as str + "-byte alignment)"
        }
    }
    ""
};

def mmio_align(pk: Type) -> long {
    let n = 1;
    for f in (pk as TPack).fields {
        if f.name != "_" { n = max(n, pack_scalar_size(f.typ)) }
    }
    n
};

def mmio_fixed(base: Node) -> long? {
    if wide_literal(base) { return some(lex_int_value((base as Leaf).v, 0)) }
    integer_constant(base)
};

def typeof_ffi(st: TcSt, node: Call, bind: bool) -> TcRes {
    let args = node.args;
    let what = bind ? "ffi.bind" : "ffi.callback";
    if len(args) != (bind ? 3 : 2) || args[0].k != K.narrow {
        return tc_res(t_unk(), fail(st, "invalid arguments to " + what, node.line, node.col))
    }
    let typ = (args[0] as Narrow).typ;
    if typ.k != K.tfunc {
        return tc_res(t_unk(), fail(st, what + " requires a function type", node.line, node.col))
    }
    let fn = typ as TFunc;
    if fn.eff != 0 || cabi.c_signature(fn.args, fn.ret) == "" {
        return tc_res(t_unk(), fail(st, "invalid C signature for " + what + ": use fixed-width numbers, bool, raw pointers, packed records or a void result, without effect promises", node.line, node.col))
    }
    let arg = typeof_expr(st, args[1]);
    st = arg.st;
    if bind {
        let state = typeof_expr(st, args[2]);
        st = state.st;
        if arg.typ.k != K.tlong || cabi.c_shape(state.typ) != "RllE" {
            st = fail(st, "ffi.bind requires a symbol and its library state", node.line, node.col)
        }
        return tc_res(typ, st)
    }
    if !teq(arg.typ, typ) {
        st = fail(st, "ffi.callback requires a matching function", node.line, node.col)
    }
    tc_res(type_node({ k: K.tlong }), st)
}

def typeof_mmio(st: TcSt, node: Call) -> TcRes {
    if node.args.length != 2 || node.args[0].k != K.narrow {
        return tc_res(t_unk(), fail(st, "mmio requires a packed type and a mapped address: mmio(Regs, base)", node.line, node.col))
    }
    let layout = (node.args[0] as Narrow).typ;
    let pk = unfold(layout);
    let bad = mmio_bad(pk);
    if bad != "" { return tc_res(t_unk(), fail(st, bad, node.line, node.col)) }
    let base = node.args[1];
    let r = typeof_expr(st, base);
    st = r.st;
    if int_width(unfold(r.typ)) == 0 && r.typ.k != K.tunk {
        st = fail(st, "MMIO base must be an integer address", base.line, base.col)
    }
    let fixed = mmio_fixed(base);
    if fixed != none {
        let addr = fixed!;
        if addr == 0 || (addr < 0 && addr > -pack_size(pk)) {
            st = fail(st, "MMIO base is null or the address range wraps", base.line, base.col)
        } else if (addr & (mmio_align(pk) - 1)) != 0 {
            st = fail(st, "MMIO base requires " + mmio_align(pk) as str + "-byte alignment", base.line, base.col)
        }
    }
    tc_res(type_node({ k: K.tmmio, to: layout }), st)
};

// sizeof(T) and offsetof(T, field): T is a packed record or bitmap type (the
// parser keeps it as a Narrow in argument 0), the answer a constant long -- bytes,
// and for offsetof the field's byte offset.
def typeof_sizeof(st: TcSt, node: Call, name: str, cargs: [Node]) -> TcRes {
    let want = 1;
    if (name == "offsetof") { want = 2; };
    let lt = type_node({ k: K.tlong });
    if (len(cargs) != want || cargs[0].k != K.narrow) {
        st = fail(st, "sizeof takes a type, and offsetof a type and a field name: sizeof(Header), offsetof(Header, len)", node.line, node.col);
    } else {
        let nar = cargs[0] as Narrow;
        let pk = unfold(nar.typ);
        if (pk.k != K.tpack) {
            st = fail(st, name + " needs a packed record or bitmap type, got " + tstr(nar.typ), node.line, node.col);
        } else if (pack_bad(pk) != "") {
            st = fail(st, "packed record: " + pack_bad(pk), node.line, node.col);
        } else if (want == 2) {
            let kn = cargs[1] as Leaf;
            let pkt = pk as TPack;
            if (pkt.bk > 0) {
                st = fail(st, "offsetof of a bitmap field is a bit offset: not supported", node.line, node.col);
            } else if (pack_offset(pk, kn.v) < 0) {
                st = fail(st, "packed record has no field '" + kn.v + "'", node.line, node.col);
            };
        };
    };
    tc_res(lt, st)
};

def typeof_field(st: TcSt, t: Type, dkey: str, line: long, col: long) -> TcRes {
    if (t.k == K.tview && dkey == "length") || (t.k == K.tshape && dkey == "code") {
        return tc_res(type_node({ k: K.tlong }), st)
    }
    let pkt = pack_of(t);
    if t.k == K.tmmio {
        let bad = mmio_bad(pkt);
        if bad != "" { return tc_res(t_unk(), fail(st, bad, line, col)) }
    }
    if (pkt.k == K.tpack) {
        typeof_pack_field(st, pkt, dkey, line, col)
    } else if (t.k == K.trec) {
        let found = false;
        let ftyp: Type = t_unk();
        let rec = t as TRec;
        let fs: [Field] = rec.fields;
        for j in 0..len(fs) {
            let f = fs[j];
            let fn: str = f.name;
            if (fn == dkey) {
                found = true;
                ftyp = f.typ;
            };
        };
        if (found) {
            tc_res(ftyp, st)
        } else {
            st = fail(st, "record has no field '" + dkey + "'", line, col);
            tc_res(t_unk(), st)
        }
    } else if (t.k == K.tunion) {
        union_field(st, t, dkey, line, col)
    } else if (t.k == K.tmap) {
        if (dkey == "length" || dkey == "ptr") {
            typeof_prop(st, t, dkey, line, col)
        } else if (map_key_is_str(t)) {
            let map = t as TMap;
            tc_res(map.of, st)
        } else {
            st = fail(st, "cannot read field '" + dkey + "' of " + tstr(t) + ": a dot name is a string, so the map's keys must be too (use m[\"" + dkey + "\"])", line, col);
            tc_res(t_unk(), st)
        }
    } else if (t.k == K.tunk) {
        tc_res(t_unk(), st)
    } else if (t.k == K.tnone) {
        // bare-hole params (see typeof_def note): unify quietly.
        tc_res(t_unk(), st)
    } else if (t.k == K.tname) {
        tc_res(t_unk(), st)
    } else if (t.k == K.tparams) {
        tc_res(t_unk(), st)
    } else if (t.k == K.tset) {
        typeof_prop(st, t, dkey, line, col)
    } else if (t.k == K.tarr || t.k == K.tarrfix || t.k == K.tstr) {
        typeof_prop(st, t, dkey, line, col)
    } else {
        st = fail(st, "cannot read field '" + dkey + "' of " + tstr(t) + " (need a record)", line, col);
        tc_res(t_unk(), st)
    }
};

def map_key_is_str(t: Type) -> bool {
    if (t.k == K.tmap) {
        let map = t as TMap;
        map.key.k == K.tstr
    } else { false }
};

def typeof_prop(st: TcSt, t: Type, key: str, line: long, col: long) -> TcRes {
    if key == "ptr" && type_is_array(t) && is_value_record(arr_elem_of(t)) {
        return tc_res(t_unk(), fail(st, "cannot take the address of a value record", line, col))
    }
    if key == "ptr" && type_is_array(t) && view_rank(arr_elem_of(t)) > 0 {
        return tc_res(t_unk(), fail(st, "cannot take the address of an inline view", line, col))
    }
    if (key == "ptr" && is_readonly(t)) {
        return tc_res(t_unk(), fail(st, "cannot expose a writable pointer through readonly view", line, col));
    };
    if (key == "length") {
        tc_res(type_node({ k: K.tlong }), st)
    } else if (key == "ptr" && t.k == K.tarr) {
        let arr = t as TOf;
        tc_res(type_node({ k: K.tptr, to: arr.of }), st)
    } else if (key == "ptr" && t.k == K.tarrfix) {
        let arr = t as TFix;
        tc_res(type_node({ k: K.tptr, to: arr.of }), st)
    } else {
        let have = "'.length' and '.ptr'";
        if (t.k == K.tstr) { have = "'.length'"; };
        if (t.k == K.tmap || t.k == K.tset) { have = "'.length'"; };
        st = fail(st, tstr(t) + " has no property '" + key + "' (it has " + have + ")", line, col);
        tc_res(t_unk(), st)
    }
};

// ── string methods ───────────────────────────────────────────────────────
type StrMethod = { fn: str, params: [Type], nreq: long, ret: Type, dflt: str, last: bool };

def str_method(m: str) -> StrMethod { str_method_shape(m) };

def sm_mk(fn: str, params: [Type], nreq: long, ret: Type, dflt: str, last: bool) -> StrMethod {
    { fn: fn, params: params, nreq: nreq, ret: ret, dflt: dflt, last: last }
};

// `node` is `s.m(args)` with s a str (typed already, by typeof_call).
def typeof_method(st: TcSt, node: Call, m: str) -> TcRes {
    let sm = str_method(m);
    let margs: [Node] = node.args;
    let na = len(margs);
    let ps = sm.params;
    let np = len(ps);
    let what = "'str." + m + "'";
    if (sm.fn == "") {
        let hint = "";
        if (m == "length") { hint = " ('.length' is a property: no parentheses)"; };
        st = fail(st, "str has no method '" + m + "'" + hint, node.line, node.col);
        for i in 0..na {
            st = (typeof_expr(st, margs[i])).st;
        };
        tc_res(t_unk(), st)
    } else if (na < sm.nreq || na > np) {
        let want = np as str;
        if (sm.nreq < np) { want = sm.nreq as str + " or " + np as str; };
        st = fail(st, what + " takes " + want + " args, got " + na as str, node.line, node.col);
        for i in 0..na {
            st = (typeof_expr(st, margs[i])).st;
        };
        tc_res(sm.ret, st)
    } else {
        for i in 0..na {
            let r = typeof_expr(st, margs[i]);
            st = r.st;
            let ak: long = r.typ.k;
            if (ak == K.tvoid) {
                st = fail(st, what + " arg " + i as str + ": cannot pass a void value", node.line, node.col);
            } else if (!sm_accepts(r.typ, ps[i])) {
                st = fail(st, what + " arg " + i as str + ": expected " + tstr(ps[i]) + ", got " + tstr(r.typ), node.line, node.col);
            }
        };
        tc_res(sm.ret, st)
    }
};

// tcompat, except that join's [T] takes an array of any element type (as
// the join builtin does: a [T], or poison).
def sm_accepts(got: Type, want: Type) -> bool {
    if (want.k == K.tarr) {
        let arr = want as TOf;
        if (arr.of.k == K.tname) {
            got.k == K.tarr || got.k == K.tunk
        } else {
            tcompat(got, want)
        }
    } else {
        tcompat(got, want)
    }
};

def const_root(st: TcSt, tgt: Node) -> str {
    let k: long = tgt.k;
    if (k == K.id) {
        let id = tgt as Leaf;
        if ((lookup(st.bindings, id.v)).kind == "const") { id.v } else { "" }
    } else if (k == K.index) {
        let index = tgt as Index;
        const_root(st, index.arr)
    } else if (k == K.dot) {
        let dot = tgt as Dot;
        const_root(st, dot.obj)
    } else { "" }
};

// A store through a const name, refused where the store happens.
def const_store_typed(st: TcSt, tgt: Node, bt: Type, line: long, col: long) -> TcSt {
    if (len(qualified_types) > 0 && is_readonly(bt)) {
        return fail(st, "cannot modify through readonly view", line, col);
    };
    let root = const_root(st, tgt);
    if (len(root) > 0) {
        fail(st, "cannot modify '" + disp(root) + "': it is a constant", line, col)
    } else { st }
};

def const_store(st: TcSt, tgt: Node, line: long, col: long) -> TcSt {
    let bt = len(qualified_types) > 0 ? base_type(st, tgt) : t_unk();
    const_store_typed(st, tgt, bt, line, col)
};

// `++`/`--` and `op=` store back into their target. A plain const name keeps
// the message it always had (a package's globals are consts, and
// src/tools/ytest/su_pkg.y pins all three forms); a name reached through a place says
// which name it was.
def const_check(st: TcSt, tgt: Node, tt: Type, op: str, line: long, col: long) -> TcSt {
    if (len(qualified_types) > 0) {
        let bt = if (tgt.k == K.dot) { base_type(st, (tgt as Dot).obj) }
            else if (tgt.k == K.index) { base_type(st, (tgt as Index).arr) }
            else { tt };
        if (is_readonly(bt)) { return fail(st, "cannot modify through readonly view", line, col); };
    };
    let root = const_root(st, tgt);
    if (len(root) == 0) {
        st
    } else if (tgt.k == K.id) {
        fail(st, "cannot assign to constant '" + disp(root) + "' ('" + op + "')", line, col)
    } else {
        fail(st, "cannot modify '" + disp(root) + "': it is a constant ('" + op + "')", line, col)
    }
};

def place_check(st: TcSt, tgt: Node, tt: Type, op: str, line: long, col: long) -> TcRes {
    let k: long = tgt.k;
    let ok = true;
    if (k == K.index) {
        let index = tgt as Index;
        if tt.k == K.tview && base_type(st, index.arr).k == K.tview {
            return tc_res(t_unk(), fail(st, "cannot replace a view row; assign an element instead", line, col))
        }
        if (tt.k == K.tbyte && base_type(st, index.arr).k == K.tstr) {
            st = fail(st, "cannot index str (only arrays and maps)", line, col);
            ok = false;
        };
    } else if (k == K.dot) {
        let dot = tgt as Dot;
        let key: str = dot.key;
        if base_type(st, dot.obj).k == K.tmmio {
            return tc_res(t_unk(), fail(st, "MMIO does not support implicit read-modify-write; read and write explicitly", line, col))
        }
        if (key == "length" || key == "code") && base_type(st, dot.obj).k in [K.tview, K.tshape] {
            return tc_res(t_unk(), fail(st, "cannot assign to a view property", line, col))
        }
        if (tt.k != K.tunk && (key == "length" || key == "ptr")) {
            let bt = base_type(st, dot.obj);
            if (bt.k == K.tmap) {
                // a map's `.length` is its entry count and `.ptr` has no data
                // block to give, so neither is an entry -- the same words the
                // plain store gets (map_dot_prop_msg)
                st = map_dot_prop_msg(st, bt, key, line, col);
                ok = false;
            } else if (bt.k == K.tarr || bt.k == K.tarrfix || bt.k == K.tstr) {
                st = fail(st, "cannot field-assign " + tstr(bt) + " (only records)", line, col);
                ok = false;
            };
        };
    } else if (k != K.id && k != K.err) {
        st = fail(st, "cannot assign to this expression ('" + op + "')", line, col);
        ok = false;
    };
    if (ok) { tc_res(tt, st) } else { tc_res(t_unk(), st) }
};

// The static type of a place's base (`a` in `a[i]`, `o` in `o.f`). The
// whole target was typed already, its errors reported: a base other than
// a name is typed again on a scratch error list.
def base_type(st: TcSt, e: Node) -> Type {
    if (e.k == K.id) {
        let id = e as Leaf;
        let decl = lookup(st.bindings, id.v).typ;
        if (flow_known(e)) {
            let ft = flow_type(id.v)!;
            return is_readonly(decl) ? read_view(ft) : ft;
        };
        decl
    } else if (e.eid > 0) {
        facts.checked_type(st.cu, e)
    } else {
        let none: [Diag] = [];
        typeof_expr(st_errors(st, none), e).typ
    }
};

// ++/-- target rule: numbers (long/byte/float) only.
def incdec_check(st: TcSt, node: IncDec, tt: Type) -> TcRes {
    let op = node.op;
    if (is_num_kind(tt) || tt.k == K.tptr) {
        tc_res(tt, st)
    } else if (tt.k == K.tunk || tt.k == K.tnone) {
        tc_res(t_unk(), st)
    } else {
        st = fail(st, "'" + op + "' needs a number target, got " + tstr(tt), node.line, node.col);
        tc_res(t_unk(), st)
    }
};

def opassign_check(st: TcSt, node: OpAssign, tt: Type, vt: Type) -> TcRes {
    let op = node.op;
    if (tt.k == K.tptr) {
        if (op == "+" || op == "-") {
            st = expect_type(st, vt, type_node({ k: K.tlong }), "'" + op + "=' offset", node.line, node.col);
            tc_res(tt, st)
        } else {
            st = fail(st, "pointers support only '+=' and '-=' offsets, not '" + op + "='", node.line, node.col);
            tc_res(t_unk(), st)
        }
    } else if (is_bits_op(op) && tt.k != K.tbigint) {
        if (int_width(tt) != 0) {
            let dst = if (op == "<<" || op == ">>" || op == ">>>") { type_node({k: K.tlong}) } else { tt };
            st = expect_value(st, vt, dst, node.v, "'" + op + "=' value", node.line, node.col);
            tc_res(tt, st)
        } else if (tt.k == K.tunk || tt.k == K.tnone) {
            tc_res(t_unk(), st)
        } else {
            st = fail(st, "'" + op + "=' needs an integer target, got " + tstr(tt), node.line, node.col);
            tc_res(t_unk(), st)
        }
    } else if (tt.k == K.tarrfix) {
        // A fixed array's length is part of its type: growth is a type
        // error (the old push-on-fixed rejection, now on the operators).
        st = fail(st, "cannot grow fixed array " + tstr(tt) + " with '" + op + "=' (its length is part of its type; use [T] instead)", node.line, node.col);
        tc_res(tt, st)
    } else if (tt.k == K.tarr) {
        if (op == "*") {
            // `*= ` prepends ONE item — its type must be the element type.
            let target = tt as TOf;
            st = expect_value(st, vt, target.of, node.v, "'*=' element", node.line, node.col);
            tc_res(tt, st)
        } else if (op == "+") {
            if (vt.k == K.tarr || vt.k == K.tarrfix) {
                if (arr_plus_kind(tt, vt) == "append") {
                    // `[[T]] += [T]` pushes the array as ONE element (the
                    // same rule as `+`, see arr_plus_kind).
                    tc_res(tt, st)
                } else {
                    // `arr += arr2` appends arr2's ELEMENTS in place, so
                    // the element types must match (homogeneity).
                    let target = tt as TOf;
                    let value = arr_elem_of(vt);
                    st = expect_elements(st, value, target.of, node.v, "'+=' appended elements", node.line, node.col);
                    tc_res(tt, st)
                }
            } else if (vt.k == K.tunk || vt.k == K.tnone) {
                tc_res(tt, st)
            } else {
                let target = tt as TOf;
                st = expect_value(st, vt, target.of, node.v, "'+=' element", node.line, node.col);
                tc_res(tt, st)
            }
        } else {
            st = fail(st, "arrays support only '+=' and '*=' (in place), not '" + op + "='", node.line, node.col);
            tc_res(tt, st)
        }
    } else if (tt.k == K.tstr) {
        if (op == "+") {
            // a byte appends as a character, like `s + b`
            if (vt.k != K.tbyte) {
                st = expect_type(st, vt, type_node({ k: K.tstr }), "'+=' string", node.line, node.col);
            };
            tc_res(tt, st)
        } else {
            st = fail(st, "strings support only '+=' (concatenate), not '" + op + "='", node.line, node.col);
            tc_res(tt, st)
        }
    } else if (tt.k == K.tbigint) {
        if (index_of("+-*/%", op) >= 0) {
            st = expect_value(st, vt, tt, node.v, "'" + op + "=' value", node.line, node.col);
            tc_res(tt, st)
        } else {
            st = fail(st, "bigints support only '+', '-', '*', '/' and '%' with '='", node.line, node.col);
            tc_res(t_unk(), st)
        }
    } else if ((tt.k == K.tf32 || tt.k == K.tfloat) && is_bits_op(op)) {
        tc_res(t_unk(), fail(st, "'" + op + "=' needs an integer target, got " + tstr(tt), node.line, node.col))
    } else if (int_width(tt) != 0 || tt.k == K.tfloat || tt.k == K.tf32) {
        st = expect_value(st, vt, tt, node.v, "'" + op + "=' value", node.line, node.col);
        tc_res(tt, st)
    } else if (tt.k == K.tunk || tt.k == K.tnone) {
        tc_res(t_unk(), st)
    } else {
        st = fail(st, "'" + op + "=' needs a number, string or array target, got " + tstr(tt), node.line, node.col);
        { typ: t_unk(), st: st }
    }
};

// ── f-string fields ──────────────────────────────────────────────────────
// lexer.y lex_fstring makes each field of an f-string a call of `#fmt`, a
// name no program can bind: f"{e:spec}" is #fmt(e, "spec"), and f"{e}"
// #fmt(e, "").

type FmtSpec = { err: str, fill: long, align: long, sign: long, alt: bool, zero: bool, width: long, grp: long, prec: long, ty: long };
def fmt_spec(spec: str) -> FmtSpec {
    let n = len(spec);
    let i = 0;
    let fill = 0;
    let align = 0;
    if (n >= 2 && fmt_align(spec[1])) {
        fill = spec[0];
        align = spec[1];
        i = 2;
    } else if (n >= 1 && fmt_align(spec[0])) {
        align = spec[0];
        i = 1;
    }
    let sign = 0;
    if (i < n && (spec[i] == 43 || spec[i] == 45 || spec[i] == 32)) {
        sign = spec[i];
        i++;
    }
    let alt = false;
    if (i < n && spec[i] == 35) { alt = true; i++; }
    let zero = false;
    if (i < n && spec[i] == 48) { zero = true; i++; }
    let ws = i;
    while (i < n && fmt_digit(spec[i])) { i++; };
    let width = 0 - 1;
    if (i > ws) { width = fmt_number(spec, ws, i); }
    let grp = 0;
    if (i < n && (spec[i] == 44 || spec[i] == 95)) {
        grp = spec[i];
        i++;
    }
    let err = "";
    let prec = 0 - 1;
    if (i < n && spec[i] == 46) {
        i++;
        let ps = i;
        while (i < n && fmt_digit(spec[i])) { i++; };
        if (i > ps) { prec = fmt_number(spec, ps, i); } else { err = "'.' without a precision"; };
    }
    let ty = 0;
    if (i < n && fmt_type(spec[i])) { ty = spec[i]; i++; }
    if (err != "") { }
    else if (i == n - 1) { err = "unknown type '" + spec[i:n] + "'"; }
    else if (i < n) { err = "cannot read '" + spec[i:n] + "'"; }
    else if (width > 99999 || prec > 99999) { err = "width and precision stop at 99999"; }

    { err: err, fill: fill, align: align, sign: sign, alt: alt, zero: zero, width: width, grp: grp, prec: prec, ty: ty }
};

def fmt_align(c: long) -> bool {
    ['<', '>', '^', '='].index(c as byte) >= 0
};

def fmt_digit(c: long) -> bool {
    c >= '0' && c <= '9'
};

// s d x X o b c f F e E %
def fmt_type(c: long) -> bool {
    ['s', 'd', 'x', 'X', 'o', 'b'].index(c as byte) >= 0
    || c == 'c' || c == 'f' || c == 'F' || c == 'e' || c == 'E' || c == '%'
};

// The digits spec[a:b] as a number, stopping short of overflow (a value
// that large is over fmt_spec's limit anyway).
def fmt_number(spec: str, a: long, b: long) -> long {
    let v = 0;
    for i in a..b {
        if (v < 1000000) { v = v * 10 + spec[i] - '0'; }
    };
    v
};

def fmt_kind(t: Type) -> long {
    let u = unfold(t);
    if (int_width(u) != 0 || u.k == K.tbigint) { 1 } else if (u.k == K.tfloat || u.k == K.tf32) { 2 } else { 0 }
};

// What is wrong with the spec f for a value of kind `kind` (fmt_kind) and
// type tname: "" when nothing is. Python's rules: a sign, `#`, grouping
// and `=` need a number, a precision is no integer type's, `c` takes no
// sign, `#` or grouping, and `,` groups decimals only.
def fmt_check(f: FmtSpec, kind: long, tname: str) -> str {
    let ty = f.ty;
    let ints = ['d', 'x', 'X', 'o', 'b', 'c'].index(ty as byte) >= 0;
    if (f.err != "") {
        f.err
    } else if (kind == 0) {
        if (ty != 0 && ty != 's') { "type '" + chr(ty) + "' needs a number, not " + tname }
        else if (f.sign != 0) { "a sign needs a number, not " + tname }
        else if (f.alt) { "'#' needs a number, not " + tname }
        else if (f.grp != 0) { "'" + chr(f.grp) + "' needs a number, not " + tname }
        else if (f.align == '=') { "'=' alignment needs a number, not " + tname }
        else { "" }
    } else if (ty == 's') {
        "type 's' needs a string, not " + tname
    } else if (kind == 2 && ints) {
        "type '" + chr(ty) + "' needs an integer, not " + tname
    } else if (kind == 1 && f.prec >= 0 && (ty == 0 || ints)) {
        "a precision needs a float type (f, e or %), not an integer one"
    } else if (ty == 'c' && (f.sign != 0 || f.alt || f.grp != 0)) {
        "type 'c' takes no sign, '#' or grouping"
    } else if (f.grp == ',' && (['x', 'X', 'o', 'b'].index(ty as byte) >= 0)) {
        "',' does not group type '" + chr(ty) + "' (use '_')"
    } else {
        ""
    }
};

def leaf_of(node: Node) -> Leaf? {
    if (node.k == K.err) {
        none
    } else {
        let leaf = node as Leaf;
        some(leaf)
    }
};

def typeof_fmt(st: TcSt, node: Call) -> TcRes {
    let fargs: [Node] = node.args;
    let r = typeof_expr(st, fargs[0]);
    st = r.st;
    let t: Type = r.typ;
    let sp = leaf_of(fargs[1]);
    let spec: str = if (sp == none) { "" } else { sp !.v };
    if (sp == none) {
        let e = fargs[1] as Err;
        st = fail(st, e.msg, e.line, e.col);
    } else if (!formattable(t)) {
        st = fail(st, "an f-string field takes long/bool/float/bigint/str/array/record/map/option, got " + tstr(t), node.line, node.col);
    } else if (spec != "") {
        let e = fmt_check(fmt_spec(spec), fmt_kind(t), tstr(t));
        if (e != "") { st = fail(st, "format spec '" + spec + "': " + e, node.line, node.col); }
    }
    tc_res(type_node({ k: K.tstr }), st)
};

// `#{ e }#` in a quote is #put(e, where): the text of e, escaped when it stands
// in a literal (lexer.y quote_walk).
def typeof_put(st: TcSt, node: Call) -> TcRes {
    let text: Type = type_node({ k: K.tstr });
    let r = typeof_expr(st, node.args[0]);
    st = r.st;
    let t = unfold(r.typ);
    if (t.k == K.tunk) { return tc_res(text, st); }
    if (!(t.k in [K.tstr, K.tlong, K.tint, K.tbyte, K.tbool, K.tf32, K.tfloat, K.tbigint] || int_width(t) != 0 || is_num_kind(t) || is_unit(t) || enum_name(r.typ) != "")) {
        let help = t.k == K.tarr || t.k == K.tarrfix ? "; join its parts first, as in 'join(parts, \"\\n\")'" : "";
        return tc_res(text, fail(st, "a quote takes a string, number, bool or enum case, got " + tstr(r.typ) + help, node.line, node.col));
    }
    let made: Node = typed(st, { eid: facts.fresh_eid(st.cu), k: K.cast, e: node.args[0], typ: text, line: node.line, col: node.col }, text);
    let place = (node.args[1] as Leaf).v;
    if (place != "0") {
        let fn = builtin_member(st, "$code_text", "y_code_text", [text, { k: K.tlong }], text);
        st = fn.st;
        made = typed(st, made_call(st, node, fn.name, [made, typed(st, { eid: 0, k: K.num, v: place == "2" ? "1" : "0", line: node.line, col: node.col }, { k: K.tlong })]), text);
    }
    lower_site(st, node, made);
    tc_res(text, st)
};

// ── type(T) ──────────────────────────────────────────────────────────────
// type(T) is #type_of(T, reflect.Type): a literal that describes T, as std's
// reflect.y documents. The checker writes it, once T is resolved.
def typeof_type_of(st: TcSt, node: Call) -> TcRes {
    // a type that isn't there has its error already
    if (node.args[0].k != K.narrow) { return tc_res(t_unk(), (typeof_expr(st, node.args[0])).st); }
    let t = (node.args[0] as Narrow).typ;
    let want = (node.args[1] as Narrow).typ;
    if (unfold(t).k in [K.tunk, K.tnone, K.tname]) { return tc_res(t_unk(), st); }
    spell_for = some(mvis.import_module(node.line));
    let made = describe_type(node, t, true);
    spell_for = none;
    let r = typeof_want(st, made, want);
    lower_site(r.st, node, made);
    tc_res(want, r.st)
};

def describe(at: Node, keys: [str], vals: [Node]) -> Node { { eid: 0, k: K.rec, keys, vals, line: at.line, col: at.col } };
def describe_list(at: Node, elems: [Node]) -> Node { { eid: 0, k: K.array, elems, line: at.line, col: at.col } };
def describe_text(at: Node, v: str) -> Node { { eid: 0, k: K.str, v, line: at.line, col: at.col } };

def type_kind(u: Type) -> str {
    if (int_width(u) != 0) { return "int"; }
    if (u.k == K.tunion) { return enum_name(u) != "" ? "enum" : "union"; }
    if (u.k == K.trec) { return tuple_n((u as TRec).fields) >= 0 ? "tuple" : "record"; }
    if (u.k == K.tarr || u.k == K.tarrfix) { return "array"; }
    if (u.k == K.tmap) { return "map"; }
    if (u.k == K.tset) { return "set"; }
    if (u.k == K.topt) { return "option"; }
    if (u.k == K.tfunc) { return "function"; }
    if (u.k == K.tmmio) { return "mmio"; }
    if (u.k == K.tptr) { return "pointer"; }
    if is_value_record(u) { return "value" }
    if (u.k == K.tpack) { return "packed"; }
    tstr_shape(u)
};

def describe_type(at: Node, t: Type, open: bool) -> Node {
    let u = unfold(t);
    let kind = type_kind(u);
    let parts: [Type] = [];
    let fields: [Node] = [];
    let cases: [Node] = [];
    if (open || spelled(t, "") == "") {
        if (kind == "tuple") { parts = tuple_typs((u as TRec).fields); }
        else if (u.k == K.trec) { fields = describe_fields(at, (u as TRec).fields); }
        else if (u.k == K.tpack) { fields = describe_fields(at, (u as TPack).fields); }
        else if (kind == "enum") {
            let first = (unfold(union_parts(u)[0]) as TRec).fields;
            let shared = 0;
            while (shared < len(first) && union_parts(u).all(m => case_shares(unfold(m) as TRec, first, shared))) { shared++; };
            fields = describe_fields(at, first[:shared]);
            for m in union_parts(u) {
                cases += describe(at, ["name", "fields"], [describe_text(at, case_name(unfold(m))), describe_list(at, describe_fields(at, (unfold(m) as TRec).fields))]);
            };
        }
        else if (kind == "union") { parts = union_parts(u); }
        else if (u.k == K.tarrfix) { parts = [(u as TFix).of]; }
        else if (u.k == K.tarr || u.k == K.tset || u.k == K.topt) { parts = [(u as TOf).of]; }
        else if (u.k == K.tmap) { parts = [(u as TMap).key, (u as TMap).of]; }
        else if (u.k == K.tptr || u.k == K.tmmio) { parts = [(u as TPtr).to]; }
        else if (u.k == K.tfunc) { parts = (u as TFunc).args + (u as TFunc).ret; }
    }
    let of: [Node] = [];
    for p in parts { of += describe_type(at, p, false); };
    describe(at, ["name", "kind", "of", "fields", "cases"],
        [describe_text(at, tstr(t)), describe_text(at, kind), describe_list(at, of), describe_list(at, fields), describe_list(at, cases)])
};
def case_shares(r: TRec, first: [Field], i: long) -> bool { i < len(r.fields) && r.fields[i].name == first[i].name && teq(r.fields[i].typ, first[i].typ) };

def describe_fields(at: Node, fields: [Field]) -> [Node] {
    let out: [Node] = [];
    for f in fields {
        if (f.name.starts_with("$")) { continue; }
        let may: Node = { eid: 0, k: K.bool, v: f.opt || f.init != none ? "true" : "false", line: at.line, col: at.col };
        out += describe(at, ["name", "type", "optional"], [describe_text(at, f.name), describe_type(at, f.typ, false), may]);
    };
    out
};

// ── the named syscall layer ─────────────────────────────────────────────
def os_call_name(nm: str) -> bool {
    let names = os_call_names();
    let i = 0;
    let found = false;
    while (i < len(names)) {
        if (names[i] == nm) { found = true; };
        i++;
    };
    found
};

def os_call_names() -> [str] {
    ["y_os_write", "y_os_print_int", "y_os_read", "y_os_lseek", "y_os_clock_gettime",
        "y_os_nanosleep", "y_os_wait4", "y_os_fork", "y_os_execve",
        "y_os_open_path", "y_os_mount_id", "y_os_space", "y_os_openat", "y_os_stat", "y_os_mkdir", "y_os_unlink",
        "y_os_rename", "y_os_getcwd", "y_os_chdir", "y_os_list",
        "y_os_set_mode", "y_os_close", "y_os_pipe", "y_os_dup2",
        "y_os_random", "y_os_cmdline_ptr", "y_os_cmdline_len", "y_os_spawn",
        "y_os_socket", "y_os_connect", "y_os_bind", "y_os_listen", "y_os_accept", "y_os_getsockname", "y_os_setsockopt", "y_os_send", "y_os_recv", "y_os_closesocket", "y_os_poll", "y_os_getuid", "y_os_dns_servers",
        "y_os_ioctl", "y_os_tty_read", "y_os_setsid",
        "y_os_audio_devs", "y_os_audio_open", "y_os_audio_write", "y_os_audio_close", "y_os_environ",
        "y_os_system_certs",
        "y_os_gui_sym", "y_os_gui_call", "y_os_gui_wndproc", "y_os_lib_call", "y_os_lib_start", "y_os_lib_host", "y_os_map", "y_os_host_sym", "y_os_host_call",
        "y_os_cpu_count", "y_os_ffi_open", "y_os_ffi_symbol", "y_os_ffi_close"]
};

// When structurally equal receivers share a method name, prefer the
// declaration on the named type. A structural match remains usable.
def receiver_cost(name: str, receiver: Type, got: Type) -> long {
    if parser.method_key(name) == "" { return 0 }
    type_identity(receiver) == type_identity(got) ? 0 : 1
}

def callback_cost(name: str, args: [Type], inputs: [Type]) -> long {
    if name.contains("$candidate") { return 2 }
    len(args) == 0 ? 0 : receiver_cost(name, args[0], inputs[0])
}

// Resolve a group to a single ordinary function before escape analysis.
// A function value needs an exact signature: no implicit adapter closure.
def overload_value(st: TcSt, node: Node, want: Type, names: [str]) -> TcRes {
    let id = node as Leaf;
    let found = "";
    let best = -1;
    let tie = false;
    for name in names {
        let ft = lookup(st.bindings, name).typ;
        if ft.k != K.tfunc { continue }
        let gf = ft as TFunc;
        let wf = want as TFunc;
        let same = teq_list(gf.args, wf.args, 0) && teq(gf.ret, wf.ret);
        if !same { continue }
        let score = callback_cost(name, fn_args(ft), fn_args(want));
        if best < 0 || score < best {
            found = name;
            best = score;
            tie = false
        } else if score == best { tie = true }
    }
    if tie {
        return tc_res(t_unk(), fail(st, "ambiguous overload of '" + disp(id.v) + "'", id.line, id.col))
    }
    if found == "" {
        return tc_res(t_unk(), fail(st, "no overload of '" + disp(id.v) + "' matches " + tstr(want), id.line, id.col))
    }
    let chosen_ft = lookup(st.bindings, found).typ as TFunc;
    let want_ft = want as TFunc;
    let required = parser.promise_expand(want_ft.eff);
    if ((parser.promise_expand(chosen_ft.eff) & required) != required) {
        facts.checked_add_promise(st.cu, found, required, id.line, id.col);
    };
    if tc_index {
        tci_note(node, want)
        note_method_alias(id, found)
    }
    facts.checked_set_type(st.cu, node, want)
    let chosen: Node = { ...id, v: found };
    lower_site(st, node, chosen);
    tc_res(want, st)
}

// Check a candidate without changing the argument list or emitting errors.
// Lower scores prefer exact types, then fewer conversions and defaults.
def overload_rank(call: Call, actual: [Type], ft: TFunc, sig: Dfl) -> long {
    if len(actual) > len(ft.args) { return -1 }
    let used: [long] = [];
    let cost = len(ft.args) - len(actual);
    let receiver = 0;
    for i in 0..len(actual) {
        let j = i;
        if len(call.names) > i && call.names[i] != "" {
            j = 0;
            while j < len(sig.params) && sig.params[j] != call.names[i] { j++ }
            if j == len(sig.params) { return -1 }
        }
        if j >= len(ft.args) || j in used { return -1 }
        used += j;
        let want = ft.args[j];
        if j < len(sig.vals) && sig.vals[j].k == K.optarg { want = (want as TOf).of }
        let got = actual[i];
        if j == 0 { receiver = receiver_cost(sig.name, want, got) }
        if got.k == K.tnone {
            if want.k != K.tfunc { return -1 }
        } else if !teq(got, want) {
            if !converts(got, want, call.args[i]) && !drops_inline(got, want) {
                return -1
            }
            cost += 65536
        }
    }
    for i in 0..len(ft.args) {
        if !(i in used) && (i >= len(sig.vals) || sig.vals[i].k == K.void) { return -1 }
    }
    cost * 2 + receiver
}

def overload_call(st: TcSt, call: Call, original: Node, names: [str]) -> TcRes {
    let actual: [Type] = [];
    for arg in call.args {
        if arg.k == K.func || (arg.k == K.id && (argbind.overloaded((arg as Leaf).v) || numeric_name((arg as Leaf).v) != "")) {
            actual += { k: K.tnone }
        } else {
            let r = typeof_expr(st, arg);
            st = r.st;
            actual += r.typ
        }
    }
    overload_select(st, call, original, names, actual)
}

// These calls bind *after* the renamed tree was numbered. A default still
// belongs to the declaration (possibly numbered by the JSON prepass), not
// this call: reusing its id can point a child at its parent's lowering.
// Explicit arguments retain their ids and evaluation order.
def bind_checked_call(st: TcSt, call: Call, name: str) -> Node {
    let supplied = len(call.args);
    let bound = argbind.bind_call(call, name);
    if bound.k != K.call { return bound }
    let c = bound as Call;
    for i in supplied..len(c.args) {
        let slot = len(c.order) ? c.order[i] : i;
        let d = c.args[slot];
        if d.k != K.err { c.args[slot] = default_node(st, d, d) }
    }
    bound
}

def overload_select(st: TcSt, call: Call, original: Node, names: [str], actual: [Type]) -> TcRes {
    let id = call.callee as Leaf;
    let best = -1;
    let chosen = "";
    let tie = false;
    for name in names {
        let ft = lookup(st.bindings, name).typ;
        if ft.k != K.tfunc { continue }
        let score = overload_rank(call, actual, ft as TFunc, argbind.arg_signature(name));
        if score < 0 { continue }
        score = score * 2 + (name.contains("$candidate") ? 1 : 0);
        if best < 0 || score < best {
            best = score;
            chosen = name;
            tie = false
        } else if score == best { tie = true }
    }
    if chosen == "" || tie {
        let msg = tie ? "ambiguous overload of '" : "no matching overload of '";
        return tc_res(t_unk(), fail(st, msg + disp(id.v) + "'", id.line, id.col))
    }
    let ft = lookup(st.bindings, chosen).typ;
    if ret_pending(ft) {
        return tc_res(t_unk(), fail(st, "'" + disp(chosen) + "' is used before its return type is known (annotate it)", id.line, id.col))
    }
    let target: Node = { ...id, v: chosen };
    let selected: Call = { ...call, callee: target, args: call.args[:] };
    let bound = bind_checked_call(st, selected, chosen);
    if bound.k == K.err { return typeof_expr(st, bound) }
    lower_site(st, original, bound);
    let final_call = bound as Call;
    facts.checked_set_type(st.cu, final_call.callee, ft);
    let func = ft as TFunc;
    if tc_index { tci_arguments(final_call, func.args) }
    if parser.method_key(chosen) != "" && original.k == K.call && (original as Call).callee.k == K.dot {
        note_method(st, original, (original as Call).callee as Dot, chosen);
    } else if tc_index { note_method_alias(id, chosen) }
    for i in 0..len(func.args) {
        let arg = final_call.args[i];
        let want = func.args[i];
        let source = 0;
        while source < len(call.args) && call.args[source].eid != arg.eid { source++ }
        if source < len(actual) && actual[source].k != K.tnone && !drops_inline(actual[source], want) {
            heap_context(st, arg, actual[source], want)
        } else {
            let r = typeof_want(st, arg, want);
            st = expect_arg(r.st, r.typ, want, arg, "'" + disp(chosen) + "' arg " + i as str, arg.line, arg.col)
        }
    }
    tc_res(call_result(func), st)
}

def typeof_call(st: TcSt, node: Call, original: Node) -> TcRes {
    if len(proved) > 0 && node.callee.k == K.id && len(node.args) == 1 && (node.callee as Leaf).v in ["unwrap", "is_some", "opt$test", "opt$val"] {
        flow_declared(st, node.args[0])
    }
    let r = typeof_call_go(st, node, original);
    if (tc_index) {
        let callee: Node = node.callee;
        // A DOT callee records its own function type at the key's position in the
        // `!id` arm below, where the signature is known; here only an id is filled
        // in, so the two do not fight over one key.
        if (callee.k == K.id) {
            let leaf = callee as Leaf;
            if (leaf.line > 0 && leaf.col > 0) { tci_note_key(leaf.line * 65536 + leaf.col, r.typ); };
        };
    };
    r
}

// ── array methods ────────────────────────────────────────────────────────
// `arr.m(args)` with arr an array is a builtin method. The checker owns the
// signatures; native.y emits each one inline (the receiver's element type is
// static there too), so no runtime helper needs to be polymorphic.
def view_store_check(st: TcSt, t: Type, assign: IdxAssign) -> TcSt {
    if t.k == K.tview && (t as TFix).n > 1 {
        return fail(st, "cannot replace a view row; assign an element instead", assign.line, assign.col)
    }
    st
}

def arr_elem_of(t: Type) -> Type {
    if t.k == K.tview {
        let v = t as TFix;
        if v.n == 1 { return v.of }
        let sub = type_node({ k: K.tview, n: v.n - 1, of: v.of });
        return is_readonly(t) ? read_view(sub) : sub
    }
    if (t.k == K.tarr) { let arr = t as TOf; arr.of }
    else if (t.k == K.tarrfix) { let fix = t as TFix; fix.of }
    else { t_unk() }
};

def filter_result(t: Type) -> Type {
    if (t.k == K.tarrfix) { type_node({ k: K.tarr, of: arr_elem_of(t) }) } else { t }
};

def arr_is_heap(t: Type) -> bool { t.k == K.tarr };

// A method that changes the length of its receiver needs a heap `[T]`.
// A fixed `[T; N]` has its length in its type, which the same rule that
// rejects `+=`/`*=` on one (opassign_check) rejects here.
def arr_fixed_guard(st: TcSt, at: Type, key: str, line: long, col: long) -> TcSt {
    if (arr_is_heap(at)) { st }
    else { fail(st, "cannot resize fixed array " + tstr(at) + " with '." + key + "' (its length is part of its type; use [T] instead)", line, col) }
};

// Type a closure argument under the parameter types the method will call it
// with. A literal's missing annotations are filled in place (the emitter
// reads the same ptypes); an annotated parameter must accept the expected
// type. A non-literal closure is checked as an ordinary function value.
def typeof_closure_want(st: TcSt, node: Node, ptypes: [Type]) -> TcRes {
    // Array methods know the inputs, but infer the callback's return.
    // The final index argument is optional for map/filter/foreach.
    if node.k == K.id {
        let name = (node as Leaf).v;
        let op = numeric_name(name);
        if op != "" {
            let n = numeric_arity(op);
            if n > len(ptypes) {
                return tc_res(t_unk(), fail(st, "no matching overload of '" + op + "'", node.line, node.col))
            }
            let ft: Type = { k: K.tfunc, args: ptypes[:n], ret: ptypes[0], eff: 0 };
            return typeof_want(st, node, ft)
        }
        if argbind.overloaded(name) {
            let found: Type = { k: K.tnone };
            let choices = argbind.alternatives(name);
            let selected = "";
            let best = -1;
            let tie = false;
            for member in choices {
                let ft = lookup(st.bindings, member).typ;
                if ft.k != K.tfunc { continue }
                let args = (ft as TFunc).args;
                if len(args) > len(ptypes) || !args.all((t, i) => teq(ptypes[i], t)) { continue }
                let score = callback_cost(member, args, ptypes);
                if best < 0 || score < best {
                    found = ft;
                    selected = member;
                    best = score;
                    tie = false
                } else if score == best { tie = true }
            }
            if tie {
                return tc_res(t_unk(), fail(st, "ambiguous overload of '" + disp(name) + "'", node.line, node.col))
            }
            if found.k == K.tnone {
                return tc_res(t_unk(), fail(st, "no matching overload of '" + disp(name) + "'", node.line, node.col))
            }
            return overload_value(st, node, found, [selected])
        }
    }
    if (node.k == K.func) {
        let f = node as Func;
        let i = 0;
        while (i < len(f.params) && i < len(ptypes)) {
            if (f.ptypes[i].k == K.tnone) {
                f.ptypes[i] = ptypes[i];
            } else if (!tcompat(ptypes[i], f.ptypes[i])) {
                st = fail(st, "closure parameter " + (i + 1) as str + ": expected " + tstr(ptypes[i]) + ", got " + tstr(f.ptypes[i]), node.line, node.col);
            };
            i++;
        };
        typeof_expr(st, node)
    } else {
        let r = typeof_expr(st, node);
        let ft = unfold(r.typ);
        if (ft.k == K.tfunc) {
            let tf = ft as TFunc;
            let i = 0;
            while (i < len(tf.args) && i < len(ptypes)) {
                if (!tcompat(ptypes[i], tf.args[i])) {
                    st = fail(st, "closure argument " + (i + 1) as str + ": expected " + tstr(ptypes[i]) + ", got " + tstr(tf.args[i]), node.line, node.col);
                };
                i++;
            };
        } else if (ft.k != K.tunk) {
            st = fail(st, "expected a closure, got " + tstr(r.typ), node.line, node.col);
        };
        tc_res(r.typ, st)
    }
};

// Lower fold into a single subject binding and an ordinary typed branch.
// Both handlers are checked, but only the selected expression is evaluated.
def typeof_fold(st: TcSt, node: Call, dot: Dot, result: Type, parts: TryParts) -> TcRes {
    if len(node.args) != 2 || len(node.names) != 0 {
        return tc_res(t_unk(), fail(st, "Result.fold expects success and error callbacks", node.line, node.col))
    }
    let name = "$fold" + node.eid as str;
    let binding = let_of(st, name, dot.obj, result);
    let calls: [Node] = [];
    let out = t_unk();
    let cases = union_parts(result);
    let success = teq(cases[0], parts.err) ? cases[1] : cases[0];
    let ln = node.line;
    let cl = node.col;
    for i, callback in node.args {
        let param = i == 0 ? parts.ok : parts.err_payload;
        let params: [Type] = [];
        if param.k != K.tvoid { params += param; }
        let r = typeof_closure_want(st, callback, params);
        st = r.st;
        if r.typ.k != K.tfunc { return tc_res(t_unk(), st) }
        let ft = r.typ as TFunc;
        if len(ft.args) != len(params) {
            return tc_res(t_unk(), fail(st, "wrong callback arity in Result.fold", callback.line, callback.col))
        }
        if i == 0 { out = ft.ret; }
        else if !tcompat(ft.ret, out) && tcompat(out, ft.ret) { out = ft.ret; }
        else { st = expect_type(st, ft.ret, out, "Result.fold error callback", callback.line, callback.col); }
        let args: [Node] = [];
        if param.k != K.tvoid {
            let member = i == 0 ? success : parts.err;
            let subject = cond_leaf(st, node, K.id, name, result);
            let obj = typed(st, { eid: facts.fresh_eid(st.cu), k: K.narrow, e: subject, typ: member, line: ln, col: cl }, member);
            args += typed(st, { eid: facts.fresh_eid(st.cu), k: K.dot, obj, key: i == 0 ? "value" : "error", line: ln, col: cl, nline: ln, ncol: cl }, param);
            heap_context(st, args[0], param, ft.args[0]);
        }
        calls += typed(st, { eid: facts.fresh_eid(st.cu), k: K.call, callee: callback, args, names: [], order: [], line: ln, col: cl }, ft.ret);
    }
    // A handler may return a member of the other handler's union.
    // As in a written if-expression, convert inside the selected arm.
    for i, call in calls {
        heap_context(st, call, facts.checked_type(st.cu, call), out);
        calls[i] = arm_as(st, call, out);
    }
    let test = typed(st, { eid: facts.fresh_eid(st.cu), k: K.rectest, e: cond_leaf(st, node, K.id, name, result), typ: parts.err, line: ln, col: cl }, type_node({ k: K.tbool }));
    let branch = typed(st, { eid: facts.fresh_eid(st.cu), k: K.kw_if, cond: test, then: calls[1], els: calls[0], has_else: true, line: ln, col: cl }, out);
    lower_site(st, node, typed_block(st, [binding, branch], out));
    tc_res(out, st)
}

def closure_ret(t: Type) -> Type {
    if (t.k == K.tfunc) { let f = t as TFunc; f.ret } else { t_unk() }
};

// `xs.fill(v)` writes v over every element, `xs.fill(i => ...)` what the
// function gives for each index. Both give xs.
def typeof_fill(st: TcSt, node: Call, elem: Type, at: Type) -> TcRes {
    let of = (node.callee as Dot).obj;
    st = const_store_typed(st, of, at, node.line, node.col);
    if len(node.args) != 1 { return tc_res(at, fail(st, "'array.fill' takes 1 arg, got " + len(node.args) as str, node.line, node.col)) }
    let before = len(st.errors);
    let long_t = type_node({ k: K.tlong });
    let arg = node.args[0];
    let made = arg.k == K.func && elem.k != K.tfunc;
    let r = made ? typeof_closure_want(st, arg, [long_t]) : typeof_want(st, arg, elem);
    st = r.st;
    if !made && r.typ.k == K.tfunc && elem.k != K.tfunc { made = true }
    let ft = unfold(r.typ);
    if made && ft.k == K.tfunc {
        if len((ft as TFunc).args) != 1 { return tc_res(at, fail(st, "'array.fill' calls its function with the index, got " + tstr(r.typ), node.line, node.col)) }
        st = expect_type(st, (ft as TFunc).ret, elem, "'array.fill' value", node.line, node.col)
    } else { st = expect_value(st, r.typ, elem, arg, "'array.fill' arg", node.line, node.col) }
    if r.typ.k == K.tunk || len(st.errors) > before { return tc_res(at, st) }
    let n = facts.fresh_eid(st.cu) as str;
    let bind = let_of(st, "$filled" + n, of, at);
    let i = "$at" + n;
    let v = cond_leaf(st, node, K.id, "$with" + n, made ? r.typ : elem);
    let value: Node = { eid: facts.fresh_eid(st.cu), k: K.void, line: node.line, col: node.col };
    // A function written here is the body of the loop.
    let inline = arg.k == K.func && made && !returns_in((arg as Func).body) && !flow_writes_in((arg as Func).body, (arg as Func).params[0]);
    if inline { i = (arg as Func).params[0]; v = (arg as Func).body }
    else { value = let_of(st, "$with" + n, arg, made ? r.typ : elem) }
    if made && !inline { v = typed(st, { eid: facts.fresh_eid(st.cu), k: K.call, callee: v, args: [cond_leaf(st, node, K.id, i, long_t)], names: [], order: [], line: node.line, col: node.col }, (ft as TFunc).ret) }
    let put: Node = { eid: facts.fresh_eid(st.cu), k: K.idxassign, arr: cond_leaf(st, node, K.id, "$filled" + n, at), idx: cond_leaf(st, node, K.id, i, long_t), v, line: node.line, col: node.col };
    let count: Node = { eid: facts.fresh_eid(st.cu), k: K.call, callee: cond_leaf(st, node, K.id, "len", long_t), args: [cond_leaf(st, node, K.id, "$filled" + n, at)], names: [], order: [], line: node.line, col: node.col };
    let body: Node = { eid: facts.fresh_eid(st.cu), k: K.block, stmts: [put], line: node.line, col: node.col };
    let loop: Node = { eid: facts.fresh_eid(st.cu), k: K.forrange, name: i, lo: cond_leaf(st, node, K.num, "0", long_t), hi: count, body, line: node.line, col: node.col };
    st = typeof_expr(st, loop).st;
    lower_site(st, node, typed_block(st, [bind, value, loop, cond_leaf(st, node, K.id, "$filled" + n, at)], at));
    tc_res(at, st)
}

// A `return` of this function's own, not of one inside it.
def returns_in(n: Node) -> bool {
    if n.k == K.ret { return true }
    if n.k == K.func { return false }
    let found = false;
    node_each_child(n, child => { if !found { found = returns_in(child) } });
    found
}

// A rank is part of the type, never inferred from runtime array length.
// Literal shapes are scalar arguments, not temporary array allocations.
// The two case records of a reshape borrow their enclosing descriptor.
// A field projection is safe: a View copies its metadata and an error is
// just its payload. A bare case cannot be turned into a separately owned
// record by a cast. Check the lowered tree so implicit narrowing in match,
// if-let and flow typing follows exactly the same rule as an explicit cast.
def borrowed_case(cu: CheckedUnit, n: Node, names: {str => long}) -> bool {
    if n.k == K.id { return (n as Leaf).v in names }
    if !(n.k in [K.cast, K.narrow, K.convert]) { return false }
    let c = n as Narrow;
    let src = facts.checked_type(cu, c.e);
    src.k == K.tunion && view_rank(src) > 0 && c.typ.k in [K.trec, K.tpat]
}

def check_view_cases(st: TcSt, n: Node, names: {str => long}, depth: long, project: bool) -> void {
    if borrowed_case(st.cu, n, names) {
        let captured = n.k == K.id && names[(n as Leaf).v]! != depth;
        if !project || captured || n.k == K.convert {
            fail(st, "cannot retain a borrowed view Result case; keep the Result or extract .value or .error", n.line, n.col);
            return;
        }
    }
    if n.k == K.decl {
        let d = n as Decl;
        if borrowed_case(st.cu, d.v, names) {
            if d.typ.k != K.tunion { names[d.name] = depth }
            // Only another inline Result snapshots a whole borrowed case.
            // A wider union would keep the pointer into this stack frame.
            self(st, d.v, names, depth, d.typ.k != K.tunion || view_rank(d.typ) > 0);
            return;
        }
    }
    let read = n.k == K.dot || n.k == K.rectest || (n.k == K.cast && view_rank((n as Narrow).typ) > 0);
    let child_depth = n.k == K.func ? depth + 1 : depth;
    node_each_child(n, child => check_view_cases(st, child, names, child_depth, read));
}

def typeof_view(st: TcSt, node: Call, dot: Dot, base: Type) -> TcRes {
    let n = len(node.args);
    let integer = type_node({ k: K.tlong });
    if len(node.names) != 0 { return tc_res(t_unk(), fail(st, "view operations use positional arguments", node.line, node.col)) }
    if dot.key != "view" {
        let view = base as TFix;
        if view.n != 2 || !(dot.key in ["at", "clamped"]) {
            return tc_res(t_unk(), fail(st, tstr(base) + " has no method '" + dot.key + "'", node.line, node.col))
        }
        if n != (dot.key == "at" ? 3 : 2) {
            return tc_res(t_unk(), fail(st, "wrong number of view sampling arguments", node.line, node.col))
        }
        for i, arg in node.args {
            let want = i < 2 ? integer : view.of;
            let r = typeof_want(st, arg, want);
            st = expect_value(r.st, r.typ, want, arg, "view sample", arg.line, arg.col);
        }
        return tc_res(view.of, st)
    }
    if n != 1 { return tc_res(t_unk(), fail(st, "view expects one shape", node.line, node.col)) }
    let shape = node.args[0];
    let rank = 0;
    if shape.k == K.array {
        let dims = (shape as ArrLit).elems;
        rank = len(dims);
        for dim in dims {
            let r = typeof_expr(st, dim);
            st = expect_type(r.st, r.typ, integer, "view dimension", dim.line, dim.col);
        }
        facts.checked_set_type(st.cu, shape, type_node({ k: K.tarrfix, of: integer, n: rank }));
    } else {
        let r = typeof_expr(st, shape);
        st = r.st;
        if r.typ.k == K.tarrfix && (r.typ as TFix).of.k == K.tlong { rank = (r.typ as TFix).n }
    }
    if rank <= 0 {
        return tc_res(t_unk(), fail(st, "view requires a nonempty shape with statically known rank (use [h, w] or [long; N])", shape.line, shape.col))
    }
    if rank > parser.max_view_rank() {
        return tc_res(t_unk(), fail(st, "view rank exceeds " + parser.max_view_rank() as str, shape.line, shape.col))
    }
    let elem = base.k == K.tview ? (base as TFix).of : arr_elem_of(base);
    let v = type_node({ k: K.tview, n: rank, of: elem });
    if is_readonly(base) || const_root(st, dot.obj) != "" { v = read_view(v); }
    tc_res(result_type(v, type_node({ k: K.tshape })), st)
}

// `arr.m(...)`; `at` is the already-checked receiver type.
def typeof_arr_method(st: TcSt, node: Call, key: str, at: Type) -> TcRes {
    let dot = node.callee as Dot;
    let elem = arr_elem_of(at);
    let args: [Node] = node.args;
    let na = len(args);
    let what = "'array." + key + "'";
    if (key == "pop" || key == "shift" || key == "deq") {
        st = const_store_typed(st, dot.obj, at, node.line, node.col);
        st = arr_fixed_guard(st, at, key, node.line, node.col);
        if (na != 0) {
            st = fail(st, what + " takes no args, got " + na as str, node.line, node.col);
        };
        tc_res(type_node({ k: K.topt, of: elem }), st)
    } else if (key == "peek") {
        if (na != 0) {
            st = fail(st, what + " takes no args, got " + na as str, node.line, node.col);
        };
        tc_res(type_node({ k: K.topt, of: elem }), st)
    } else if (key == "push" || key == "enq" || key == "unshift") {
        st = const_store_typed(st, dot.obj, at, node.line, node.col);
        st = arr_fixed_guard(st, at, key, node.line, node.col);
        if (na != 1) {
            st = fail(st, what + " takes 1 arg, got " + na as str, node.line, node.col);
        } else {
            let r = typeof_want(st, args[0], elem);
            st = expect_value(r.st, r.typ, elem, args[0], what + " arg", node.line, node.col);
        };
        tc_res(type_node({ k: K.tlong }), st)
    } else if (key == "insert") {
        st = const_store_typed(st, dot.obj, at, node.line, node.col);
        st = arr_fixed_guard(st, at, key, node.line, node.col);
        if (na != 2) {
            st = fail(st, what + " takes 2 args, got " + na as str, node.line, node.col);
        } else {
            let ri = typeof_expr(st, args[0]);
            st = ri.st;
            st = expect_type(st, ri.typ, type_node({ k: K.tlong }), what + " index", node.line, node.col);
            let rv = typeof_want(st, args[1], elem);
            st = expect_value(rv.st, rv.typ, elem, args[1], what + " value", node.line, node.col);
        };
        tc_res(type_node({ k: K.tvoid }), st)
    } else if (key == "remove") {
        st = const_store_typed(st, dot.obj, at, node.line, node.col);
        st = arr_fixed_guard(st, at, key, node.line, node.col);
        if (na < 1 || na > 2) {
            st = fail(st, what + " takes 1 or 2 args, got " + na as str, node.line, node.col);
        } else {
            let ri = typeof_expr(st, args[0]);
            st = ri.st;
            st = expect_type(st, ri.typ, type_node({ k: K.tlong }), what + " index", node.line, node.col);
            if (na == 2) {
                let rl = typeof_expr(st, args[1]);
                st = rl.st;
                st = expect_type(st, rl.typ, type_node({ k: K.tlong }), what + " count", node.line, node.col);
            };
        };
        if (na == 2) { tc_res(type_node({ k: K.tarr, of: elem }), st) } else { tc_res(elem, st) }
    } else if key == "fill" {
        typeof_fill(st, node, elem, at)
    } else if (key == "flat") {
        if (na != 0) {
            st = fail(st, what + " takes no args, got " + na as str, node.line, node.col);
        };
        let inner = arr_elem_of(elem);
        if (elem.k != K.tarr && elem.k != K.tarrfix) {
            st = fail(st, what + " needs an array of arrays, got " + tstr(at), node.line, node.col);
        };
        tc_res(type_node({ k: K.tarr, of: inner }), st)
    } else if (key == "index") {
        if (na != 1) {
            st = fail(st, what + " takes 1 arg, got " + na as str, node.line, node.col);
        } else {
            let r = typeof_expr(st, args[0]);
            st = r.st;
            heap_context(st, args[0], r.typ, elem);
            st = expect_value(st, r.typ, elem, args[0], what + " value", node.line, node.col);
        };
        tc_res(type_node({ k: K.tlong }), st)
    } else if (key in ["foreach", "map", "filter", "all", "some", "find"]) {
        if (na != 1) {
            st = fail(st, what + " takes 1 arg, got " + na as str, node.line, node.col);
            tc_res(t_unk(), st)
        } else {
            let ptypes: [Type] = [];
            ptypes += elem;
            ptypes += type_node({ k: K.tlong });
            let rf = typeof_closure_want(st, args[0], ptypes);
            st = rf.st;
            let rt = closure_ret(rf.typ);
            if (key == "map") {
                tc_res(type_node({ k: K.tarr, of: rt }), st)
            } else if (key == "filter") {
                st = expect_type(st, rt, type_node({ k: K.tbool }), what + " predicate", node.line, node.col);
                // The predicate decides the result length, even for [T; N].
                tc_res(filter_result(at), st)
            } else if (key == "all" || key == "some") {
                st = expect_type(st, rt, type_node({ k: K.tbool }), what + " predicate", node.line, node.col);
                tc_res(type_node({ k: K.tbool }), st)
            } else if (key == "find") {
                st = expect_type(st, rt, type_node({ k: K.tbool }), what + " predicate", node.line, node.col);
                tc_res(type_node({ k: K.topt, of: elem }), st)
            } else {
                tc_res(type_node({ k: K.tvoid }), st)
            }
        }
    } else if (key == "reduce") {
        if (na != 2) {
            st = fail(st, what + " takes 2 args, got " + na as str, node.line, node.col);
            tc_res(t_unk(), st)
        } else {
            let ri = typeof_expr(st, args[1]);
            st = ri.st;
            let acc = ri.typ;
            let ptypes: [Type] = [];
            ptypes += acc;
            ptypes += elem;
            let rf = typeof_closure_want(st, args[0], ptypes);
            st = rf.st;
            st = expect_type(st, closure_ret(rf.typ), acc, what + " reducer", node.line, node.col);
            tc_res(acc, st)
        }
    } else if (key == "sort" || key == "sorted") {
        if (key == "sort") { st = const_store_typed(st, dot.obj, at, node.line, node.col); };
        if (na != 1) {
            st = fail(st, what + " takes 1 arg, got " + na as str, node.line, node.col);
            tc_res(t_unk(), st)
        } else {
            let ptypes: [Type] = [];
            ptypes += elem;
            ptypes += elem;
            let rf = typeof_closure_want(st, args[0], ptypes);
            st = rf.st;
            st = expect_type(st, closure_ret(rf.typ), type_node({ k: K.tlong }), what + " comparator", node.line, node.col);
        };
        tc_res(at, st)
    } else {
        st = fail(st, "array has no method '" + key + "'", node.line, node.col);
        for i in 0..na {
            st = (typeof_expr(st, args[i])).st;
        };
        tc_res(t_unk(), st)
    }
};

// Declare only the selected builtin implementations. Direct intrinsic
// calls retain their own lowering and diagnostics.
let builtin_decls: [Node] = [];
let numeric_imports: {str => str} = {};
def builtin_definitions() -> [Node] { builtin_decls }
def numeric_name(name: str) -> str {
    if numeric_arity(name) != 0 { return name }
    if len(numeric_imports) > 0 { return numeric_imports[name] ?? "" }
    ""
}
type BuiltinMember = { st: TcSt, name: str }
def numeric_member(st: TcSt, op: str, t: Type) -> BuiltinMember {
    let prefix = "y_num_";
    if unsigned_word(t) { prefix = "y_num_u" }
    else if t.k == K.tf32 { prefix = "y_num_e" }
    else if t.k == K.tfloat { prefix = "y_num_f" }
    else if t.k == K.tbigint { prefix = "y_bigint_" }
    let args: [Type] = [];
    for i in 0..numeric_arity(op) { args += t }
    builtin_member(st, "$numeric_" + prefix + op, prefix + op, args, t)
}

// As values these intrinsics use their full, fixed signatures, including
// the offset on searches. join has a polymorphic array parameter.
def string_member(st: TcSt, key: str, sm: StrMethod) -> BuiltinMember {
    let label = sm.fn.starts_with("y_") ? sm.fn : "y_str_" + sm.fn;
    if sm.fn == "bytes" { label = "y_str_to_bytes" }
    else if sm.fn == "index_of" { label = "y_str_index" }
    else if sm.fn == "last_index_of" { label = "y_str_lastidx" }
    let args: [Type] = [{ k: K.tstr }];
    args += sm.params;
    builtin_member(st, key + "$string", label, args, sm.ret)
}

def builtin_member(st: TcSt, name: str, label: str, args: [Type], t: Type) -> BuiltinMember {
    if lookup(st.bindings, name).kind != "" { return { st, name } }
    let params: [str] = [];
    for i in 0..len(args) { params += name + "$p" + i as str }
    let body: [Node] = [];
    let kind = "native";
    if label == "y_num_uabs" {
        // Unsigned absolute value is the identity.
        kind = "def";
        label = "";
        body += { eid: facts.fresh_eid(st.cu), k: K.id, v: params[0], line: 0, col: 0 };
        facts.checked_set_type(st.cu, body[0], t);
        st = st_bind(st, params[0], t, "param", 0, 0)
    }
    let fn: Func = { eid: facts.fresh_eid(st.cu), k: K.func, params, ptypes: args, ret: t, defs: [], ppos: [], arrow: false, eff: 0,
        label, body: { eid: facts.fresh_eid(st.cu), k: K.block, stmts: body, line: 0, col: 0 }, line: 0, col: 0 };
    builtin_decls += { eid: facts.fresh_eid(st.cu), k: K.decl, kind, name, typ: { k: K.tnone }, v: fn, nline: 0, ncol: 0, line: 0, col: 0 };
    let ft: Type = { k: K.tfunc, args, ret: t, eff: 0 };
    facts.checked_set_type(st.cu, fn, ft);
    facts.checked_set_type(st.cu, fn.body, t);
    { st: st_bind(st, name, ft, "func", -1, -1), name }
}

def numeric_arity(name: str) -> long {
    if (name == "min" || name == "max") { 2 }
    else if (name == "abs") { 1 }
    else if (name == "clamp") { 3 }
    else { 0 }
};

// Use arithmetic promotion, including for unary abs. Choose the type across
// *all* arguments before checking any conversion: clamp(x, lo, hi) can widen
// to bigint or float because of hi alone.
def typeof_numeric(st: TcSt, node: Call, original: Node, name: str, count: long) -> TcRes {
    if (len(node.args) != count) {
        let noun = if (count == 1) { " argument" } else { " arguments" };
        return tc_res(t_unk(), fail(st, name + " takes exactly " + count as str + noun, node.line, node.col));
    };
    let before = len(st.errors);
    let actual: [Type] = [];
    let result: Type = { k: K.tlong };
    foreach (arg in node.args) {
        let r = typeof_expr(st, arg);
        st = r.st;
        let t = unfold(r.typ);
        actual += t;
        result = type_numeric_result(result, t);
    };
    if result.k == K.tfloat && actual.some(t => t.k == K.tf32) {
        result = type_node({ k: K.tf32 });
        for i in 0..count {
            if actual[i].k == K.tfloat && !is_untyped_float_lit(node.args[i]) { result = actual[i]; break }
        }
    }
    for i in 0..count {
        let arg = node.args[i];
        let t = actual[i];
        if (t.k == K.tunk) { continue; };
        if (!is_num_kind(t)) {
            st = fail(st, name + " argument " + (i + 1) as str + ": expected a number, got " + tstr(t), arg.line, arg.col);
        } else {
            if (!tcompat(t, result)) {
                st = expect_value(st, t, result, arg, name + " argument " + (i + 1) as str, arg.line, arg.col);
            };
            if (result.k == K.tbigint) { heap_context(st, arg, t, result); };
        };
    };
    if len(st.errors) > before { return tc_res(result, st) }
    let member = numeric_member(st, name, result);
    overload_select(member.st, node, original, [member.name], actual)
};

// A work item is a capability supplied by dispatch. Only the receiver in
// the immediately enclosing compute function can use it, never a capture.
let tc_work = "";

def typeof_work(st: TcSt, node: Call, dot: Dot) -> TcRes {
    let key = dot.key;
    facts.checked_set_type(st.cu, dot.obj, type_node({ k: K.twork }));
    if tc_index { tci_note(dot.obj, type_node({ k: K.twork })); }
    let args: [Type] = [];
    let result: Type = { k: K.tlong };
    if key in ["shared_f32", "shared_i32", "shared_u32"] {
        args += type_node({ k: K.tlong });
        if len(node.args) != 1 { st = fail(st, key + " takes 1 constant integer size", node.line, node.col); }
        else { st = gpu_size_arg(st, node.args[0], key + " size", 16384); }
        let elem: Type = key == "shared_f32" ? { k: K.tf32 } : { k: K.tint, w: 4, sg: key == "shared_i32", be: false };
        result = { k: K.tarr, of: elem };
    } else if key in ["global_x", "global_y", "global_z", "local_x", "local_y", "local_z",
        "group_x", "group_y", "group_z", "size_x", "size_y", "size_z", "barrier"] {
        if len(node.args) { st = fail(st, key + " takes no arguments", node.line, node.col); }
        if key == "barrier" { result = { k: K.tvoid }; }
    } else {
        return tc_res(t_unk(), fail(st, "WorkItem has no method '" + key + "'", dot.nline, dot.ncol))
    }
    let ft: Type = { k: K.tfunc, args, ret: result, eff: 0 };
    facts.checked_set_type(st.cu, dot, ft);
    if tc_index { tci_note_key(dot.nline * 65536 + dot.ncol, ft); }
    tc_res(result, st)
}

// The pair is checked once all named functions are available. Its result is
// ordinary data; there is no shader parser or source compiler at run time.
def raster_type() -> Type {
    let text: Type = { k: K.tstr };
    let word: Type = { k: K.tlong };
    { k: K.trec, fields: [
        { name: "vertex", typ: text, opt: false }, { name: "fragment", typ: text, opt: false },
        { name: "layout", typ: { k: K.tarr, of: word }, opt: false },
        { name: "vectors", typ: word, opt: false }, { name: "samplers", typ: word, opt: false }
    ] }
}

def typeof_raster(st: TcSt, node: Call, mode: str) -> TcRes {
    let pair = mode == "gpu_raster";
    let result = pair ? raster_type() : type_node({ k: K.tstr });
    let count = pair ? 2 : 1;
    let compact = !pair && len(node.args) == 2;
    if compact {
        let opt = node.args[1];
        if opt.k != K.str || (opt as Leaf).v != "compact" {
            return tc_res(result, fail(st, mode + " expects the literal \"compact\" as its second argument", opt.line, opt.col))
        }
        st = typeof_expr(st, opt).st;
    }
    if (!compact && len(node.args) != count) || node.args[0].k != K.id || (pair && node.args[1].k != K.id) {
        let what = pair ? "two named stage functions (vertex, fragment)" : "a named shader function";
        return tc_res(result, fail(st, mode + " expects " + what, node.line, node.col))
    }
    for i in 0..count {
        let a = node.args[i];
        let r = typeof_expr(st, a);
        st = r.st;
        if r.typ.k != K.tfunc && r.typ.k != K.tunk {
            return tc_res(result, fail(st, mode + " expects a function, got " + tstr(r.typ), a.line, a.col))
        }
    }
    st.rasters += { statement: st.statement, eid: node.eid, line: node.line, col: node.col, mode, compact,
        vertex: pair ? (node.args[0] as Leaf).v : "", fragment: (node.args[pair ? 1 : 0] as Leaf).v };
    tc_res(result, st)
}

def raster_literal(st: TcSt, site: RasterSite, p: raster.Program) -> Node {
    let at: Node = { eid: site.eid, k: K.void, line: site.line, col: site.col };
    let word: Type = { k: K.tlong };
    let text: Type = { k: K.tstr };
    let dims: [Node] = [];
    for width in p.layout { dims += cond_leaf(st, at, K.num, width as str, word) }
    let layout = typed(st, { eid: facts.fresh_eid(st.cu), k: K.array, elems: dims,
        line: site.line, col: site.col }, type_node({ k: K.tarr, of: word }));
    let vals: [Node] = [cond_leaf(st, at, K.str, p.vertex, text), cond_leaf(st, at, K.str, p.fragment, text),
        layout, cond_leaf(st, at, K.num, p.vectors as str, word), cond_leaf(st, at, K.num, p.samplers as str, word)];
    typed(st, { eid: site.eid, k: K.rec, keys: ["vertex", "fragment", "layout", "vectors", "samplers"],
        vals, line: site.line, col: site.col }, raster_type())
}

def check_rasters(st: TcSt, ast: Block) -> TcSt {
    let names: {str => Func} = {};
    for s in ast.stmts {
        if s.k == K.decl && (s as Decl).v.k == K.func { names[(s as Decl).name] = (s as Decl).v as Func }
    }
    let owners: {long => bool} = {};
    for site in st.rasters {
        if site.eid in st.lower { continue }
        if site.mode != "gpu_raster" {
            if !(site.fragment in names) {
                st = fail(st, site.mode + " requires a top-level function in this compilation unit", site.line, site.col);
                continue
            }
            match raster.compile_scene(st.cu, names, site.fragment, site.mode, site.compact) {
                { error: e } => { st = fail(st, e.message, e.line, e.col) },
                { value: source } => {
                    st.lower[site.eid] = typed(st, { eid: site.eid, k: K.str, v: source,
                        line: site.line, col: site.col }, type_node({ k: K.tstr }));
                    owners[site.statement] = true
                }
            }
            continue
        }
        if !(site.vertex in names) || !(site.fragment in names) {
            st = fail(st, "gpu_raster requires two top-level functions in this compilation unit", site.line, site.col);
            continue
        }
        let v = names[site.vertex]!;
        let f = names[site.fragment]!;
        facts.pin_body(st.cu, v);
        facts.pin_body(st.cu, f);
        match raster.compile_raster(st.cu, v, f) {
            { error: e } => { st = fail(st, e.message, e.line, e.col) },
            { value: p } => {
                st.lower[site.eid] = raster_literal(st, site, p);
                owners[site.statement] = true
            }
        }
    }
    // A large unit parks inactive function bodies. Re-open only the
    // statements containing a pipeline, leaving the others on tape.
    for i, s in ast.stmts {
        if !(s.eid in owners) { continue }
        facts.open_stmt(st.cu, s);
        let n = lower_expr(st, s);
        ast.stmts[i] = n;
        if n.k == K.decl && (n as Decl).v.k == K.func { facts.save_body(st.cu, (n as Decl).v as Func) }
    }
    st.lower = {};
    st
}

def typeof_program(st: TcSt, node: Call, mode: str) -> TcRes {
    let args = node.args;
    let dispatch = mode == "gpu_kernel";
    let result = hostkern.program_type();
    if len(args) != 1 && !(dispatch && len(args) == 4) {
        return tc_res(result, fail(st, mode + " expects a compute function (or fn, lx, ly, lz)", node.line, node.col))
    }
    let rf = typeof_expr(st, args[0]);
    st = rf.st;
    let ft = unfold(rf.typ);
    if ft.k != K.tfunc && ft.k != K.tunk {
        return tc_res(result, fail(st, mode + " requires a function, got " + tstr(ft), node.line, node.col))
    }
    let size = [64, 1, 1];
    if len(args) == 4 {
        for i in 1..4 {
            st = gpu_size_arg(st, args[i], "workgroup size", 1024);
            size[i - 1] = integer_constant(args[i], false) ?? 1;
        }
        if size[0] * size[1] * size[2] > 1024 || size[2] > 64 {
            st = fail(st, "workgroup size exceeds 1024 lanes or 64 z lanes", node.line, node.col);
        }
    }
    // The raw shader is still a relocatable YGPK0001 string. Its host entry
    // is a separate ordinary function value, never bytes in that string.
    let name = "$group" + node.eid as str;
    // A named function is looked up in the lowered module. Keep the
    // same lowered body for an inline kernel (notably shared sizes).
    let arg = args[0].k == K.func ? lower_expr(st, args[0]) : args[0];
    if arg.k == K.id && len(st.cu.store.cold) { arg = { ...(arg as Leaf) } }
    st.kernels += { arg, mode, name, size };
    let raw = typed(st, { ...node, eid: facts.fresh_eid(st.cu) }, type_node({ k: K.tstr }));
    let group = cond_leaf(st, node, K.id, name, hostkern.group_type());
    lower_site(st, node, typed(st, {eid: node.eid, k: K.rec, keys: ["raw", "group"], vals: [raw, group],
        line: node.line, col: node.col}, result));
    tc_res(result, st)
}

// Check once before constructing host loops or either shader.
def check_gpu_callback(f: Func, ret: Type, mode: str) -> str {
    let arity = mode == "gpu_reduce_kernel" ? 2 : 1;
    let prefix = mode + " requires ";
    if len(f.params) != arity {
        return prefix + "a callback with " + (arity == 1 ? "1 parameter" : "2 parameters")
    }
    let elem = unfold(f.ptypes[0]);
    if !(elem.k in [K.tf32, K.tfloat, K.tlong] || elem.k == K.tint && int_width(elem) in [-32, 32]) {
        return prefix + "a numeric scalar element type"
    }
    if arity == 2 && !teq(elem, f.ptypes[1]) { return prefix + "matching parameter types" }
    if mode == "gpu_filter_kernel" {
        if ret.k != K.tbool { return prefix + "a callback returning bool" }
    } else if !teq(elem, ret) { return prefix + "a callback returning its element type" }
    ""
}

// Generate after checking all source declarations: kernels may be forward
// references. Recheck the ordinary Y loops, including scratch and indexing.
def check_host_kernels(st: TcSt, ast: Block) -> TcSt {
    let sites = st.kernels;
    for site in sites {
        let source = site.arg;
        if source.k == K.id {
            let name = (source as Leaf).v;
            for n in ast.stmts {
                if n.k == K.decl && (n as Decl).name == name { source = (n as Decl).v; break; }
            }
        }
        if source.k != K.func {
            st = fail(st, "gpu_kernel requires a top-level compute function or lambda", source.line, source.col);
            continue
        }
        let f = source as Func;
        facts.pin_body(st.cu, f);
        let ret = f.ret.k == K.tnone ? facts.checked_ret(st.cu, f) : f.ret;
        if site.mode == "gpu_kernel" {
            if ret.k != K.tvoid {
                st = fail(st, "gpu_kernel requires a function returning void", f.line, f.col);
                continue
            }
            if !len(f.ptypes) || f.ptypes[0].k != K.twork {
                st = fail(st, "gpu_kernel requires a compute kernel with a leading WorkItem parameter", f.line, f.col);
                continue
            }
        } else {
            let msg = check_gpu_callback(f, ret, site.mode);
            if msg != "" { st = fail(st, msg, f.line, f.col); continue }
        }
        let locals: {str => Type} = {};
        node_walk(f.body, n => {
            if n.k == K.decl {
                let name = (n as Decl).name;
                locals[name] = lookup(st.bindings, name).typ;
            }
            true
        });
        let generated = hostkern.lower(site, f, locals);
        if generated.k == K.err {
            st = fail(st, (generated as Err).msg, generated.line, generated.col);
            continue
        }
        let ids = {next: st.cu.max_eid};
        let decl = number_node(ids, generated);
        facts.checked_ensure(st.cu, ids.next);
        // Only top-level arrays emitted by group_scratch, never an
        // arbitrary array in the source kernel or its callbacks.
        let entry = (decl as Decl).v as Func;
        for item in (entry.body as Block).stmts {
            if item.k == K.decl && (item as Decl).v.k == K.arrrep {
                st.cu.group_scratch[(item as Decl).v.eid] = true;
            }
        }
        st = typeof_expr(st, decl).st;
        ast.stmts += len(st.lower) ? lower_expr(st, decl) : decl;
        st.lower = {};
    }
    st
}

// Shader dimensions are embedded in the descriptor. Fold only expressions
// that can be discarded without skipping side effects.
def gpu_size_arg(st: TcSt, arg: Node, what: str, limit: long) -> TcSt {
    let r = typeof_expr(st, arg);
    st = expect_value(r.st, r.typ, type_node({ k: K.tlong }), arg, what, arg.line, arg.col);
    let size = integer_constant(arg, false);
    if size == none || size! < 1 || size! > limit {
        return fail(st, what + " must be a constant integer in 1.." + limit as str, arg.line, arg.col)
    }
    let lit: Node = { eid: arg.eid, k: K.num, v: size! as str, line: arg.line, col: arg.col };
    lower_site(st, arg, lit);
    st
}

// Fixed signatures share arity checks, ordered evaluation and type checking.
// Most validate each argument immediately; split historically evaluates both first.
def typeof_fixed(st: TcSt, node: Call, spec: BuiltinSpec) -> TcRes {
    if (len(node.args) != len(spec.args)) {
        return tc_res(spec.bad, fail(st, spec.arity, node.line, node.col));
    };
    let actual: [Type] = [];
    for i in 0..len(node.args) {
        let result = typeof_expr(st, node.args[i]);
        st = result.st;
        if (spec.deferred) { actual += result.typ; }
        else if (spec.args[i].k != K.tnone) {
            st = expect_type(st, result.typ, spec.args[i], spec.contexts[i], node.line, node.col);
        };
    };
    if (spec.deferred) {
        for i in 0..len(actual) {
            st = expect_type(st, actual[i], spec.args[i], spec.contexts[i], node.line, node.col);
        };
    };
    tc_res(spec.ret, st)
};

// Casts out of Node can copy. Record checked replacements, then rebuild
// only statements that contain them. All later passes see ordinary calls,
// including nested calls in a receiver or in an argument.
// A replacement denotes the original expression. Keep its ID so
// conversions recorded by the enclosing expression remain attached.
def lower_site(st: TcSt, original: Node, replacement: Node) -> void {
    if original.eid == 0 { return }
    st.lower[original.eid] = replacement
}

def lower_expr(st: TcSt, n: Node) -> Node {
    let eid = n.eid;
    if let some(r) = st.lower[eid] { n = r }
    n = node_map_children(n, child => lower_expr(st, child));
    if len(st.drops) == 0 || st.lower[eid] == none { return n }
    let some(drop) = st.drops[eid] else { return n }
    drop.stmts[1] = lower_expr(st, drop.stmts[1]);
    (drop.stmts[0] as Decl).v = n;
    drop
}

type ReceiverMethod = { identity: str, key: str, name: str, module: str, line: long, own: bool, args: [Type], alternatives: [str] };
type ReceiverCtor = { identity: str, name: str, module: str, line: long };
let tc_methods: [ReceiverMethod] = [];
type ComputedProperty = { identity: str, key: str, module: str, line: long, typ: Type, getter: str, setter: str };
let tc_properties: {str => [ComputedProperty]} = {};
let tc_ctors: [ReceiverCtor] = [];
let method_sites: { long => str } = {};

def register_ctor(name: str, ft: Type, line: long, col: long, errors: [Diag]) -> void {
    let key = parser.ctor_key(name);
    if (key == "") { return; };
    let f = ft as TFunc;
    let ret = f.ret;
    let identity = type_identity(ret);
    if (identity.starts_with("~")) { identity = identity[1:]; };
    if (identity == "") { return; };
    let module = mvis.import_module(line);
    if (line == 0) { module = name[:index_of(name, ".")]; };
    if (line > 0 && !type_owned(ret, module, line)) {
        errors += err_at("constructor 'def new " + key + "' must be declared in the same module as '" + key + "'", line, col);
        return;
    };
    tc_ctors += { identity: identity, name: name, module: module, line: line };
};

// Keep property lookup separate from methods. In particular neither
// accessor creates a free function or an overload with the property name.
def property_of(t: Type, key: str, line: long) -> ComputedProperty? {
    if !len(tc_properties) || !(key in tc_properties) { return none }
    let id = type_identity(t);
    if id.starts_with("~") { id = id[1:] }
    for p in tc_properties[key]! {
        if p.identity == id && !(p.line > 0 && mvis.private_member(mvis.import_file(p.line), key, line) != "") {
            return some(p)
        }
    }
    none
}

def register_property(m: ReceiverMethod, f: TFunc, access: str, col: long, errors: [Diag]) -> void {
    let key = m.key;
    let get = access == "get";
    let why = "";
    if m.line > 0 && !m.own { why = "must be declared with its receiver type" }
    else if unfold(f.args[0]).k != K.trec && !is_value_record(f.args[0]) { why = "requires a record receiver" }
    else if !get && is_value_record(f.args[0]) { why = "cannot write through a copied value receiver" }
    else if receiver_reserved(f.args[0], key) { why = "conflicts with an existing field" }
    else if get && (len(f.args) != 1 || f.ret.k in [K.tvoid, K.tnone, K.tinfer, K.tpend]) { why = "getter needs () and an explicit value result" }
    else if !get && (len(f.args) != 2 || f.ret.k != K.tvoid) { why = "setter needs one argument and -> void" }
    if why != "" {
        errors += err_at("property '" + key + "' " + why, m.line, col);
        return
    }
    let t = get ? f.ret : f.args[1];
    if !(key in tc_properties) { tc_properties[key] = [] }
    let group = tc_properties[key]!;
    for p in group {
        if p.identity != m.identity { continue }
        if (get && p.getter != "") || (!get && p.setter != "") {
            errors += err_at("duplicate " + access + " accessor for '" + key + "'", m.line, col);
        } else if !teq(p.typ, t) {
            errors += err_at("getter and setter types differ for '" + key + "': " + tstr(p.typ) + " and " + tstr(t), m.line, col);
        } else if get { p.getter = m.name } else { p.setter = m.name }
        return
    }
    group += { identity: m.identity, key, module: m.module, line: m.line, typ: t,
        getter: get ? m.name : "", setter: get ? "" : m.name };
}

def register_method(name: str, ft: Type, line: long, col: long, errors: [Diag]) -> void {
    let key = parser.method_key(name);
    if (key == "") { return; };
    let f = ft as TFunc;
    if parser.operator_word(key) != "" { register_operator(name, key, f, line, col, errors); return }
    // Recovery for a refused prefix operator can leave a method-shaped
    // declaration with no receiver. Keep the parser's diagnostic.
    if len(f.args) == 0 { return }
    let receiver = f.args[0];
    let identity = type_identity(receiver);
    if (identity.starts_with("~")) { identity = identity[1:]; };
    if (identity == "") { return; };
    let module = mvis.import_module(line);
    if (line == 0) { module = name[:index_of(name, ".")]; };
    let own = type_owned(receiver, module, line);
    let access = parser.accessor_kind(name);
    if access == "" && property_of(receiver, key, line) != none {
        errors += err_at("method '" + key + "' conflicts with an existing property", line, col);
        return
    }
    // Overloads belong to a single declaration scope. Extensions from
    // different modules must still be ambiguous, regardless of arity.
    let alternatives: [str] = [];
    foreach (prev in tc_methods) {
        if (prev.identity == identity && prev.key == key && prev.module == module &&
            (module != "" || mvis.import_file(prev.line) == mvis.import_file(line))) {
            let same = len(f.args) == len(prev.args);
            for i in 1..len(f.args) {
                if !same || !teq(prev.args[i], f.args[i]) { same = false; break }
            }
            if same || access != "" {
                errors += err_at("duplicate method '" + key + "' on " + identity, line, col);
                return;
            }
            alternatives = prev.alternatives;
        };
    };
    let method: ReceiverMethod = { identity, key, name, module, line, own, args: f.args, alternatives };
    if access == "" { alternatives += name; tc_methods += method }
    else { register_property(method, f, access, col, errors) }
};

// ── operators on declared types ─────────────────────────────────────────

type Operator = { op: str, name: str, args: [Type], module: str, line: long };
let tc_operators: [Operator] = [];

// A type a program gives operators to: a record, a union, an enum, one of its
// cases or a distinct type, by the name it was declared under.
def operand_name(t: Type) -> str {
    let u = unfold(t);
    let name = type_identity(u);
    if name.starts_with("~") { name = name[1:] }
    u.k == K.trec || u.k == K.tunion || is_value_record(u) || name.starts_with("!") ? name : ""
}

// A declared type by its name.
def operand_shown(t: Type) -> str {
    let name = operand_name(t);
    if name.starts_with("!") { name = name[1:] }
    name == "" || name.contains("$") ? tstr(t) : name
}

def register_operator(name: str, op: str, f: TFunc, line: long, col: long, errors: [Diag]) -> void {
    if f.args.some(t => t.k == K.tnone || t.k == K.tunk) { return }
    let what = join(f.args.map(t => operand_shown(t)), " and ");
    if f.args.all(t => operand_name(t) == "") {
        errors += err_at("operator '" + op + "' needs an operand of a declared record, union, enum or distinct type, got " + what, line, col);
        return
    }
    let u = unfold(f.ret);
    // a result still being inferred is checked where the operator is used
    if op == "<" && !(u.k in [K.tbool, K.tinfer, K.tpend, K.tnone, K.tunk]) { errors += err_at("operator '<' must give a bool, got " + tstr(f.ret), line, col) }
    let module = line == 0 ? name[:index_of(name, ".")] : mvis.import_module(line);
    for prev in tc_operators {
        if prev.op == op && prev.module == module && same_operands(prev.args, f.args) && (module != "" || mvis.import_file(prev.line) == mvis.import_file(line)) {
            errors += err_at("operator '" + op + "' on " + what + " is already defined", line, col);
            return
        }
    }
    tc_operators += { op, name, args: f.args, module, line }
}
def same_operands(a: [Type], b: [Type]) -> bool { len(a) == len(b) && a.all((t, i) => operand_name(t) == operand_name(b[i]) && teq(t, b[i])) }

// How far the operand types are from what an operator takes, or -1.
def operator_cost(o: Operator, types: [Type]) -> long {
    let cost = 0;
    let named = false;
    for i in 0..len(types) {
        let want = operand_name(o.args[i]);
        let same = teq(types[i], o.args[i]);
        if want != "" && want == operand_name(types[i]) && same { named = true }
        else if same { cost++ }
        else if is_num_kind(types[i]) && is_num_kind(o.args[i]) && nominal(types[i]) == nominal(o.args[i]) { cost += 2 }
        else if tcompat(types[i], o.args[i]) {
            cost += 2;
            if want != "" && union_member(unfold(o.args[i]), types[i]).k != K.tnone { named = true }
        }
        else { return -1 }
    }
    named ? cost : -1
}

// The operator for these operands: -1 for none, -2 for two that fit alike.
def operator_index(op: str, types: [Type], line: long) -> long {
    let found = -1;
    let best = 0;
    for i in 0..len(tc_operators) {
        let o = tc_operators[i];
        if o.op != op || len(o.args) != len(types) { continue }
        let cost = operator_cost(o, types);
        if cost < 0 || (found >= 0 && cost > best) || !operator_seen(o, line) { continue }
        found = found != -1 && cost == best ? -2 : i;
        best = cost
    }
    found
}

// An operator comes with the types of its own module; one from elsewhere needs
// an import, as a method does.
def operator_seen(o: Operator, line: long) -> bool {
    if o.args.some(t => operand_name(t) != "" && type_owned(t, o.module, o.line)) { return true }
    o.line > 0 && mvis.import_file(line) == mvis.import_file(o.line) || mvis.import_direct(line, o.module, parser.method_key(o.name), o.line)
}

// Whether an operand can go into the call as it is written: checking it again
// there is cheap, and lets a literal take the type the operator wants.
def plain_operand(n: Node) -> bool {
    n.k in [K.id, K.num, K.str, K.char, K.bool, K.bignum] || (n.k == K.un && (n as Un).e.k in [K.num, K.bignum])
}

// `a op b` as a call of the operator, or none when no operator fits. The operands
// were checked already; each is put in a variable first, left to right.
def typeof_operator(st: TcSt, node: Node, op: str, operands: [Node], types: [Type]) -> TcRes? {
    if len(tc_operators) == 0 || types.some(t => t.k == K.tunk) { return none }
    let swap = op == ">" || op == "<=";
    let call_op = op in [">", "<=", ">="] ? "<" : op;
    let index = operator_index(call_op, swap ? [types[1], types[0]] : types, node.line);
    if index == -1 { return none }
    if index == -2 { return some(tc_res(t_unk(), fail(st, "more than one operator '" + op + "' fits " + join(types.map(t => operand_shown(t)), " and "), node.line, node.col))) }
    let o = tc_operators[index];
    mvis.import_use(node.line, o.module, call_op, o.line);
    let stmts: [Node] = [];
    let args: [Node] = [];
    let id = facts.fresh_eid(st.cu) as str;
    for i in 0..len(operands) {
        let want = o.args[swap ? 1 - i : i];
        if plain_operand(operands[i]) && !flow_known(operands[i]) { args += operands[i]; continue }
        let t = types[i];
        if operands[i].k == K.rec || operands[i].k == K.array {
            st = typeof_want(st, operands[i], want).st;
            t = want
        }
        stmts += let_of(st, "$operand" + id + "_" + i as str, operands[i], t);
        args += cond_leaf(st, node, K.id, "$operand" + id + "_" + i as str, t)
    }
    if swap { args = [args[1], args[0]] }
    let call: Node = made_call(st, node, o.name, args);
    let r = typeof_expr(st, call);
    st = r.st;
    let out = r.typ;
    // `def (a: Vec) + (b: Vec) { { x: ..., y: ... } }` gives a Vec.
    if type_identity(out) == "" {
        for t in o.args { if operand_name(t) != "" && teq(out, t) { out = t; break } }
    }
    if call_op == "<" && out.k != K.tbool && out.k != K.tunk {
        return some(tc_res(t_unk(), fail(st, "operator '<' must give a bool, got " + tstr(out), node.line, node.col)))
    }
    let made = typed(st, call, out);
    if op == "<=" || op == ">=" { made = typed(st, { eid: facts.fresh_eid(st.cu), k: K.un, op: "!", e: made, line: node.line, col: node.col }, out) }
    st.cu.method_target[node.eid] = o.name;
    lower_site(st, node, len(stmts) == 0 ? made : typed_block(st, stmts + made, out));
    some(tc_res(out, st))
}

def property_at(st: TcSt, n: Node) -> ComputedProperty? {
    if n.k != K.dot || !len(tc_properties) { return none }
    let d = n as Dot;
    property_of(facts.checked_type(st.cu, d.obj), d.key, d.line)
}

// Accessor signatures are fixed at registration. Emit ordinary direct calls,
// keeping the source member site available for navigation and diagnostics.
def property_call(st: TcSt, d: Dot, p: ComputedProperty, obj: Node, values: [Node]) -> Node {
    let name = len(values) == 0 ? p.getter : p.setter;
    mvis.import_use(d.line, p.module, p.key, p.line);
    st.cu.method_target[d.eid] = name;
    if tc_index { method_sites[d.nline * 65536 + d.ncol] = name }
    let callee = cond_leaf(st, d, K.id, name, lookup(st.bindings, name).typ);
    let args: [Node] = [obj];
    args += values;
    typed(st, { eid: facts.fresh_eid(st.cu), k: K.call, callee, args, names: [], order: [], line: d.line, col: d.col },
        len(values) == 0 ? p.typ : type_node({ k: K.tvoid }))
}

def property_assign(st: TcSt, a: DotAssign, p: ComputedProperty) -> TcRes {
    let d: Dot = { eid: a.eid, k: K.dot, obj: a.obj, key: a.key, line: a.line, col: a.col, nline: a.nline, ncol: a.ncol };
    lower_property_store(st, a, d, p, a.v, "", false)
}

// Keep evaluation order even for a receiver with side effects: receiver,
// optional old value, RHS, setter. Return the value, not the setter result.
def lower_property_store(st: TcSt, original: Node, d: Dot, p: ComputedProperty, rhs: Node, op: str, post: bool) -> TcRes {
    if p.setter == "" {
        return tc_res(t_unk(), fail(st, "property '" + d.key + "' is read-only", d.line, d.col))
    }
    if op != "" && p.getter == "" {
        return tc_res(t_unk(), fail(st, "property '" + d.key + "' is write-only", d.line, d.col))
    }
    let rt = facts.checked_type(st.cu, d.obj);
    let name = "$prop" + facts.fresh_eid(st.cu) as str;
    let stmts = [let_of(st, name, d.obj, rt)];
    let obj = cond_leaf(st, d, K.id, name, rt);
    let val = rhs;
    if op != "" {
        stmts += let_of(st, name + "old", property_call(st, d, p, obj, []), p.typ);
        let l = cond_leaf(st, d, K.id, name + "old", p.typ);
        val = { eid: facts.fresh_eid(st.cu), k: K.bin, op, l, r: rhs, line: d.line, col: d.col };
    }
    let v = typeof_want(st, val, p.typ);
    st = expect_value(v.st, v.typ, p.typ, val, "property '" + p.key + "'", d.line, d.col);
    let decl = let_of(st, name + "v", val, p.typ) as Decl;
    decl.typ = p.typ;
    stmts += decl;
    let value = cond_leaf(st, d, K.id, name + "v", p.typ);
    stmts += property_call(st, d, p, obj, [value]);
    stmts += post ? cond_leaf(st, d, K.id, name + "old", p.typ) : value;
    lower_site(st, original, typed_block(st, stmts, p.typ));
    tc_res(p.typ, st)
}

def value_member(st: TcSt, n: Node) -> bool {
    n.k == K.dot && is_value_record(facts.checked_type(st.cu, (n as Dot).obj))
}

// An array read is a copy, not a borrow into a potentially moving buffer.
// Keep the array and index, not an interior pointer, across the RHS. For
// ordinary records just capture the reference. The remaining path consists
// entirely of inline fields, so it is safe to reuse for the read and store.
def lower_value_store(st: TcSt, original: Node, field: Dot, t: Type, rhs: Node, op: str, post: bool) -> TcRes {
    let path: [Dot] = [];
    let base = field.obj;
    while value_member(st, base) && property_at(st, base) == none {
        let d = base as Dot;
        path += d;
        base = d.obj;
    }
    let stmts: [Node] = [];
    let name = "$place" + facts.fresh_eid(st.cu) as str;
    let obj = base;
    let writeback: Node = { eid: 0, k: K.void, line: field.line, col: field.col };
    let bt = facts.checked_type(st.cu, base);
    if base.k == K.index {
        let ix = base as Index;
        // Only an array or view subscript can have a value-record type.
        // A map read is optional; unwrapping it produces a temporary.
        let at = facts.checked_type(st.cu, ix.arr);
        if is_readonly(at) {
            return tc_res(t_unk(), fail(st, "cannot modify through readonly view", field.line, field.col))
        }
        let it = facts.checked_type(st.cu, ix.idx);
        stmts += let_of(st, name + "a", ix.arr, at);
        stmts += let_of(st, name + "i", ix.idx, it);
        let arr = cond_leaf(st, field, K.id, name + "a", at);
        let idx = cond_leaf(st, field, K.id, name + "i", it);
        let read = typed(st, { ...ix, eid: facts.fresh_eid(st.cu), arr, idx }, bt);
        stmts += let_of(st, name, read, bt);
        obj = cond_leaf(st, field, K.id, name, bt);
        writeback = typed(st, { eid: facts.fresh_eid(st.cu), k: K.idxassign, arr, idx, v: obj,
            line: field.line, col: field.col }, bt);
    } else if base.k == K.dot {
        let d = base as Dot;
        let rt = facts.checked_type(st.cu, d.obj);
        if let some(p) = property_of(rt, d.key, d.line) {
            if p.setter == "" {
                return tc_res(t_unk(), fail(st, "property '" + d.key + "' is read-only", d.line, d.col))
            }
            stmts += let_of(st, name + "recv", d.obj, rt);
            let recv = cond_leaf(st, d, K.id, name + "recv", rt);
            stmts += let_of(st, name, property_call(st, d, p, recv, []), bt);
            obj = cond_leaf(st, field, K.id, name, bt);
            writeback = property_call(st, d, p, recv, [obj]);
        } else {
            if op == "" { return tc_res(t, st) }
            stmts += let_of(st, name, d.obj, rt);
            obj = typed(st, { ...d, eid: facts.fresh_eid(st.cu), obj: cond_leaf(st, d, K.id, name, rt) }, bt);
        }
    } else if base.k != K.id {
        return tc_res(t_unk(), fail(st, "cannot modify a temporary value record", field.line, field.col))
    } else if op == "" { return tc_res(t, st) }
    for i in 0..len(path) {
        let d = path[len(path) - 1 - i];
        obj = typed(st, { ...d, eid: facts.fresh_eid(st.cu), obj }, facts.checked_type(st.cu, d));
    }
    let val = rhs;
    if op != "" {
        let left = typed(st, { ...field, eid: facts.fresh_eid(st.cu), obj }, t);
        if post {
            stmts += let_of(st, name + "old", left, t);
            left = cond_leaf(st, field, K.id, name + "old", t);
        }
        val = { eid: facts.fresh_eid(st.cu), k: K.bin, op, l: left, r: rhs, line: field.line, col: field.col };
        let sum = typeof_expr(st, val);
        st = expect_value(sum.st, sum.typ, t, val, "update of '" + field.key + "'", field.line, field.col);
    }
    let store = typed(st, { eid: facts.fresh_eid(st.cu), k: K.dotassign, obj, key: field.key, v: val,
        line: field.line, col: field.col, nline: field.nline, ncol: field.ncol }, t);
    stmts += store;
    if writeback.k != K.void { stmts += writeback }
    if post { stmts += cond_leaf(st, field, K.id, name + "old", t) }
    else if writeback.k != K.void { stmts += typed(st, { ...field, eid: facts.fresh_eid(st.cu), obj }, t) }
    lower_site(st, original, typed_block(st, stmts, t));
    tc_res(t, st)
}

// `a += b` on a declared type is `a = a + b`, with what `a` is a part of read
// once.
def typeof_operator_assign(st: TcSt, assign: OpAssign, t: Type, v: Type) -> TcRes? {
    if len(tc_operators) == 0 || operator_index(assign.op, [t, v], assign.line) == -1 { return none }
    let tgt = assign.tgt;
    let stmts: [Node] = [];
    let id = facts.fresh_eid(st.cu) as str;
    let place = tgt;
    if tgt.k == K.dot && (tgt as Dot).obj.k != K.id {
        let dot = tgt as Dot;
        let of = facts.checked_type(st.cu, dot.obj);
        stmts += let_of(st, "$of" + id, dot.obj, of);
        place = { ...dot, eid: facts.fresh_eid(st.cu), obj: cond_leaf(st, assign, K.id, "$of" + id, of) }
    } else if tgt.k == K.index {
        let index = tgt as Index;
        let of = facts.checked_type(st.cu, index.arr);
        let at = facts.checked_type(st.cu, index.idx);
        stmts += let_of(st, "$of" + id, index.arr, of);
        stmts += let_of(st, "$at" + id, index.idx, at);
        place = { ...index, eid: facts.fresh_eid(st.cu), arr: cond_leaf(st, assign, K.id, "$of" + id, of), idx: cond_leaf(st, assign, K.id, "$at" + id, at) }
    }
    let sum: Node = { eid: facts.fresh_eid(st.cu), k: K.bin, op: assign.op, l: place, r: assign.v, line: assign.line, col: assign.col };
    let store: Node = { eid: facts.fresh_eid(st.cu), k: K.void, line: assign.line, col: assign.col };
    if place.k == K.id { store = { eid: store.eid, k: K.assign, name: (place as Leaf).v, v: sum, line: assign.line, col: assign.col } }
    else if place.k == K.dot { let dot = place as Dot; store = { eid: store.eid, k: K.dotassign, obj: dot.obj, key: dot.key, v: sum, line: assign.line, col: assign.col, nline: dot.nline, ncol: dot.ncol } }
    else if place.k == K.index { let index = place as Index; store = { eid: store.eid, k: K.idxassign, arr: index.arr, idx: index.idx, v: sum, line: assign.line, col: assign.col } }
    let r = typeof_expr(st, store);
    st.cu.method_target[assign.eid] = tc_operators[max(operator_index(assign.op, [t, v], assign.line), 0)].name;
    lower_site(st, assign, len(stmts) == 0 ? store : typed_block(r.st, stmts + store, r.typ));
    some(tc_res(r.typ, r.st))
}

// A field wins even when it is not callable. For builtins, preserve both
// the existing implementation and its diagnostics on a wrong argument list.
def receiver_reserved(t: Type, key: str) -> bool {
    t = unfold(t);
    if (t.k == K.trec) { return trec_field_type(t, key).k != K.tnone; };
    if (t.k == K.tunion) { return members(t).all((m) => trec_field_type(m, key).k != K.tnone); };
    if (t.k == K.tstr) { return key == "length" || str_method(key).fn != ""; };
    if (t.k == K.tarr || t.k == K.tarrfix) {
        return key == "length" || key == "ptr" || ARRAY_METHOD_SPECS.some(m => m.name == key);
    };
    if (t.k == K.tmap) { return key == "length" || key == "ptr" || map_key_is_str(t) || MAP_METHOD_SPECS.some(m => m.name == key); };
    if (t.k == K.tset) { return key == "length" || SET_METHOD_SPECS.some(m => m.name == key); };
    let pk = pack_of(t);
    pk.k == K.tpack && pack_ftype(pk, key).k != K.tnone
};

// -1: no candidate, -2: ambiguous extensions. Inherent methods travel
// with the type. Never let an import silently replace an inherent method.
def method_index(t: Type, key: str, line: long) -> long {
    let found = -1;
    let identity = "";
    for i in 0..len(tc_methods) {
        let m = tc_methods[i];
        if (m.key != key) { continue; };
        if (identity == "") {
            identity = type_identity(t);
            if (identity.starts_with("~")) { identity = identity[1:]; };
            if (identity == "" || receiver_reserved(t, key)) { return -1; };
        };
        if (m.identity != identity || m.name != m.alternatives[0]) { continue; };
        if (m.line > 0 && mvis.private_member(mvis.import_file(m.line), key, line) != "") {
            if (found == -1) { found = -3; };
            continue;
        };
        if (m.own) { return i; };
        if ((m.line > 0 && mvis.import_file(line) == mvis.import_file(m.line)) ||
            mvis.import_direct(line, m.module, key, m.line)) {
            found = if (found == -1 || found == -3) { i } else { -2 };
        };
    };
    found
};

def method_signature(t: Type) -> Type {
    let f = t as TFunc;
    { k: K.tfunc, args: f.args[1:], ret: f.ret, eff: f.eff }
};

def method_choices(t: Type, line: long) -> [Field] {
    let out: [Field] = [];
    let id = type_identity(t);
    if (id.starts_with("~")) { id = id[1:]; };
    for i in 0..len(tc_methods) {
        let m = tc_methods[i];
        if (m.identity == id && method_index(t, m.key, line) == i) {
            let ft = bind_type(m.name);
            if (ft.k == K.tfunc) { out += { name: m.key, opt: false, typ: method_signature(ft) }; };
        };
    };
    for key in keys(tc_properties) {
        if let some(p) = property_of(t, key, line) { out += { name: key, opt: false, typ: p.typ } }
    }
    out
};

// Free-function spellings keep the full signature (including receiver).
// Remember which declaration won even when used as a callback.
def note_method_alias(id: Leaf, name: str) -> void {
    if parser.method_key(name) != "" { method_sites[id.line * 65536 + id.col] = name }
}

def method_at(line: long, col: long) -> str {
    let site = line * 65536 + col;
    let hit = method_sites[site];
    if (hit != none) { hit! } else { "" }
};

def note_method(st: TcSt, original: Node, dot: Dot, name: str) -> void {
    st.cu.method_target[original.eid] = name;
    if tc_index {
        let site = dot.nline * 65536 + dot.ncol;
        method_sites[site] = name;
        let ft = lookup(st.bindings, name).typ;
        if ft.k == K.tfunc { tci_note_key(site, method_signature(ft)) }
    }
}

def typeof_receiver(st: TcSt, node: Call, original: Node, dot: Dot, method: ReceiverMethod) -> TcRes {
    mvis.import_use(node.line, method.module, method.key, method.line);
    let args: [Node] = [dot.obj];
    args += node.args;
    let names: [str] = [];
    if (len(node.names) > 0) { names += ""; names += node.names; };
    let callee: Node = { eid: facts.fresh_eid(st.cu), k: K.id, v: method.name, line: dot.nline, col: dot.ncol };
    let call: Call = { ...node, callee: callee, args: args, names: names };
    if len(method.alternatives) > 1 {
        return overload_call(st, call, original, method.alternatives)
    }
    let bound = bind_checked_call(st, call, method.name);
    if (bound.k == K.err) { return typeof_expr(st, bound); };
    lower_site(st, original, bound);
    note_method(st, original, dot, method.name);
    typeof_call_go(st, bound as Call, bound, true)
};

def typeof_map_method(st: TcSt, node: Call, key: str, mt: Type) -> TcRes {
    let dot = node.callee as Dot;
    let mm = unfold(mt) as TMap;
    let args: [Node] = node.args;
    let na = len(args);
    let what = "'map." + key + "'";
    if (key == "get" || key == "remove" || key == "has") {
        if (key == "remove") { st = const_store_typed(st, dot.obj, mt, node.line, node.col); };
        if (na != 1) {
            st = fail(st, what + " takes 1 arg, got " + na as str, node.line, node.col);
        } else {
            let rk = typeof_want(st, args[0], mm.key);
            st = expect_value(rk.st, rk.typ, mm.key, args[0], what + " key", node.line, node.col);
        };
        let ret = key == "has" ? type_node({ k: K.tbool }) : type_node({ k: K.topt, of: mm.of });
        return tc_res(ret, st);
    };
    if (key == "put") {
        st = const_store_typed(st, dot.obj, mt, node.line, node.col);
        if (na != 2) {
            st = fail(st, what + " takes 2 args, got " + na as str, node.line, node.col);
        } else {
            let rk = typeof_want(st, args[0], mm.key);
            st = expect_value(rk.st, rk.typ, mm.key, args[0], what + " key", node.line, node.col);
            let rv = typeof_want(st, args[1], mm.of);
            st = expect_value(rv.st, rv.typ, mm.of, args[1], what + " value", node.line, node.col);
        };
        return tc_res(type_node({ k: K.tvoid }), st);
    };
    if (key == "clear") {
        st = const_store_typed(st, dot.obj, mt, node.line, node.col);
        if (na != 0) { st = fail(st, what + " takes no args, got " + na as str, node.line, node.col); };
        return tc_res(type_node({ k: K.tvoid }), st);
    };
    if (key == "len") {
        if (na != 0) { st = fail(st, what + " takes no args, got " + na as str, node.line, node.col); };
        return tc_res(type_node({ k: K.tlong }), st);
    };
    if (na != 0) { st = fail(st, what + " takes no args, got " + na as str, node.line, node.col); };
    tc_res(type_node({ k: K.tbool }), st)
};

def typeof_set_method(st: TcSt, node: Call, key: str, styp: Type) -> TcRes {
    let dot = node.callee as Dot;
    let ss = unfold(styp) as TOf;
    let args: [Node] = node.args;
    let na = len(args);
    let what = "'set." + key + "'";
    if (key == "add" || key == "remove" || key == "has") {
        if (key == "add" || key == "remove") { st = const_store_typed(st, dot.obj, styp, node.line, node.col); };
        if (na != 1) {
            st = fail(st, what + " takes 1 arg, got " + na as str, node.line, node.col);
        } else {
            let rk = typeof_want(st, args[0], ss.of);
            st = expect_value(rk.st, rk.typ, ss.of, args[0], what + " element", node.line, node.col);
        };
        return tc_res(type_node({ k: K.tbool }), st);
    };
    if (key == "union" || key == "intersect" || key == "diff" || key == "subset") {
        if (na != 1) {
            st = fail(st, what + " takes 1 arg, got " + na as str, node.line, node.col);
        } else {
            let ro = typeof_want(st, args[0], styp);
            st = expect_value(ro.st, ro.typ, styp, args[0], what + " set", node.line, node.col);
        };
        return tc_res(key == "subset" ? type_node({ k: K.tbool }) : styp, st);
    };
    if (key == "clear") {
        st = const_store_typed(st, dot.obj, styp, node.line, node.col);
        if (na != 0) { st = fail(st, what + " takes no args, got " + na as str, node.line, node.col); };
        return tc_res(type_node({ k: K.tvoid }), st);
    };
    if (key == "len") {
        if (na != 0) { st = fail(st, what + " takes no args, got " + na as str, node.line, node.col); };
        return tc_res(type_node({ k: K.tlong }), st);
    };
    if (key == "to_array") {
        if (na != 0) { st = fail(st, what + " takes no args, got " + na as str, node.line, node.col); };
        return tc_res(type_node({ k: K.tarr, of: ss.of }), st);
    };
    if (na != 0) { st = fail(st, what + " takes no args, got " + na as str, node.line, node.col); };
    tc_res(type_node({ k: K.tbool }), st)
};

def typeof_call_go(st: TcSt, node: Call, original: Node, receiver: bool = false) -> TcRes {
    // Two callee shapes: a plain id (the `else` arm below — a hoisted def,
    // an intrinsic, `self`, or a local holding a closure) and an arbitrary
    // expression (the `if` arm — an immediately-invoked literal, an element
    // of an array of functions, ...).
    let cargs: [Node] = node.args;
    let callee: Node = node.callee;
    if (callee.k != K.id) {
        let ccal: Node = callee;
        let cf: TcRes = { typ: t_unk(), st: st };
        let smeth = false;
        let ameth = false;
        let mmeth = false;
        let smeth2 = false;
        let arecv: Type = t_unk();
        let mrecv: Type = t_unk();
        let srecv: Type = t_unk();
        if (ccal.k == K.dot) {
            let dot = ccal as Dot;
            if tc_work != "" && dot.obj.k == K.id && (dot.obj as Leaf).v == tc_work {
                return typeof_work(st, node, dot)
            }
            let crt = typeof_expr(st, dot.obj);
            if dot.key == "fold" && crt.typ.k == K.tunion {
                let parts = try_parts(crt.typ);
                if parts.err.k != K.tnone { return typeof_fold(crt.st, node, dot, crt.typ, parts) }
            }
            if crt.typ.k == K.tview || (dot.key == "view" && type_is_array(crt.typ)) {
                facts.checked_set_type(st.cu, dot, t_unk());
                return typeof_view(crt.st, node, dot, crt.typ)
            }
            if (len(tc_methods) > 0) {
                let at = method_index(crt.typ, dot.key, node.line);
                if at == -1 && dot.obj.k == K.id && st.lower[dot.obj.eid] != none {
                    // a narrowed variable has the methods of its declared type
                    at = method_index(lookup(st.bindings, (dot.obj as Leaf).v).typ, dot.key, node.line)
                }
                if (at >= 0) { return typeof_receiver(crt.st, node, original, dot, tc_methods[at]); };
                if (at == -3) {
                    return tc_res(t_unk(), fail(crt.st, "module does not export '" + dot.key + "'", dot.nline, dot.ncol));
                };
                if (at == -2) {
                    return tc_res(t_unk(), fail(crt.st, "ambiguous extension method '" + dot.key + "' on " + type_identity(crt.typ), dot.nline, dot.ncol));
                };
            };
            if (len(node.names) > 0) {
                let site = node.order[0];
                return tc_res(t_unk(), fail(crt.st, "named arguments require a declaration with parameter names", site / 65536, site % 65536));
            };
            if dot.key == "name" && of_enum(crt.typ) { return typeof_case_name(crt.st, node, original, dot.obj, crt.typ) }
            if (crt.typ.k == K.tstr) {
                smeth = true;
                cf = { typ: t_unk(), st: crt.st };
            } else if (crt.typ.k == K.tarr || crt.typ.k == K.tarrfix) {
                ameth = true;
                arecv = crt.typ;
                cf = { typ: t_unk(), st: crt.st };
            } else if (crt.typ.k == K.tmap && MAP_METHOD_SPECS.some(m => m.name == dot.key)) {
                mmeth = true;
                mrecv = crt.typ;
                cf = { typ: t_unk(), st: crt.st };
            } else if (crt.typ.k == K.tset && SET_METHOD_SPECS.some(m => m.name == dot.key)) {
                smeth2 = true;
                srecv = crt.typ;
                cf = { typ: t_unk(), st: crt.st };
            } else {
                cf = typeof_field(crt.st, crt.typ, dot.key, dot.line, dot.col);
            };
        } else {
            cf = typeof_expr(st, ccal);
        };
        st = cf.st;
        facts.checked_set_type(st.cu, ccal, cf.typ);
        if (tc_index && ccal.k == K.dot && !smeth) {
            let cdot = ccal as Dot;
            if (cdot.nline > 0 && cdot.ncol > 0) { tci_note_key(cdot.nline * 65536 + cdot.ncol, cf.typ); };
        };
        if (smeth) {
            let dot = ccal as Dot;
            typeof_method(st, node, dot.key)
        } else if (ameth) {
            let dot = ccal as Dot;
            typeof_arr_method(st, node, dot.key, arecv)
        } else if (mmeth) {
            let dot = ccal as Dot;
            typeof_map_method(st, node, dot.key, mrecv)
        } else if (smeth2) {
            let dot = ccal as Dot;
            typeof_set_method(st, node, dot.key, srecv)
        } else if (cf.typ.k == K.tfunc) {
            let cft = cf.typ as TFunc;
            let cfargs: [Type] = cft.args;
            if (len(cargs) != len(cfargs)) {
                st = fail(st, "call takes " + len(cfargs) as str + " args, got " + len(cargs) as str, node.line, node.col);
                tc_res(cft.ret, st)
            } else {
                if (tc_index) { tci_arguments(node, cfargs); };
                cargs.foreach((e, ci) => {
                    let ra = typeof_want(st, e, cfargs[ci]);
                    st = ra.st;
                    st = expect_value(st, ra.typ, cfargs[ci], e, "call arg " + ci as str, node.line, node.col);
                });
                tc_res(cft.ret, st)
            }
        } else {
            st = fail(st, "cannot call " + tstr(cf.typ) + " (not a function)", node.line, node.col);
            for i in 0..len(node.args) {
                st = (typeof_expr(st, cargs[i])).st;
            };
            tc_res(t_unk(), st)
        }
    } else {
        let id = callee as Leaf;
        let name = id.v;
        if argbind.overloaded(name) { return overload_call(st, node, original, argbind.alternatives(name)) }
        if (name.starts_with("#new#")) {
            let raw = name[5:];
            let choices: [str] = [];
            foreach (c in tc_ctors) {
                if (c.identity == raw) { choices += c.name; };
            };
            let shown = disp(raw);
            if (len(choices) == 0) {
                return tc_res(t_unk(), fail(st, "type '" + shown + "' has no constructor ('def new " + shown + "(...)')", node.line, node.col));
            };
            if (len(choices) == 1) {
                let target = choices[0];
                let cid: Node = { ...id, v: target };
                let call: Call = { ...node, callee: cid, args: node.args[:] };
                let bound = bind_checked_call(st, call, target);
                if (bound.k == K.err) { return typeof_expr(st, bound); };
                lower_site(st, original, bound);
                return typeof_call_go(st, bound as Call, bound, false);
            };
            return overload_call(st, node, original, choices);
        };
        let spec = builtin_spec(name);
        if (st.json.value.k != K.tnone && len(cargs) == 1 && name in ["json.encode", "json.stringify", "json.checked_stringify"]) {
            let arg = typeof_expr(st, cargs[0]);
            // The primitive codec is just the corresponding constructor.
            // Keep the checked argument (including any nested lowerings);
            // structural codecs still require the normal generation pass.
            if st.json.direct && name == "json.encode" {
                let k = arg.typ.k;
                let ctor = k == K.tstr ? "json.str" : k == K.tlong ? "json.num" : k == K.tbool ? "json.boolean" : "";
                if ctor != "" {
                    let fn = lookup(arg.st.bindings, ctor);
                    if fn.typ.k == K.tfunc {
                        let id = cond_leaf(st, callee, K.id, ctor, fn.typ);
                        let call: Call = { ...node, callee: id };
                        lower_site(arg.st, original, call);
                        return tc_res(st.json.value, arg.st)
                    }
                }
                if json_receiver(st, arg.typ) {
                    lower_site(arg.st, original, arg.st.lower[cargs[0].eid] ?? cargs[0]);
                    return arg
                }
            }
            if (name == "json.encode" || !json_receiver(st, arg.typ)) { json_site(st, node, arg.typ); };
            if (name == "json.encode") { return tc_res(st.json.value, arg.st); };
            let got = lookup(arg.st.bindings, name);
            if (got.typ.k == K.tfunc) {
                let fn = got.typ as TFunc;
                return tc_res(fn.ret, arg.st);
            };
        };
        if (spec.valid) { return typeof_fixed(st, node, spec); };
        let op = numeric_name(name);
        if op != "" { return typeof_numeric(st, node, original, op, numeric_arity(op)) }
        if (name == "#fmt") {
            typeof_fmt(st, node)
        } else if (name == "#put") {
            typeof_put(st, node)
        } else if (name == "#type_of") {
            typeof_type_of(st, node)
        } else if (parser.output_name(name)) {
            if (len(node.args) != 1) {
                st = fail(st, name + " takes at least 1 argument", node.line, node.col);
                tc_res(type_node({ k: K.tvoid }), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                if (formattable(r.typ) || r.typ.k == K.tfunc) {
                    tc_res(type_node({ k: K.tvoid }), st)
                } else {
                    st = fail(st, name + " supports long/bool/float/bigint/str/array/record/map/option, got " + tstr(r.typ), node.line, node.col);
                    tc_res(type_node({ k: K.tvoid }), st)
                }
            }
        } else if (name == "keys") {
            // keys(m) -> [K]: the keys of map m in insertion order, a copy
            if (len(cargs) != 1) {
                st = fail(st, "keys takes exactly 1 argument", node.line, node.col);
                tc_res(t_unk(), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                let mt = unfold(r.typ);
                if (mt.k == K.tmap) {
                    let map = mt as TMap;
                    tc_res(type_node({ k: K.tarr, of: map.key }), st)
                } else if (mt.k == K.tunk) {
                    tc_res(t_unk(), st)
                } else {
                    st = fail(st, "keys needs a map, got " + tstr(r.typ), node.line, node.col);
                    tc_res(t_unk(), st)
                }
            }
        } else if (name == "values") {
            // values(m) -> [V]: the entries of map m, in the same insertion
            // order as keys(m) -- so keys(m)[i] and values(m)[i] are the same
            // entry (the answer to the reserved-names question:
            // no reserved names, the pair is the API)
            if (len(cargs) != 1) {
                st = fail(st, "values takes exactly 1 argument", node.line, node.col);
                tc_res(t_unk(), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                let mt = unfold(r.typ);
                if (mt.k == K.tmap) {
                    let map = mt as TMap;
                    tc_res(type_node({ k: K.tarr, of: map.of }), st)
                } else if (mt.k == K.tunk) {
                    tc_res(t_unk(), st)
                } else {
                    st = fail(st, "values needs a map, got " + tstr(r.typ), node.line, node.col);
                    tc_res(t_unk(), st)
                }
            }
        } else if name == "ffi$bind" || name == "ffi$callback" {
            typeof_ffi(st, node, name == "ffi$bind")
        } else if name == "mmio" {
            typeof_mmio(st, node)
        } else if (name == "sizeof" || name == "offsetof") {
            typeof_sizeof(st, node, name, cargs)
        } else if (name == "len") {
            if (len(cargs) != 1) {
                st = fail(st, "len takes exactly 1 argument", node.line, node.col);
                tc_res(type_node({ k: K.tlong }), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                if (r.typ.k == K.tview || r.typ.k == K.tarrfix || r.typ.k == K.tarr || r.typ.k == K.tstr || r.typ.k == K.tmap || r.typ.k == K.tset) {
                    tc_res(type_node({ k: K.tlong }), st)
                } else if (len(tc_methods) > 0 && method_index(r.typ, "len", node.line) >= 0) {
                    let at = method_index(r.typ, "len", node.line);
                    let dot: Dot = { eid: facts.fresh_eid(st.cu), k: K.dot, obj: cargs[0], key: "len", line: node.line, col: node.col, nline: node.line, ncol: node.col };
                    let call: Call = { eid: facts.fresh_eid(st.cu), k: K.call, callee: dot, args: [], names: [], order: [], line: node.line, col: node.col };
                    let res = typeof_receiver(st, call, node, dot, tc_methods[at]);
                    if (res.typ.k != K.tlong && res.typ.k != K.tunk) {
                        res = tc_res(type_node({ k: K.tlong }), fail(res.st, "'len()' hook must return long, got " + tstr(res.typ), node.line, node.col));
                    };
                    res
                } else if (r.typ.k == K.tunk || r.typ.k == K.tnone || r.typ.k == K.tname) {
                    // poison/unannotated shape (tcompat law): root cause
                    // errors once at its own site; len() unifies quietly.
                    tc_res(type_node({ k: K.tlong }), st)
                } else {
                    st = fail(st, "len supports arrays, strings and maps, got " + tstr(r.typ), node.line, node.col);
                    tc_res(type_node({ k: K.tlong }), st)
                }
            }
        } else if (name == "some") {
            // some(v) -> typeof(v)? (boxes v on the heap; 0 = none)
            if (len(cargs) != 1) {
                st = fail(st, "some takes exactly 1 argument", node.line, node.col);
                tc_res(t_unk(), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                if (!is_value_type(r.typ)) {
                    st = fail(st, "cannot put " + tstr(r.typ) + " in an option", node.line, node.col);
                    tc_res(t_unk(), st)
                } else {
                    tc_res(type_node({ k: K.topt, of: r.typ }), st)
                }
            }
        } else if (name == "is_some") {
            if (len(cargs) != 1) {
                st = fail(st, "is_some takes exactly 1 argument", node.line, node.col);
                tc_res(type_node({ k: K.tbool }), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                if (r.typ.k == K.topt || r.typ.k == K.tunk) {
                    tc_res(type_node({ k: K.tbool }), st)
                } else {
                    st = fail(st, "is_some needs an option, got " + tstr(r.typ), node.line, node.col);
                    tc_res(type_node({ k: K.tbool }), st)
                }
            }
        } else if (name == "region$" || name == "heap$") {
            if (name == "region$") { st.cu.saw_region = true; };
            let br = typeof_expr(st, cargs[0]);
            st = br.st;
            tc_res(type_node({ k: K.tvoid }), st)
        } else if (name == "opt$test") {
            // The test `?.` lowers to (parser.y parse_postfix): `x is
            // there`. Only the parser emits the name -- `$` is not an
            // identifier character -- so the diagnostic names the operator
            // the program wrote, and there is no arity to check.
            let tr = typeof_expr(st, cargs[0]);
            st = tr.st;
            if (tr.typ.k == K.topt || tr.typ.k == K.tunk || tr.typ.k == K.tname) {
                tc_res(type_node({ k: K.tbool }), st)
            } else {
                st = fail(st, "'?.' needs an option, got " + tstr(tr.typ), node.line, node.col);
                tc_res(type_node({ k: K.tbool }), st)
            }
        } else if (name == "opt$val") {
            // The value side of a `?.` chain (parser.y parse_postfix):
            // `some` for a payload that needs a box, except that a chain
            // ending in a void call stays void -- `obj?.cleanup();` runs the
            // method when the object is there and hands nothing back.
            let vr = typeof_expr(st, cargs[0]);
            st = vr.st;
            if (vr.typ.k == K.tvoid || vr.typ.k == K.tunk) {
                tc_res(vr.typ, st)
            } else if (vr.typ.k == K.topt) {
                tc_res(vr.typ, st)
            } else if (!is_value_type(vr.typ)) {
                st = fail(st, "cannot put " + tstr(vr.typ) + " after '?.'", node.line, node.col);
                tc_res(t_unk(), st)
            } else {
                tc_res(type_node({ k: K.topt, of: vr.typ }), st)
            }
        } else if (name == "unwrap") {
            if (len(cargs) != 1) {
                st = fail(st, "unwrap takes exactly 1 argument", node.line, node.col);
                tc_res(t_unk(), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                if (r.typ.k == K.topt) {
                    let opt = r.typ as TOf;
                    tc_res(opt.of, st)
                } else if (r.typ.k == K.tunk) {
                    tc_res(t_unk(), st)
                } else if (r.typ.k == K.tnone) {
                    tc_res(t_unk(), st)
                } else if (r.typ.k == K.tname) {
                    tc_res(t_unk(), st)
                } else if (r.typ.k == K.tparams) {
                    tc_res(t_unk(), st)
                } else {
                    st = fail(st, "unwrap needs an option, got " + tstr(r.typ), node.line, node.col);
                    tc_res(t_unk(), st)
                }
            }
        } else if (name == "index_of" || name == "last_index_of") {
            if (len(cargs) < 2 || len(cargs) > 3) {
                st = fail(st, name + " takes 2 or 3 arguments (string, sub, start)", node.line, node.col);
                tc_res(t_unk(), st)
            } else {
                let r0 = typeof_expr(st, cargs[0]);
                st = r0.st;
                let r1 = typeof_expr(st, cargs[1]);
                st = r1.st;
                st = expect_type(st, r0.typ, { k: K.tstr }, name + " string", node.line, node.col);
                st = expect_type(st, r1.typ, { k: K.tstr }, name + " sub", node.line, node.col);
                if (len(cargs) == 3) {
                    let r2 = typeof_expr(st, cargs[2]);
                    st = r2.st;
                    st = expect_type(st, r2.typ, { k: K.tlong }, name + " start", node.line, node.col);
                };
                tc_res(type_node({ k: K.tlong }), st)
            }
        } else if (name == "join" && len(cargs) == 1) {
            // join t: wait for thread t (spawn's function) and take its value
            let r = typeof_expr(st, cargs[0]);
            st = r.st;
            let ft = unfold(r.typ);
            if (ft.k == K.tfunc && len(fn_args(ft)) == 0) {
                let func = ft as TFunc;
                tc_res(func.ret, st)
            } else if (ft.k == K.tunk) {
                tc_res(t_unk(), st)
            } else {
                st = fail(st, "join takes a thread (a spawn's value), got " + tstr(r.typ), node.line, node.col);
                tc_res(t_unk(), st)
            }
        } else if (name == "spawn" || name == "fork") {
            // spawn { b } / fork { b }: b as a function of no parameters
            if (len(cargs) != 1) {
                st = fail(st, name + " takes a block", node.line, node.col);
                tc_res(t_unk(), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                let ft = unfold(r.typ);
                if (ft.k == K.tfunc && len(fn_args(ft)) == 0) {
                    if (name == "spawn") { tc_res(ft, st) } else { tc_res(type_node({ k: K.tlong }), st) }
                } else if (ft.k == K.tunk) {
                    tc_res(t_unk(), st)
                } else {
                    st = fail(st, name + " takes a block (a function of no parameters), got " + tstr(r.typ), node.line, node.col);
                    tc_res(t_unk(), st)
                }
            }
        } else if (name == "lock" || name == "try_lock") {
            // lock m { b } -> b's value; try_lock m { b } -> whether b ran
            if (len(cargs) != 2) {
                st = fail(st, name + " takes a mutex and a block", node.line, node.col);
                tc_res(t_unk(), st)
            } else {
                let rm = typeof_expr(st, cargs[0]);
                st = expect_type(rm.st, rm.typ, t_mutex(), name + "'s mutex", node.line, node.col);
                let r = typeof_expr(st, cargs[1]);
                st = r.st;
                let ft = unfold(r.typ);
                if (ft.k == K.tfunc && len(fn_args(ft)) == 0) {
                    let func = ft as TFunc;
                    if (name == "lock") { tc_res(func.ret, st) } else { tc_res(type_node({ k: K.tbool }), st) }
                } else if (ft.k == K.tunk) {
                    tc_res(t_unk(), st)
                } else {
                    st = fail(st, name + " takes a block (a function of no parameters), got " + tstr(r.typ), node.line, node.col);
                    tc_res(t_unk(), st)
                }
            }
        } else if (name == "join") {
            // join(arr, delim) -> str (elements formatted as str)
            if (len(cargs) != 2) {
                st = fail(st, "join takes exactly 2 arguments (array, delimiter)", node.line, node.col);
                tc_res(t_unk(), st)
            } else {
                let r0 = typeof_expr(st, cargs[0]);
                st = r0.st;
                let r1 = typeof_expr(st, cargs[1]);
                st = r1.st;
                if (r0.typ.k != K.tarr && r0.typ.k != K.tunk) {
                    st = fail(st, "join needs an array, got " + tstr(r0.typ), node.line, node.col);
                }
                st = expect_type(st, r1.typ, { k: K.tstr }, "join delimiter", node.line, node.col);
                tc_res(type_node({ k: K.tstr }), st)
            }
        } else if (name == "from_bytes") {
            // from_bytes(b) -> str: the inverse of bytes(). A fixed
            // [byte; N] has the same {len, cap, data} header, so it is
            // accepted as is.
            if (len(cargs) != 1) {
                st = fail(st, "from_bytes takes exactly 1 argument (byte array)", node.line, node.col);
                tc_res(type_node({ k: K.tstr }), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                let fbt: Type = r.typ;
                let fbw: Type = type_node({ k: K.tarr, of: type_node({ k: K.tbyte }) });
                if (fbt.k == K.tarrfix) {
                    let fixed = fbt as TFix;
                    if (tcompat(type_node({ k: K.tarr, of: fixed.of }), fbw)) { } else {
                        st = fail(st, "from_bytes argument: expected [byte] or [byte; N], got " + tstr(fbt), node.line, node.col);
                    };
                } else {
                    st = expect_type(st, fbt, fbw, "from_bytes argument", node.line, node.col);
                };
                tc_res(type_node({ k: K.tstr }), st)
            }
        } else if (name == "ptr_addr") {
            // ptr_addr(p) -> long: a pointer's numeric value. Pointers ARE
            // longs at run time; this is the one place the type system lets
            // that through, so Y code can build a char** (an array of
            // addresses) without the emitter growing a bespoke helper.
            if (len(cargs) != 1) {
                st = fail(st, "ptr_addr takes exactly 1 argument (pointer)", node.line, node.col);
                tc_res(type_node({ k: K.tlong }), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                if (r.typ.k == K.tptr || r.typ.k == K.tstr || r.typ.k == K.tunk || (unfold(r.typ).k == K.tpack && !is_value_record(r.typ))) {
                    tc_res(type_node({ k: K.tlong }), st)
                } else {
                    st = fail(st, "ptr_addr needs a pointer, got " + tstr(r.typ), node.line, node.col);
                    tc_res(type_node({ k: K.tlong }), st)
                }
            }
        } else if (name == "atomic_add" || name == "atomic_cas" || name == "atomic_min" || name == "atomic_max") {
            let need = name == "atomic_cas" ? 4 : 3;
            if (len(cargs) != need) {
                st = fail(st, name + " takes " + need as str + " arguments", node.line, node.col);
                return tc_res(type_node({ k: K.tlong }), st);
            };
            let ra = typeof_expr(st, cargs[0]);
            st = ra.st;
            let at = unfold(ra.typ);
            let elem: Type = t_unk();
            if (at.k == K.tarr || at.k == K.tarrfix) {
                st = const_store_typed(st, cargs[0], ra.typ, node.line, node.col);
                elem = unfold(arr_elem_of(at));
                let ew = int_width(elem);
                if (ew != 32 && ew != -32 && ew != 64 && ew != -64) {
                    st = fail(st, name + " needs an array of i32, u32, long or u64, got " + tstr(at), node.line, node.col);
                };
            } else if (at.k != K.tunk) {
                st = fail(st, name + " needs an array as its first argument, got " + tstr(at), node.line, node.col);
            };
            let ri = typeof_expr(st, cargs[1]);
            st = expect_value(ri.st, ri.typ, type_node({ k: K.tlong }), cargs[1], name + " index", node.line, node.col);
            for ai in 2..need {
                let rv = typeof_expr(st, cargs[ai]);
                st = elem.k != K.tunk ? expect_value(rv.st, rv.typ, elem, cargs[ai], name + " value", node.line, node.col) : rv.st;
            };
            tc_res(elem.k != K.tunk ? elem : type_node({ k: K.tlong }), st)
        } else if (name == "sqrtf") {
            if (len(cargs) != 1) {
                st = fail(st, "sqrtf takes 1 argument (f32)", node.line, node.col);
                return tc_res(type_node({ k: K.tf32 }), st);
            };
            let rx = typeof_expr(st, cargs[0]);
            st = expect_value(rx.st, rx.typ, type_node({ k: K.tf32 }), cargs[0], "sqrtf argument", node.line, node.col);
            tc_res(type_node({ k: K.tf32 }), st)
        } else if name in ["gpu_raster", "gpu_surface", "gpu_sky", "gpu_cloud"] {
            return typeof_raster(st, node, name)
        } else if (name in ["gpu_kernel", "gpu_map_kernel", "gpu_filter_kernel", "gpu_reduce_kernel"]) {
            return typeof_program(st, node, name)
        } else if (name == "ptr_from") {
            if (len(cargs) != 1) {
                st = fail(st, "ptr_from takes exactly 1 argument (an integer)", node.line, node.col);
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                if (r.typ.k == K.tlong || r.typ.k == K.tbyte || r.typ.k == K.tunk) { } else {
                    st = fail(st, "ptr_from needs an integer, got " + tstr(r.typ), node.line, node.col);
                };
            };
            tc_res(type_node({ k: K.tptr, to: t_unk() }), st)
        } else if (name == "os_call") {
            if (len(cargs) < 1 || len(cargs) > 7) {
                st = fail(st, "os_call takes a name and 0-6 arguments",
                    node.line, node.col);
                tc_res(type_node({ k: K.tlong }), st)
            } else if (cargs[0].k != K.str) {
                st = fail(st, "os_call needs a literal call name",
                    node.line, node.col);
                tc_res(type_node({ k: K.tlong }), st)
            } else {
                // The name is a str LITERAL, matched after a cast to the
                // literal's own member (`Leaf`, which is exactly this record):
                // `.v` is not a field every Node has, and reading it through
                // one is what the union layout rules forbid.
                let nm = cargs[0] as Leaf;
                st = (typeof_expr(st, cargs[0])).st;
                if nm.v == "y_os_lib_host" || (nm.v.starts_with("y_os_ffi_") && os_call_name(nm.v)) {
                    let argc = nm.v == "y_os_ffi_close" || nm.v == "y_os_lib_host" ? 2 : 3;
                    if len(cargs) != argc + 1 {
                        st = fail(st, "os_call: '" + nm.v + "' requires " + argc as str + " arguments", node.line, node.col)
                    }
                } else if (!os_call_name(nm.v)) {
                    st = fail(st, "os_call: '" + nm.v + "' is not a call name (see os_call_names)",
                        node.line, node.col);
                };
                for i in 1..len(cargs) {
                    let r = typeof_expr(st, cargs[i]);
                    st = r.st;
                    // The same argument types `syscall` takes after its
                    // number: a long, a bool, a str (whose +8 header adjustment
                    // the emitter does), or a *T for a buffer the block fills
                    // (rt.y's and prelude.y's timespec and status words).
                    if (r.typ.k != K.tlong && r.typ.k != K.tbool && r.typ.k != K.tstr
                        && r.typ.k != K.tptr && r.typ.k != K.tunk) {
                        st = fail(st, "os_call arg " + i as str + " must be long/bool/str/*T, got " + tstr(r.typ),
                            node.line, node.col);
                    };
                };
                tc_res(type_node({ k: K.tlong }), st)
            }
        } else if (name == "syscall") {
            let maxargs = 7;
            if (target_is_windows()) { maxargs = 10; };
            if (len(cargs) < 1 || len(cargs) > maxargs) {
                st = fail(st, "syscall needs 1-" + maxargs as str + " arguments (number + up to " + ((maxargs - 1) as str) + " args)", node.line, node.col);
                tc_res(type_node({ k: K.tlong }), st)
            } else {
                cargs.foreach((e, i) => {
                    let r = typeof_expr(st, e);
                    st = r.st;
                    if (i == 0) {
                        // The number lands in %rax. A str there is a heap
                        // pointer, so the kernel would take its address as
                        // the call number -- with every argument register
                        // still holding whatever the stack held.
                        if (r.typ.k != K.tlong && r.typ.k != K.tbyte && r.typ.k != K.tunk) {
                            st = fail(st, "syscall needs a number first, got " + tstr(r.typ), node.line, node.col);
                        }
                    } else if (r.typ.k != K.tlong && r.typ.k != K.tbool && r.typ.k != K.tstr && r.typ.k != K.tptr && r.typ.k != K.tunk) {
                        st = fail(st, "syscall arg " + i as str + " must be long/bool/str/*T, got " + tstr(r.typ), node.line, node.col);
                    };
                });
                tc_res(type_node({ k: K.tlong }), st)
            }
        } else if (name == "jmp_at") {
            // jmp_at(addr): jump to the code at that address, leaving %rsp
            // alone (a `call` would push a return address where a process
            // entry point reads its argc). Nothing after it in the enclosing
            // function runs, and it only returns if the target does.
            if (len(cargs) != 1) {
                st = fail(st, "jmp_at needs 1 argument (the address)", node.line, node.col);
                tc_res(type_node({ k: K.tvoid }), st)
            } else {
                let r = typeof_expr(st, cargs[0]);
                st = r.st;
                let ak: long = r.typ.k;
                if (ak != K.tlong && ak != K.tunk && ak != K.tptr) {
                    st = fail(st, "jmp_at needs an address, got " + tstr(r.typ), node.line, node.col);
                };
                tc_res(type_node({ k: K.tvoid }), st)
            }
        } else {
            // resolve the callee to a function type: `self`, then scope
            let fterr = "";
            let ft: Type = t_unk();
            if (name == "self") {
                if (st.self.k == K.tnone || st.self.k == K.tunk) {
                    fterr = "'self' outside of a function";
                } else {
                    ft = st.self;
                };
            } else {
                let got = lookup(st.bindings, name);
                if (got.kind == "") {
                    // Existing free functions and intrinsics have priority.
                    let sm = str_method(name);
                    if sm.fn != "" && !sm.last {
                        let member = string_member(st, id.v, sm);
                        let target: Node = { ...id, v: member.name };
                        let args = cargs[:];
                        if len(args) == sm.nreq + 1 && sm.nreq < len(sm.params) {
                            let k = sm.params[sm.nreq].k == K.tlong ? K.num : K.str;
                            args += { eid: facts.fresh_eid(st.cu), k, v: sm.dflt, line: node.line, col: node.col }
                        }
                        let call: Call = { ...node, callee: target, args };
                        lower_site(st, original, call);
                        return typeof_call_go(member.st, call, call)
                    }
                    fterr = "undefined function '" + disp(name) + "'";
                    if (name == "substr") {
                        fterr += " (slice instead: s[start:end])";
                    }
                } else if (got.typ.k == K.tfunc) {
                    // Either a hoisted `def` (kind "func") or a local/param
                    // holding a closure value — both are callable.
                    ft = got.typ;
                } else {
                    fterr = "'" + disp(name) + "' is not a function";
                };
            };
            facts.checked_set_type(st.cu, callee, ft);
            if (fterr != "") {
                st = fail(st, fterr, node.line, node.col);
                tc_res(t_unk(), st)
            } else if (ret_pending(ft)) {
                st = fail(st, "'" + disp(name) + "' is used before its return type is known (annotate it)", node.line, node.col);
                cargs.foreach((e) => {
                    st = (typeof_expr(st, e)).st;
                });
                tc_res(t_unk(), st)
            } else if (ft.k != K.tfunc) {
                // poisoned binding (tunk) from an earlier error — don't
                // cascade new errors, but still check the arguments for
                // their own errors.
                cargs.foreach((e) => {
                    st = (typeof_expr(st, e)).st;
                });
                tc_res(t_unk(), st)
            } else {
                let func = ft as TFunc;
                let cargs_ft: [Type] = func.args;
                let first = if (receiver) { 1 } else { 0 };
                if (len(cargs) != len(cargs_ft)) {
                    st = fail(st, "'" + disp(name) + "' takes " + (len(cargs_ft) - first) as str + " args, got " + (len(cargs) - first) as str, node.line, node.col);
                    tc_res(call_result(func), st)
                } else {
                    if (tc_index) { tci_arguments(node, cargs_ft); };
                    // A method receiver has already been checked to select
                    // the declaration; do not walk its expression twice.
                    if (receiver && len(qualified_types) > 0 && view_mismatch(base_type(st, cargs[0]), cargs_ft[0])) {
                        st = fail(st, "method requires mutable access through readonly view", node.line, node.col);
                    };
                    for i in first..len(cargs) {
                        let e = cargs[i];
                        let r = typeof_want(st, e, cargs_ft[i]);
                        st = r.st;
                        let what = "'" + disp(name) + "' arg " + (i - first) as str;
                        st = if (r.typ.k == K.tvoid) { fail(st, what + ": cannot pass a void value", node.line, node.col) }
                            else { expect_arg(st, r.typ, cargs_ft[i], e, what, node.line, node.col) };
                    };
                    tc_res(call_result(func), st)
                }
            }
        }
    }
};

// Empty means a dynamic expression, for which coverage cannot be assumed.
def pattern_literal(e: Node) -> str {
    if (e.k == K.id && (e as Leaf).v == "none") { return "none"; };
    if (e.k == K.str || e.k == K.bool) { return e.k as str + ":" + (e as Leaf).v; };
    if (e.k == K.num || e.k == K.char || e.k == K.un) {
        let n = integer_constant(e);
        if (n != none) { return "int:" + n! as str; };
        if (e.k == K.num) { return "float:" + (e as Leaf).v; };
    };
    ""
};

// Nodes the checker writes, still to be checked.
def made_leaf(st: TcSt, at: Node, k: long, v: str) -> Node { { eid: facts.fresh_eid(st.cu), k, v, line: at.line, col: at.col } }
def made_call(st: TcSt, at: Node, fn: str, args: [Node]) -> Node {
    { eid: facts.fresh_eid(st.cu), k: K.call, callee: made_leaf(st, at, K.id, fn), args, names: [], order: [], line: at.line, col: at.col }
}

def has_iter_method(t: Type, line: long) -> bool {
    len(tc_methods) > 0 && method_index(t, "iter", line) >= 0
};

def typeof_in_hook(st: TcSt, lt: Type, rt: Type, bin: Bin) -> TcRes {
    if (len(tc_methods) > 0) {
        let at = method_index(rt, "has", bin.line);
        if (at >= 0) {
            let dot: Dot = { eid: facts.fresh_eid(st.cu), k: K.dot, obj: bin.r, key: "has", line: bin.line, col: bin.col, nline: bin.line, ncol: bin.col };
            let call: Call = { eid: facts.fresh_eid(st.cu), k: K.call, callee: dot, args: [bin.l], names: [], order: [], line: bin.line, col: bin.col };
            let res = typeof_receiver(st, call, bin, dot, tc_methods[at]);
            if (res.typ.k != K.tbool && res.typ.k != K.tunk) {
                res = tc_res(type_node({ k: K.tbool }), fail(res.st, "'has()' used by 'in' must return bool, got " + tstr(res.typ), bin.line, bin.col));
            };
            return res;
        };
    };
    typeof_in(st, lt, rt, bin.line, bin.col)
};

// Zero-alloc `for x in c` / `for k, v in c` via `c.iter()` returning a cursor
// whose `next()` yields `T?` (or `(K, V)?` for two loop variables).
def typeof_iter_foreach(st: TcSt, loop: Foreach, recv_t: Type, pairs: bool) -> TcRes {
    let void_t = type_node({ k: K.tvoid });
    let iter_at = method_index(recv_t, "iter", loop.line);
    if (iter_at < 0) {
        return tc_res(void_t, fail(st, "type " + tstr(recv_t) + " has no 'iter()' method", loop.line, loop.col));
    };
    let iter_m = tc_methods[iter_at];
    let iter_sig = lookup(st.bindings, iter_m.name).typ;
    if (iter_sig.k != K.tfunc || len((iter_sig as TFunc).args) != 1) {
        return tc_res(void_t, fail(st, "'iter()' on " + tstr(recv_t) + " must take no extra arguments", loop.line, loop.col));
    };
    let it_t = (iter_sig as TFunc).ret;
    let next_at = method_index(it_t, "next", loop.line);
    if (next_at < 0) {
        return tc_res(void_t, fail(st, "iterator type " + tstr(it_t) + " from 'iter()' must define 'next() -> T?'", loop.line, loop.col));
    };
    let next_m = tc_methods[next_at];
    let next_sig = lookup(st.bindings, next_m.name).typ;
    if (next_sig.k != K.tfunc || len((next_sig as TFunc).args) != 1) {
        return tc_res(void_t, fail(st, "'next()' on " + tstr(it_t) + " must take no extra arguments", loop.line, loop.col));
    };
    let next_ret = unfold((next_sig as TFunc).ret);
    if (next_ret.k != K.topt && next_ret.k != K.tunk) {
        return tc_res(void_t, fail(st, "'next()' on " + tstr(it_t) + " must return an option 'T?', got " + tstr(next_ret), loop.line, loop.col));
    };
    let elem_t = next_ret.k == K.topt ? unfold((next_ret as TOf).of) : t_unk();
    if (pairs && elem_t.k != K.tunk) {
        if (elem_t.k != K.trec || trec_field_type(elem_t, "$0").k == K.tnone || trec_field_type(elem_t, "$1").k == K.tnone || len((elem_t as TRec).fields) != 2) {
            return tc_res(void_t, fail(st, "'for k, v in' needs 'next()' to return a 2-tuple '(K, V)?', got " + tstr(next_ret), loop.line, loop.col));
        };
    };
    let uid = facts.fresh_eid(st.cu) as str;
    let it_name = "$it" + uid;
    let nxt_name = "$nxt" + uid;
    let iter_call: Node = { eid: facts.fresh_eid(st.cu), k: K.call,
        callee: { eid: facts.fresh_eid(st.cu), k: K.dot, obj: loop.iter, key: "iter", line: loop.line, col: loop.col, nline: loop.line, ncol: loop.col },
        args: [], names: [], order: [], line: loop.line, col: loop.col };
    let next_call: Node = { eid: facts.fresh_eid(st.cu), k: K.call,
        callee: { eid: facts.fresh_eid(st.cu), k: K.dot, obj: made_leaf(st, loop, K.id, it_name), key: "next", line: loop.line, col: loop.col, nline: loop.line, ncol: loop.col },
        args: [], names: [], order: [], line: loop.line, col: loop.col };
    let bind_it: Node = { eid: facts.fresh_eid(st.cu), k: K.decl, kind: "let", name: it_name, typ: { k: K.tnone }, v: iter_call, line: loop.line, col: loop.col, nline: loop.line, ncol: loop.col };
    let bind_nxt: Node = { eid: facts.fresh_eid(st.cu), k: K.decl, kind: "let", name: nxt_name, typ: { k: K.tnone }, v: next_call, line: loop.line, col: loop.col, nline: loop.line, ncol: loop.col };
    let stop_test: Node = { eid: facts.fresh_eid(st.cu), k: K.un, op: "!", e: made_call(st, loop, "is_some", [made_leaf(st, loop, K.id, nxt_name)]), line: loop.line, col: loop.col };
    let brk: Node = { eid: facts.fresh_eid(st.cu), k: K.kw_break, v: "", line: loop.line, col: loop.col };
    let stop_if: Node = { eid: facts.fresh_eid(st.cu), k: K.kw_if, cond: stop_test, then: { eid: facts.fresh_eid(st.cu), k: K.block, stmts: [brk], line: loop.line, col: loop.col }, els: { eid: facts.fresh_eid(st.cu), k: K.block, stmts: [], line: loop.line, col: loop.col }, has_else: false, line: loop.line, col: loop.col };
    let hdr: [Node] = [bind_nxt, stop_if];
    if (pairs) {
        let cut = index_of(loop.other, "@");
        let at = unwrap(loop.other[cut + 1:] to long);
        let pair_name = "$pair" + uid;
        let bind_pair: Node = { eid: facts.fresh_eid(st.cu), k: K.decl, kind: "let", name: pair_name, typ: { k: K.tnone }, v: made_call(st, loop, "unwrap", [made_leaf(st, loop, K.id, nxt_name)]), line: loop.line, col: loop.col, nline: loop.line, ncol: loop.col };
        let k_val: Node = { eid: facts.fresh_eid(st.cu), k: K.dot, obj: made_leaf(st, loop, K.id, pair_name), key: "$0", line: loop.line, col: loop.col, nline: loop.line, ncol: loop.col };
        let v_val: Node = { eid: facts.fresh_eid(st.cu), k: K.dot, obj: made_leaf(st, loop, K.id, pair_name), key: "$1", line: at / 65536, col: at % 65536, nline: at / 65536, ncol: at % 65536 };
        let bind_k: Node = { eid: facts.fresh_eid(st.cu), k: K.decl, kind: "let", name: loop.name, typ: { k: K.tnone }, v: k_val, line: loop.line, col: loop.col, nline: loop.line, ncol: loop.col };
        let bind_v: Node = { eid: facts.fresh_eid(st.cu), k: K.decl, kind: "let", name: loop.other[:cut], typ: { k: K.tnone }, v: v_val, line: at / 65536, col: at % 65536, nline: at / 65536, ncol: at % 65536 };
        hdr += bind_pair;
        hdr += bind_k;
        hdr += bind_v;
    } else {
        let bind_x: Node = { eid: facts.fresh_eid(st.cu), k: K.decl, kind: "let", name: loop.name, typ: { k: K.tnone }, v: made_call(st, loop, "unwrap", [made_leaf(st, loop, K.id, nxt_name)]), line: loop.line, col: loop.col, nline: loop.line, ncol: loop.col };
        hdr += bind_x;
    };
    let body: Node = { eid: facts.fresh_eid(st.cu), k: K.block, stmts: hdr + (loop.body as Block).stmts, line: loop.body.line, col: loop.body.col };
    let wloop: Node = { eid: facts.fresh_eid(st.cu), k: K.kw_while, cond: { eid: facts.fresh_eid(st.cu), k: K.bool, v: "true", line: loop.line, col: loop.col }, body, line: loop.line, col: loop.col };
    let lowered: Node = { eid: facts.fresh_eid(st.cu), k: K.block, stmts: [bind_it, wloop], line: loop.line, col: loop.col };
    let res = typeof_expr(st, lowered);
    lower_site(st, loop, lowered);
    tc_res(void_t, res.st)
};

// `for i, x in xs`: a loop over the indices of an array or a string, or over
// the keys of a map, with the second name bound first in the body.
def typeof_pairs(st: TcSt, loop: Foreach) -> TcRes {
    let void_t = type_node({ k: K.tvoid });
    let from = typeof_expr(st, loop.iter);
    st = from.st;
    let t = unfold(from.typ);
    let cut = index_of(loop.other, "@");
    let at = unwrap(loop.other[cut + 1:] to long);
    if t.k != K.tarr && t.k != K.tarrfix && t.k != K.tview && t.k != K.tstr && t.k != K.tmap {
        if (len(tc_methods) > 0 && method_index(from.typ, "iter", loop.line) >= 0) {
            return typeof_iter_foreach(st, loop, from.typ, true);
        };
        if t.k != K.tunk { st = fail(st, "'for' with two names needs an array, a map or a string, got " + tstr(from.typ), loop.line, loop.col) }
        st = st_bind(st, loop.name, t_unk(), "local", loop.line, loop.col);
        st = st_bind(st, loop.other[:cut], t_unk(), "local", at / 65536, at % 65536);
        return tc_res(void_t, typeof_block(st, loop.body as Block).st)
    }
    let name = "$pairs" + facts.fresh_eid(st.cu) as str;
    let bind = let_of(st, name, loop.iter, from.typ);
    let value: Node = { eid: facts.fresh_eid(st.cu), k: K.index, arr: made_leaf(st, loop, K.id, name), idx: made_leaf(st, loop, K.id, loop.name), line: loop.line, col: loop.col };
    if t.k == K.tmap { value = made_call(st, loop, "unwrap", [value]) }
    let second: Node = { eid: facts.fresh_eid(st.cu), k: K.decl, kind: "let", name: loop.other[:cut], typ: { k: K.tnone }, v: value, line: at / 65536, col: at % 65536, nline: at / 65536, ncol: at % 65536 };
    let body: Node = { eid: facts.fresh_eid(st.cu), k: K.block, stmts: [second] + (loop.body as Block).stmts, line: loop.body.line, col: loop.body.col };
    let made: Node = { eid: facts.fresh_eid(st.cu), k: K.forrange, name: loop.name, lo: made_leaf(st, loop, K.num, "0"), hi: made_call(st, loop, "len", [made_leaf(st, loop, K.id, name)]), body, line: loop.line, col: loop.col };
    if t.k == K.tmap { made = { eid: facts.fresh_eid(st.cu), k: K.kw_foreach, name: loop.name, other: "", iter: made_leaf(st, loop, K.id, name), body, line: loop.line, col: loop.col } }
    st = typeof_expr(st, made).st;
    lower_site(st, loop, typed_block(st, [bind, made], void_t));
    tc_res(void_t, st)
}

// ── what a match covers ──────────────────────────────────────────────────

// One thing a pattern asks: that the value at `path` is one of these members
// (`is`), that an option is `some` or `none`, or that it equals a literal
// (`lit`). "$" is the subject, "$.f" its field f, "$!" an option's payload.
type Ask = { path: str, typ: Type, kind: str, of: [Type], lit: str };
// What a pattern asks, all of it. `loose`: a guard, or a value only known at
// run time, may still turn it down.
type Row = { asks: [Ask], loose: bool, what: str, line: long, col: long };

// The part of the subject `e` reads, or "" for anything else.
def match_path(st: TcSt, e: Node) -> str {
    if e.k == K.id { return (e as Leaf).v.starts_with("$m") || (e as Leaf).v.starts_with("$d") ? "$" : "" }
    if e.k == K.call {
        let call = e as Call;
        if call.callee.k != K.id || (call.callee as Leaf).v != "unwrap" { return "" }
        let of = self(st, call.args[0]);
        return of == "" ? "" : of + "!"
    }
    if e.k != K.dot || (e as Dot).obj.k != K.narrow { return "" }
    let from = ((e as Dot).obj as Narrow).e;
    let of = self(st, from);
    if of == "" { return "" }
    of + (facts.checked_type(st.cu, from).k == K.topt ? "!" : "") + "." + (e as Dot).key
}

def match_row(test: Node, what: str, asks: [Ask], loose: bool) -> Row { { asks, loose, what, line: test.line, col: test.col } }

// The ways a test can hold, one row each.
def match_rows(st: TcSt, test: Node) -> [Row] {
    if test.k == K.bin && (test as Bin).op in ["&&", "||"] {
        let l = match_rows(st, (test as Bin).l);
        let r = match_rows(st, (test as Bin).r);
        if (test as Bin).op == "||" { return l + r }
        let both: [Row] = [];
        for a in l { for b in r { if len(both) < 256 { both += { ...a, asks: a.asks + b.asks, loose: a.loose || b.loose, what: a.what == "" ? b.what : a.what } } } }
        return both
    }
    if test.k == K.rectest {
        let is = test as Narrow;
        let path = match_path(st, is.e);
        let s = unfold(facts.checked_type(st.cu, is.e));
        let t = unfold(is.typ);
        let what = t.k == K.tpat ? "record pattern" : "type pattern";
        if path == "" { return [match_row(test, "", [], true)] }
        let asks: [Ask] = [];
        if s.k == K.topt {
            asks += { path, typ: s, kind: "some", of: [], lit: "" };
            path += "!";
            s = unfold((s as TOf).of)
        }
        if s.k == K.tunion { asks += { path, typ: s, kind: "is", of: t.k == K.tpat ? pat_members(s, t) : parts_of(is.typ), lit: "" } }
        return [match_row(test, what, asks, false)]
    }
    if test.k == K.call && (test as Call).callee.k == K.id && ((test as Call).callee as Leaf).v == "is_some" {
        let of = (test as Call).args[0];
        let path = match_path(st, of);
        if path != "" { return [match_row(test, "some pattern", [{ path, typ: unfold(facts.checked_type(st.cu, of)), kind: "some", of: [], lit: "" }], false)] }
    }
    if test.k == K.bin && (test as Bin).op == "==" {
        let bin = test as Bin;
        let path = match_path(st, bin.l);
        let lit = pattern_literal(bin.r);
        let typ = unfold(facts.checked_type(st.cu, bin.l));
        if path != "" && lit != "" {
            let kind = lit == "none" ? "none" : "lit";
            return [match_row(test, "literal", [{ path, typ, kind, of: [], lit }], false)]
        }
    }
    return [match_row(test, "", [], true)]
}

def ask_allows(a: Ask, c: Ask) -> bool {
    if a.kind != c.kind { return false }
    if a.kind == "is" { return a.of.some(m => teq(m, c.of[0])) }
    a.kind != "lit" || a.lit == c.lit
}

// Every answer there is at the place `a` asks about. A literal's type has more
// values than the rows name: `lit: ""` stands for the others.
def ask_answers(a: Ask, rows: [Row]) -> [Ask] {
    if a.kind == "is" { return union_parts(a.typ).map(m => ({ ...a, of: [m] })) }
    if a.typ.k == K.topt { return [{ ...a, kind: "none" }, { ...a, kind: "some" }] }
    if a.typ.k == K.tbool { return [{ ...a, lit: K.bool as str + ":true" }, { ...a, lit: K.bool as str + ":false" }] }
    let out: [Ask] = [];
    for r in rows { for b in r.asks {
        if b.path == a.path && b.kind == "lit" && !out.some(o => o.lit == b.lit) { out += b }
    } }
    out + { ...a, lit: "" }
}

// Answers no row takes, `must` among them, or none when the rows take all.
let match_steps = 0;
def unmatched(rows: [Row], must: [Ask]) -> [Ask]? {
    match_steps++;
    if match_steps > 100000 { return none }
    let at = 0;
    if len(must) == 0 {
        if len(rows) == 0 { return some([]) }
        while at < len(rows) && len(rows[at].asks) > 0 { at++ }
        if at < len(rows) { return none }
    }
    let first = len(must) > 0 ? must[0] : rows[0].asks[0];
    for c in ask_answers(first, rows + { asks: must, loose: false, what: "", line: 0, col: 0 }) {
        if must.some(a => a.path == c.path && !ask_allows(a, c)) { continue }
        let left: [Row] = [];
        for r in rows {
            if !r.asks.some(a => a.path == c.path && !ask_allows(a, c)) { left += { ...r, asks: r.asks.filter(a => a.path != c.path) } }
        }
        if let some(more) = unmatched(left, must.filter(a => a.path != c.path)) { return some([c] + more) }
    }
    none
}

// The value those answers describe, as a pattern.
def match_show(answers: [Ask], path: str, typ: Type) -> str {
    let t = unfold(typ);
    let head = "";
    if let some(a) = answers.find(b => b.path == path) {
        if a.kind == "none" { return "none" }
        if a.kind == "some" { return "some(" + match_show(answers, path + "!", (t as TOf).of) + ")" }
        if a.kind == "lit" { return a.lit == "" ? "_" : a.lit[index_of(a.lit, ":") + 1:] }
        head = tstr(a.of[0]);
        t = unfold(a.of[0])
    }
    if t.k != K.trec || !answers.some(b => b.path.starts_with(path + ".")) { return head == "" ? "_" : head }
    let fields = (t as TRec).fields;
    if tuple_n(fields) >= 0 { return "(" + join(fields.map(f => match_show(answers, path + "." + f.name, f.typ)), ", ") + ")" }
    let parts: [str] = [];
    for f in fields {
        let v = match_show(answers, path + "." + f.name, f.typ);
        if v != "_" { parts += f.name + ": " + v }
    }
    if len(parts) == 0 { return head == "" ? "_" : head }
    return (nominal(t) == "" ? "" : head + " ") + "{ " + join(parts, ", ") + " }"
}

// `let P = e` is a copy of e, `if P matches {} else { ... }` and the names.
// Without an `else` of its own the pattern must match whatever e holds, and
// then there is nothing to test.
def check_let_pattern(st: TcSt, stmts: [Node], i: long) -> TcSt {
    if i == 0 || stmts[i].k != K.kw_if || stmts[i - 1].k != K.decl || !(stmts[i - 1] as Decl).name.starts_with("$d") { return st }
    let subject = unfold(lookup(st.bindings, (stmts[i - 1] as Decl).name).typ);
    let test = stmts[i] as If;
    let or = (test.els as Block).stmts;
    let bare = len(or) == 1 && or[0].k == K.matchend;
    if !bare && !flow_leaves(test.els) {
        st = fail(st, "the 'else' of a 'let' must not go on: end it with return, break, continue or exit", test.els.line, test.els.col)
    }
    if subject.k == K.tunk { return st }
    match_steps = 0;
    let missed: [Ask]? = none;
    if test.cond.k != K.bool { missed = unmatched(match_rows(st, test.cond).filter(r => !r.loose), []) }
    if !bare {
        if missed == none { st = fail(st, "this pattern always matches, so the 'else' never runs", test.els.line, test.els.col) }
        return st
    }
    if missed != none {
        let shown = match_show(missed!, "$", subject);
        if shown.contains("_") { shown = "every " + tstr(subject) }
        return fail(st, "this pattern does not match " + shown + "; add 'else { return }' or another way out", or[0].line, or[0].col)
    }
    lower_site(st, test, typed(st, { eid: facts.fresh_eid(st.cu), k: K.void, line: test.line, col: test.col }, type_node({ k: K.tvoid })));
    st
}

// A match is a copy of its subject and an if chain. Read the chain back once
// its types are known: every arm must be able to match, and without a `_` arm
// every value must have one.
def check_match_arms(st: TcSt, stmts: [Node]) -> TcSt {
    if (len(stmts) != 2 || stmts[0].k != K.decl) { return st; };
    let decl = stmts[0] as Decl;
    if (!decl.name.starts_with("$m")) { return st; };
    let subject = unfold(lookup(st.bindings, decl.name).typ);
    check_match_cases(st, subject, stmts[1])
}

// A typed expression catch has exactly the same pattern tree as match,
// but binds its subject on the error path instead of in a declaration.
def check_match_cases(st: TcSt, subject: Type, arm: Node) -> TcSt {
    let rows: [Row] = [];
    let values = false;
    match_steps = 0;
    while (arm.k == K.kw_if) {
        for r in match_rows(st, (arm as If).cond) {
            if r.asks.some(a => a.kind == "lit") { values = true }
            if len(rows) > 0 && r.what != "" && unmatched([], r.asks) != none && unmatched(rows, r.asks) == none && match_steps <= 100000 {
                st = r.what == "literal" ? fail(st, "duplicate literal pattern", r.line, r.col) : fail(st, r.what + " already covered", r.line, r.col)
            }
            if !r.loose { rows += r }
        }
        arm = (arm as If).els
    };
    if arm.k == K.block && len((arm as Block).stmts) == 1 { arm = (arm as Block).stmts[0] }
    if arm.k != K.matchend || subject.k == K.tunk { return st }
    let hint = values ? "; value patterns match only the values they name and cover no type" : "";
    let missing: [str] = [];
    if subject.k == K.tunion {
        for m in union_parts(subject) {
            if let some(answers) = unmatched(rows, [{ path: "$", typ: subject, kind: "is", of: [m], lit: "" }]) { missing += match_show(answers, "$", subject) }
        }
    } else if let some(answers) = unmatched(rows, []) {
        if !(subject.k in [K.topt, K.trec, K.tbool]) { return fail(st, "non-exhaustive match on " + tstr(subject) + " (add a '_' arm" + hint + ")", arm.line, arm.col) }
        missing += match_show(answers, "$", subject)
    }
    if len(missing) == 0 { return st }
    fail(st, "non-exhaustive match: nothing matches " + join(missing, ", ") + " (add an arm or '_'" + hint + ")", arm.line, arm.col)
};

// Names are already unique. Only narrow an unaliased local whose value
// cannot change through a capture, address or assignment.
// ── narrowing ────────────────────────────────────────────────────────────

const FLOW_ANYTIME = 1000000;
def flow_wrote(n: Node, depth: long) -> void { if n.k == K.id { flow_wrote_name((n as Leaf).v, depth) } }
def flow_wrote_name(name: str, depth: long) -> void { flow_writes[name] = max(flow_writes[name] ?? 0, depth) }

def flow_collect(n: Node, depth: long) -> void {
    // Only a function boundary changes depth. Reuse one visitor over the
    // rest of the subtree instead of capturing depth at every expression.
    node_walk(n, child => {
        let k = child.k;
        if k == K.func {
            node_each_child(child, inner => flow_collect(inner, depth + 1));
            return false
        }
        if k == K.assign { flow_wrote_name((child as Assign).name, depth) }
        else if k == K.opassign { flow_wrote((child as OpAssign).tgt, depth) }
        else if k == K.incdec { flow_wrote((child as IncDec).tgt, depth) }
        else if k == K.addr { flow_wrote((child as Wrap).e, FLOW_ANYTIME) }
        true
    })
}

def flow_writes_in(n: Node, name: str) -> bool {
    let k = n.k;
    if k == K.assign && (n as Assign).name == name { return true }
    if k == K.opassign && flow_is((n as OpAssign).tgt, name) { return true }
    if k == K.incdec && flow_is((n as IncDec).tgt, name) { return true }
    let found = false;
    node_each_child(n, child => { if !found { found = flow_writes_in(child, name) } });
    found
}
def flow_is(n: Node, name: str) -> bool { n.k == K.id && (n as Leaf).v == name }
def is_none(n: Node) -> bool { flow_is(n, "none") }

def flow_type(name: str) -> Type? {
    let i = len(proved);
    while i > flow_floor {
        i--;
        let f = proved[i];
        if f.name == name {
            if f.typ.k == K.tnone || (i < flow_late && flow_writes[name] != none) { return none }
            return some(f.typ)
        }
    }
    none
}

def flow_known(e: Node) -> bool { len(proved) > 0 && e.k == K.id && flow_type((e as Leaf).v) != none }

def flow_end(mark: long) -> void { if len(proved) > mark { proved = proved[0:mark] } }

def flow_fact(st: TcSt, name: str, typ: Type) -> void {
    if !flow_ready {
        flow_ready = true;
        flow_writes = {};
        flow_collect(flow_ast, 1)
    }
    let b = lookup(st.bindings, name);
    // Another unit's variable is written there, out of sight.
    if b.kind in ["", "func", "intrinsic"] || b.line < 0 || name[0] == '$' { return }
    // Written by a nested function, or by the code around this one while a
    // thread runs it: a write could fall between the test and the use.
    let written = flow_writes[name] ?? 0;
    if written > b.fdepth + 1 || (written > 0 && b.fdepth < st.fdepth) { return }
    proved += { name, typ }
}

// End the facts from `mark` on whose variable one of `regions` writes.
def flow_drop(mark: long, regions: [Node]) -> void {
    for i in mark..len(proved) {
        let name = proved[i].name;
        if flow_writes[name] == none || flow_type(name) == none { continue }
        for r in regions {
            if flow_writes_in(r, name) { proved += { name, typ: { k: K.tnone } }; break }
        }
    }
}

// Add what `cond` being `truth` proves, for code that `regions` are run
// before or as part of.
def flow_assume(st: TcSt, cond: Node, truth: bool, regions: [Node]) -> void {
    let mark = len(proved);
    flow_learn(st, cond, truth);
    if len(proved) > mark { flow_drop(mark, regions) }
}

def flow_learn(st: TcSt, cond: Node, truth: bool) -> void {
    if cond.k == K.un && (cond as Un).op == "!" { return flow_learn(st, (cond as Un).e, !truth) }
    if cond.k == K.id && truth { return flow_there(st, cond) }
    if cond.k == K.rectest { return flow_member(st, cond as Narrow, truth) }
    if cond.k != K.bin { return }
    let bin = cond as Bin;
    if bin.op == "==" || bin.op == "!=" {
        if !flow_case(st, bin.l, bin.r, (bin.op == "==") == truth) { flow_case(st, bin.r, bin.l, (bin.op == "==") == truth) }
        if (bin.op == "!=") == truth {
            if is_none(bin.r) { flow_there(st, bin.l) } else if is_none(bin.l) { flow_there(st, bin.r) }
        }
    } else if (bin.op == "&&" && truth) || (bin.op == "||" && !truth) {
        flow_learn(st, bin.l, truth);
        flow_learn(st, bin.r, truth)
    } else if bin.op == "&&" || bin.op == "||" { flow_either(st, bin, truth) }
}

// `x is A || x is B`: either side may be what held, so x is one of both.
def flow_either(st: TcSt, bin: Bin, truth: bool) -> void {
    let mark = len(proved);
    flow_learn(st, bin.l, truth);
    let l = proved[mark:];
    flow_end(mark);
    flow_learn(st, bin.r, truth);
    let r = proved[mark:];
    flow_end(mark);
    for a in l { for b in r {
        if a.name == b.name {
            let had = lookup(st.bindings, a.name).typ;
            if unfold(had).k == K.tunion {
                let ms = parts_of(a.typ) + parts_of(b.typ);
                flow_fact(st, a.name, flow_union(union_parts(unfold(had)).filter(m => ms.some(e => teq(e, m)))))
            } else if teq(a.typ, b.typ) { flow_fact(st, a.name, a.typ) }
        }
    } }
}

// `x == Color.Red` is `x is Color.Red` when the case has no fields.
def flow_case(st: TcSt, e: Node, value: Node, truth: bool) -> bool {
    if e.k != K.id || value.k != K.cast || (value as Narrow).e.k != K.cast { return false }
    let typ = ((value as Narrow).e as Narrow).typ;
    if !is_unit(typ) { return false }
    flow_member(st, { eid: 0, k: K.rectest, e, typ, line: e.line, col: e.col }, truth);
    true
}

def flow_union(ts: [Type]) -> Type { len(ts) == 1 ? ts[0] : type_node({ k: K.tunion, ts }) }

// An option that is there.
def flow_there(st: TcSt, e: Node) -> void {
    if e.k != K.id { return }
    let name = (e as Leaf).v;
    if flow_type(name) != none { return }
    let t = unfold(lookup(st.bindings, name).typ);
    if t.k == K.topt && (t as TOf).of.k != K.tunk { flow_fact(st, name, (t as TOf).of) }
}

// A member test: the members it names, or when it failed the others.
def flow_member(st: TcSt, test: Narrow, truth: bool) -> void {
    if test.e.k != K.id { return }
    let name = (test.e as Leaf).v;
    if name[0] == '$' {
        if flow_alias[name] == none { return }
        name = flow_alias[name]!
    }
    let s = unfold(flow_type(name) ?? lookup(st.bindings, name).typ);
    let t = unfold(test.typ);
    if s.k == K.topt { if truth { flow_fact(st, name, (s as TOf).of) } return }
    if s.k != K.tunion || t.k == K.tpat { return }
    let ts = parts_of(t);
    let left = union_parts(s).filter(m => ts.some(e => teq(e, m)) == truth);
    if len(left) > 0 && len(left) < len(union_parts(s)) { flow_fact(st, name, flow_union(left)) }
}
def parts_of(t: Type) -> [Type] { unfold(t).k == K.tunion ? union_parts(unfold(t)) : [t] }

// Read an option as declared: `x == none`, `if x`, `x || y` and the copy a
// `match`, `?.` or `??` makes all ask whether it is there.
def flow_declared(st: TcSt, e: Node) -> void {
    if e.k == K.id && unfold(lookup(st.bindings, (e as Leaf).v).typ).k == K.topt { flow_keep = e.eid }
}

// The type of `id` here, its use replaced by the member or payload it holds.
def flow_read(st: TcSt, id: Leaf, declared: Type) -> Type {
    let known: Type? = none;
    if flow_keep != id.eid { known = flow_type(id.v) }
    flow_keep = -1;
    if known == none {
        if st.lower[id.eid] != none { lower_site(st, id, id) }
        return declared
    }
    let t = known!;
    let from = declared;
    let e = cond_leaf(st, id, K.id, id.v, unfold(from));
    if unfold(from).k == K.topt {
        from = (unfold(from) as TOf).of;
        e = unwrapped(st, e, from)
    }
    if !teq(from, t) { e = typed(st, { eid: facts.fresh_eid(st.cu), k: K.narrow, e, typ: t, line: id.line, col: id.col }, unfold(t)) }
    lower_site(st, id, e);
    is_readonly(declared) ? read_view(t) : t
}
def unwrapped(st: TcSt, e: Node, t: Type) -> Node {
    let callee: Node = { eid: facts.fresh_eid(st.cu), k: K.id, v: "unwrap", line: e.line, col: e.col };
    typed(st, { eid: facts.fresh_eid(st.cu), k: K.call, callee, args: [e], names: [], order: [], line: e.line, col: e.col }, unfold(t))
}

// A narrowed variable going where only its declared type fits.
def flow_restore(st: TcSt, e: Node, want: Type) -> bool {
    if e.k != K.id || st.lower[e.eid] == none { return false }
    let declared = lookup(st.bindings, (e as Leaf).v).typ;
    if !(unfold(declared).k in [K.topt, K.tunion]) || !tcompat(declared, want) { return false }
    lower_site(st, e, e);
    typed(st, e, unfold(declared));
    true
}

// A narrowed variable compared with a value of its declared type.
def flow_match(st: TcSt, e: Node, got: Type, other: Type) -> Type {
    if e.k != K.id || st.lower[e.eid] == none || teq(got, other) { return got }
    let declared = lookup(st.bindings, (e as Leaf).v).typ;
    if !(unfold(declared).k in [K.topt, K.tunion]) { return got }
    if !teq(declared, other) && !(has_free(other) && unfold(declared).k == K.topt && tcompat(other, declared)) { return got }
    lower_site(st, e, e);
    typed(st, e, unfold(declared));
    declared
}

// Around each statement of a block: a write ends what is known, and an `if`
// that leaves the block proves its condition for the rest.
def flow_before(st: TcSt, s: Node) -> void {
    if s.k == K.assign && !flow_writes_in((s as Assign).v, (s as Assign).name) { return }
    if s.k == K.decl && (s as Decl).name.starts_with("$") { flow_declared(st, (s as Decl).v) }
    flow_drop(flow_floor, [s])
}
def flow_after(st: TcSt, s: Node) -> void {
    if s.k == K.assign && len(proved) > 0 { flow_drop(flow_floor, [s]) }
    if s.k != K.kw_if { return }
    let branch = s as If;
    let then = flow_leaves(branch.then);
    let els = branch.has_else && flow_leaves(branch.els);
    if then != els { flow_assume(st, branch.cond, els, [branch.cond, then ? branch.els : branch.then]) }
}
// `match x { ... }` tests a copy of x. What its patterns prove holds for x too,
// unless one of them writes it.
def flow_match_subject(st: TcSt, stmts: [Node]) -> void {
    if len(stmts) != 2 || stmts[0].k != K.decl || stmts[1].k != K.kw_if { return }
    let subject = stmts[0] as Decl;
    if !subject.name.starts_with("$m") || subject.v.k != K.id { return }
    let name = (subject.v as Leaf).v;
    if unfold(lookup(st.bindings, name).typ).k != K.tunion { return }
    let arm = stmts[1];
    while arm.k == K.kw_if {
        if flow_writes_in((arm as If).cond, name) { return }
        arm = (arm as If).els
    }
    flow_alias[subject.name] = name
}
def flow_leaves(s: Node) -> bool {
    if s.k in [K.ret, K.kw_break, K.kw_continue, K.matchend] { return true }
    if s.k == K.call { return flow_is((s as Call).callee, "exit") }
    if s.k == K.block {
        let stmts = (s as Block).stmts;
        let i = len(stmts);
        while (i > 0 && stmts[i - 1].k == K.void) { i--; };
        return i > 0 && flow_leaves(stmts[i - 1])
    }
    s.k == K.kw_if && (s as If).has_else && flow_leaves((s as If).then) && flow_leaves((s as If).els)
}

def typeof_block(st: TcSt, node: Block) -> TcRes {
    // No scope push: names are unique post-rename, blocks share the frame.
    let last: Type = type_node({ k: K.tvoid });
    let mark = len(proved);
    let bstmts: [Node] = node.stmts;
    flow_match_subject(st, bstmts);
    bstmts.foreach((e, i) => {
        if len(proved) > 0 { flow_before(st, e) }
        let r = typeof_expr(st, e);
        st = r.st;
        last = r.typ;
        flow_after(st, e);
        st = check_let_pattern(st, bstmts, i);
    });
    flow_end(mark);
    facts.checked_set_type(st.cu, node, last);
    tc_res(last, check_match_arms(st, bstmts))
};

// An arm's value going where `want` is declared. The conversion belongs to
// the whole `if`, or to arm_as once the arms are known to differ, so nothing
// is noted here.
def typeof_arm(st: TcSt, node: Node, want: Type) -> TcRes {
    if want.k == K.tnone { return typeof_expr(st, node) }
    let r = typeof_want_go(st, node, want);
    facts.checked_set_type(st.cu, node, unfold(r.typ));
    node.k == K.block || node.k == K.kw_if ? r : drop_result(node, r, want)
}

// The expression that gives an arm its value.
def arm_tail(n: Node) -> Node {
    if n.k == K.block {
        let stmts = (n as Block).stmts;
        if len(stmts) > 0 { return arm_tail(stmts[len(stmts) - 1]) }
    }
    n
}

// The arm with its value converted to `want`, each nested arm on its own.
def arm_as(st: TcSt, n: Node, want: Type) -> Node {
    if n.k == K.block && len((n as Block).stmts) > 0 {
        let stmts = (n as Block).stmts;
        stmts[len(stmts) - 1] = arm_as(st, stmts[len(stmts) - 1], want);
        return typed(st, n, unfold(want))
    }
    if n.k == K.kw_if && (n as If).has_else {
        let branch = n as If;
        branch.then = arm_as(st, branch.then, want);
        branch.els = arm_as(st, branch.els, want);
        return typed(st, n, unfold(want))
    }
    let got = facts.checked_type(st.cu, n);
    if got.k == K.tunk || teq(got, want) { return n }
    typed(st, { eid: facts.fresh_eid(st.cu), k: K.cast, e: n, typ: want, line: n.line, col: n.col }, unfold(want))
}

def typeof_if(st: TcSt, branch: If, want: Type) -> TcRes {
    if len(proved) > 0 { flow_declared(st, branch.cond) }
    let c = typeof_expr(st, branch.cond);
    let test = typeof_cond(c.st, branch.cond, c.typ, "'if' condition", branch.line, branch.col);
    st = test.st;
    branch.cond = test.node;
    // VOID law: an `if` without `else` is a STATEMENT -- its value is
    // nothing, whatever the then-branch computes. No forced else branch, no
    // forced `0;` tail in user programs.
    let mark = len(proved);
    flow_assume(st, branch.cond, true, [branch.cond]);
    if !branch.has_else {
        let done = typeof_expr(st, branch.then);
        flow_end(mark);
        return tc_res(type_node({ k: K.tvoid }), done.st)
    }
    let t = typeof_arm(st, branch.then, want);
    flow_end(mark);
    // `els` may be a nested `if` (else-if chain), not a block.
    flow_assume(st, branch.cond, false, branch.els.k == K.block ? [branch.cond] : [branch.cond, branch.els]);
    let e = typeof_arm(t.st, branch.els, want);
    flow_end(mark);
    st = e.st;
    if teq(t.typ, e.typ) && !(t.typ.k == K.tfloat && unfold(want).k == K.tf32) {
        // An arm of unknown type -- typically a self call, whose type is the
        // one being inferred -- takes the other's.
        let ro = is_readonly(e.typ) || (e.typ.k == K.tunion && view_rank(e.typ) && is_readonly(try_parts(e.typ).ok));
        return tc_res((t.typ.k == K.tunk && e.typ.k != K.tnone) || ro ? e.typ : t.typ, st)
    }
    // One branch may already be an explicit Result and the other a
    // plain success. Wrap just the latter, including void completion.
    if want.k == K.tunion && st.ret.k == K.tunion && teq(st.ret, want) {
        let parts = try_parts(want);
        if parts.err.k != K.tnone {
            let a = tcompat(t.typ, want);
            let b = tcompat(e.typ, want);
            if a != b && (a ? converts(e.typ, parts.ok, arm_tail(branch.els)) : converts(t.typ, parts.ok, arm_tail(branch.then))) {
                let then = a ? arm_as(st, branch.then, want) : success_expr(st, branch.then, want);
                let els = b ? arm_as(st, branch.els, want) : success_expr(st, branch.els, want);
                lower_site(st, branch, { ...branch, then, els });
                return tc_res(want, st)
            }
        }
    }
    // Where a type is declared each arm converts to it by itself, so arms
    // may hold different members of a union. A statement arm has no value.
    if want.k != K.tnone && t.typ.k != K.tvoid && e.typ.k != K.tvoid {
        let errors = len(st.errors);
        let a = arm_tail(branch.then);
        let b = arm_tail(branch.els);
        st = expect_value(st, t.typ, want, a, "branch value", a.line, a.col);
        st = expect_value(st, e.typ, want, b, "branch value", b.line, b.col);
        if len(st.errors) > errors { return tc_res(t_unk(), st) }
        branch.then = arm_as(st, branch.then, want);
        branch.els = arm_as(st, branch.els, want);
        return tc_res(want, st)
    }
    // `x is A ? x : y`: x is what y is again.
    let then = flow_match(st, arm_tail(branch.then), t.typ, e.typ);
    let els = teq(then, t.typ) ? flow_match(st, arm_tail(branch.els), e.typ, t.typ) : e.typ;
    if !teq(then, t.typ) || !teq(els, e.typ) {
        let whole = teq(then, t.typ) ? els : then;
        branch.then = arm_as(st, branch.then, whole);
        branch.els = arm_as(st, branch.els, whole);
        return tc_res(whole, st)
    }
    // VOID law: arms that disagree on a type (a value arm vs a statement arm,
    // or two different values) make the whole `if` a statement -- void, not
    // usable as a value. Using it as one errors at that use.
    tc_res(type_node({ k: K.tvoid }), st)
}

// A type an `if` arm can be converted to: one that was written, or found.
def arm_want(want: Type) -> bool {
    !(unfold(want).k in [K.tnone, K.tunk, K.tvoid, K.tinfer, K.tname, K.tparams, K.tpend, K.terr])
}

// typeof_block with the block's value going where `want` is declared (a
// def's body, typeof_def): its last statement through typeof_want.
def typeof_block_want(st: TcSt, node: Block, want: Type, arm = false) -> TcRes {
    let last: Type = type_node({ k: K.tvoid });
    let mark = len(proved);
    let bstmts: [Node] = node.stmts;
    flow_match_subject(st, bstmts);
    bstmts.foreach((e, i) => {
        if len(proved) > 0 { flow_before(st, e) }
        let w: Type = type_node({ k: K.tnone });
        if (i == len(bstmts) - 1) { w = want; }
        let rr = arm ? typeof_arm(st, e, w) : typeof_want(st, e, w);
        st = rr.st;
        last = rr.typ;
        flow_after(st, e);
        st = check_let_pattern(st, bstmts, i);
    });
    flow_end(mark);
    facts.checked_set_type(st.cu, node, last);
    tc_res(last, check_match_arms(st, bstmts))
};

// ── record literals where a type is declared ─────────────────────────────

// The type of `node` going where `want` is declared: a record literal
// with a target (lit_target) is checked against it (typeof_lit); anything
// else is typeof_expr.
def typeof_want(st: TcSt, node: Node, want: Type) -> TcRes {
    let r = typeof_want_go(st, node, want);
    if node.k == K.rec && want.k == K.tunion && view_rank(want) {
        st.cu.inline_results[node.eid] = true
    }
    facts.checked_set_type(st.cu, node, unfold(r.typ));
    heap_context(st, node, r.typ, want);
    drop_result(node, r, want)
};

def drop_result(node: Node, r: TcRes, want: Type) -> TcRes {
    let st = r.st;
    if node.k == K.slice && drops_elems(r.typ, want) { return drop_elems(st, node, r.typ, want) }
    if let some(t) = drop_tail(st, node, r.typ, want) { return tc_res(t, st) }
    if node.eid != 0 && drops_inline(r.typ, want) { return drop_inline(st, node, r.typ, want) }
    if len(st.drops) > 0 { let _ = st.drops.remove(node.eid) }
    r
}

def mentions(n: Node, name: str) -> bool {
    if n.k == K.id { return (n as Leaf).v == name }
    let found = false;
    node_each_child(n, (child: Node) => { found = found || mentions(child, name) });
    found
}

def void_func(t: Type) -> bool {
    let f = unfold(t);
    f.k == K.tfunc && (f as TFunc).ret.k == K.tvoid
}

// A function literal going where `-> void` is wanted returns nothing, as if
// its last statement ended in `;`. One that calls itself may use the result.
def drop_tail(st: TcSt, node: Node, got: Type, want: Type) -> Type? {
    if node.k != K.func || got.k != K.tfunc { return none }
    let fn = node as Func;
    let ft = got as TFunc;
    let w = unfold(want);
    if fn.ret.k != K.tnone || !void_func(w) { return none }
    if ft.ret.k in [K.tvoid, K.tunk, K.tnone] || mentions(fn.body, "self") { return none }
    let t: Type = { ...ft, ret: type_node({ k: K.tvoid }) };
    if !tcompat(t, w) { return none }
    facts.checked_set_ret(st.cu, fn, (t as TFunc).ret);
    facts.checked_set_type(st.cu, fn, t);
    some(t)
}

// { let f = node; (a, b) => { f(a, b); } }: any other function whose result has
// nowhere to go. `node` keeps its type and lowering; lower_expr puts it in.
def drop_inline(st: TcSt, node: Node, got: Type, want: Type) -> TcRes {
    let ft = unfold(want) as TFunc;
    let line = node.line;
    let col = node.col;
    let name = "$drop" + facts.fresh_eid(st.cu) as str;
    let bind = let_of(st, name, node, got);
    let params = ft.args.map((t, i) => name + "a" + i as str);
    let args: [Node] = params.map(p => { eid: facts.fresh_eid(st.cu), k: K.id, v: p, line, col } as Node);
    let callee: Node = { eid: facts.fresh_eid(st.cu), k: K.id, v: name, line, col };
    let call: Node = { eid: facts.fresh_eid(st.cu), k: K.call, callee, args, names: [], order: [], line, col };
    let done: Node = { eid: facts.fresh_eid(st.cu), k: K.void, line, col };
    let body: Node = { eid: facts.fresh_eid(st.cu), k: K.block, stmts: [call, done], line, col };
    let fn: Func = { eid: facts.fresh_eid(st.cu), k: K.func, params, ptypes: ft.args[:], ret: { k: K.tnone }, body,
        defs: [], label: "", ppos: [], line, col, arrow: true, eff: ft.eff };
    st = typeof_expr(st, fn).st;
    st.drops[node.eid] = typed_block(st, [bind, fn], want) as Block;
    lower_site(st, node, st.lower[node.eid] ?? node);
    tc_res(want, st)
}

// An array of functions whose results have nowhere to go in a `[() -> void]`.
def drops_elems(got: Type, want: Type) -> bool {
    if got.k == K.tnone || !type_is_array(got) || unfold(want).k != K.tarr { return false }
    let g = arr_elem_of(got);
    let w = arr_elem_of(unfold(want));
    void_func(w) && !teq(g, w) && accepts(g, w)
}

// { let fs = node; fs.map(f => (a, b) => { f(a, b); }) }: only for a `node` that
// is copied here anyway. A shared array can't change its element type.
def drop_elems(st: TcSt, node: Node, got: Type, want: Type) -> TcRes {
    let line = node.line;
    let col = node.col;
    let ft = arr_elem_of(unfold(want)) as TFunc;
    let name = "$drop" + facts.fresh_eid(st.cu) as str;
    let item = name + "f";
    let node_id = (v: str) => { eid: facts.fresh_eid(st.cu), k: K.id, v, line, col } as Node;
    let arrow = (params: [str], ptypes: [Type], stmts: [Node], eff: long) => {
        let body: Node = { eid: facts.fresh_eid(st.cu), k: K.block, stmts, line, col };
        let fn: Func = { eid: facts.fresh_eid(st.cu), k: K.func, params, ptypes, ret: { k: K.tnone }, body, defs: [], label: "", ppos: [], line, col, arrow: true, eff };
        fn as Node
    };
    let bind = let_of(st, name, node, got);
    let params = ft.args.map((t, i) => name + "a" + i as str);
    let call: Node = { eid: facts.fresh_eid(st.cu), k: K.call, callee: node_id(item), args: params.map(node_id), names: [], order: [], line, col };
    let done: Node = { eid: facts.fresh_eid(st.cu), k: K.void, line, col };
    let each = arrow([item], [arr_elem_of(got)], [arrow(params, ft.args[:], [call, done], ft.eff)], 0);
    let map: Node = { eid: facts.fresh_eid(st.cu), k: K.dot, obj: node_id(name), key: "map", line, col, nline: line, ncol: col };
    let all: Node = { eid: facts.fresh_eid(st.cu), k: K.call, callee: map, args: [each], names: [], order: [], line, col };
    st = typeof_expr(st, all).st;
    st.drops[node.eid] = typed_block(st, [bind, all], want) as Block;
    lower_site(st, node, st.lower[node.eid] ?? node);
    tc_res(want, st)
}

def typeof_want_go(st: TcSt, node: Node, want: Type) -> TcRes {
    let nk: long = node.k;
    if nk == K.id && len(proved) > 0 {
        let declared = lookup(st.bindings, (node as Leaf).v).typ;
        if arm_want(want) && tcompat(declared, want) { flow_keep = node.eid }
    }
    if nk == K.kw_if && arm_want(want) { return typeof_if(st, node as If, want) }
    if nk == K.block && arm_want(want) { return typeof_block_want(st, node as Block, want, true) }
    if nk == K.id && unfold(want).k == K.tfunc {
        let name = (node as Leaf).v;
        if argbind.overloaded(name) { return overload_value(st, node, unfold(want), argbind.alternatives(name)) }
        let op = numeric_name(name);
        if op != "" {
            let ft = unfold(want) as TFunc;
            let t = ft.ret;
            if (t.k == K.tlong || t.k == K.tbigint || t.k == K.tfloat || t.k == K.tf32 || unsigned_word(t)) && nominal(t) == "" {
                let member = numeric_member(st, op, t);
                return overload_value(member.st, node, want, [member.name])
            }
            return overload_value(st, node, want, [])
        }
        let wf = unfold(want) as TFunc;
        if (wf.eff != 0) {
            let got = lookup(st.bindings, name);
            if (got.kind == "func" && got.typ.k == K.tfunc) {
                let gf = got.typ as TFunc;
                let ge = parser.promise_expand(gf.eff);
                let we = parser.promise_expand(wf.eff);
                if ((ge & we) != we && teq_list(gf.args, wf.args, 0) && (teq(gf.ret, wf.ret) || wf.ret.k == K.tvoid)) {
                    st = check_visible(st, got, name, node.line, node.col);
                    facts.checked_add_promise(st.cu, name, we, node.line, node.col);
                    let promised: Type = type_node({ k: K.tfunc, args: gf.args, ret: gf.ret, eff: ge | we });
                    if (tc_index) { tci_note(node, promised); };
                    facts.checked_set_type(st.cu, node, promised);
                    return tc_res(promised, st);
                };
            };
        };
    }
    if nk == K.call && is_some_call(node) && unfold(want).k == K.topt && len((node as Call).args) == 1 {
        let of = (unfold(want) as TOf).of;
        if void_func(of) {
            let r = typeof_want(st, (node as Call).args[0], of);
            return tc_res(type_node({ k: K.topt, of: r.typ }), r.st)
        }
    }
    if nk == K.map && unfold(want).k == K.tmap && void_func((unfold(want) as TMap).of) && !("..." in (node as RecLit).keys) {
        let of = (unfold(want) as TMap).of;
        for v in (node as RecLit).vals {
            let r = typeof_want(st, v, of);
            st = expect_value(r.st, r.typ, of, v, "map value", v.line, v.col)
        }
        return tc_res(map_type_of(of), st)
    }
    if (nk == K.func && unfold(want).k == K.tfunc) {
        // Use the bound parameter's callback signature even when this
        // literal occurs at a different source argument index.
        let target = unfold(want) as TFunc;
        let fn = node as Func;
        if (target.eff != 0) { fn.eff = fn.eff | target.eff; };
        typeof_closure_want(st, node, target.args)
    } else if (nk == K.rec && unfold(want).k == K.tpack) {
        typeof_packlit(st, node, unfold(want))
    } else if nk == K.setlit && unfold(want).k == K.tset {
        let sl = node as ArrLit;
        let et = (unfold(want) as TOf).of;
        for i in 0..len(sl.elems) {
            let r = typeof_want(st, sl.elems[i], et);
            st = expect_value(r.st, r.typ, et, sl.elems[i], "set element", sl.line, sl.col);
        };
        tc_res(want, st)
    } else if (nk == K.rec) {
        let rec_node = node as RecLit;
        let target = lit_target(rec_node, want);
        if (target.k != K.tnone) {
            typeof_lit(st, rec_node, target)
        } else if ("..." in rec_node.keys && unfold(want).k == K.trec && nominal(unfold(want)) == "") {
            let r = typeof_expr(st, node);
            let wu = unfold(want);
            let adopted = false;
            if (r.typ.k == K.trec) {
                let rfs = (r.typ as TRec).fields;
                let rkeys: [str] = [];
                foreach (rf in rfs) { rkeys += rf.name; };
                if (lit_fits(wu, rkeys)) {
                    let ok = true;
                    foreach (rf in rfs) {
                        let ft = trec_field_type(wu, rf.name);
                        if (!tcompat(rf.typ, ft) && !(field_opt(wu, rf.name) && opt_wraps(rf.typ, ft))) { ok = false; };
                    };
                    if (ok) { adopted = true; };
                };
            };
            if (adopted) { tc_res(want, r.st) } else { r }
        } else {
            typeof_expr(st, node)
        }
    } else if nk == K.array && unfold(want).k == K.tarr && (node as ArrLit).elems.some(flow_known) {
        // A narrowed variable among them is an element as declared.
        let elems = (node as ArrLit).elems;
        let et = arr_elem_of(unfold(want));
        elems.foreach((e, i) => {
            let r = typeof_want(st, e, et);
            st = expect_value(r.st, r.typ, et, e, "array element", e.line, e.col);
            elems[i] = arm_as(st, e, et)
        });
        tc_res(type_node({ k: K.tarr, of: et }), st)
    } else if (nk == K.array && lit_elems_take(node as ArrLit, want)) {
        // [{...}, ...] where [T] or [T; N] is declared and T holds record
        // literals: each element is created as T (arr_lit_adopts then
        // compares the length against a [T; N])
        let array = node as ArrLit;
        let elems: [Node] = array.elems;
        let et = lit_elem_want(want);
        elems.foreach((e, i) => {
            let r = typeof_want(st, e, et);
            st = r.st;
            let en: Node = e;
            if (en.k == K.array && lit_elem_want(et).k != K.tnone) {
                let inner = en as ArrLit;
                if (!arr_lit_adopts(r.typ, unfold(et), len(inner.elems))) {
                    st = expect_value(st, r.typ, et, en, "array element", en.line, en.col);
                };
            } else {
                st = expect_value(st, r.typ, et, en, "array element", en.line, en.col);
            };
        });
        tc_res(type_node({ k: K.tarr, of: et }), st)
    } else if (nk == K.call && is_some_call(node) && unfold(want).k == K.topt) {
        // some({...}) where T? is declared -- an optional argument passed
        // is one (rename.y) -- creates the literal as T
        let call = node as Call;
        let args: [Node] = call.args;
        let wo = unfold(want) as TOf;
        if len(args) == 1 && wo.of.k == K.tf32 && is_untyped_float_lit(args[0]) {
            let r = typeof_expr(st, args[0]);
            args[0] = arm_as(r.st, args[0], wo.of);
            return tc_res(want, r.st)
        }
        let target: Type = type_node({ k: K.tnone });
        if (len(args) == 1 && args[0].k == K.rec) { target = lit_target(args[0] as RecLit, wo.of); };
        if (target.k == K.tnone) { typeof_expr(st, node) } else {
            let r = typeof_lit(st, args[0] as RecLit, target);
            tc_res(type_node({ k: K.topt, of: r.typ }), r.st)
        }
    } else { typeof_expr(st, node) }
};

// Some element of the array literal is a literal that takes its type from the
// element type of want (lit_elem_want): a record literal under a record or
// union, an array literal under an array. Anything else (a variable, a call:
// `a += [x]` may append [x] wholesale) keeps its own type.
def lit_elems_take(node: ArrLit, want: Type) -> bool {
    let et = lit_elem_want(want);
    let hit = false;
    if (et.k != K.tnone) {
        let u = unfold(et);
        if is_num_kind(u) || void_func(u) { return true; };
        let arr = u.k == K.tarr || u.k == K.tarrfix;
        let elems: [Node] = node.elems;
        foreach (e in elems) {
            let en: Node = e;
            if (arr) { if (en.k == K.array) { hit = true; }; }
            else if (en.k == K.rec) { hit = true; };
        };
    };
    hit
};

// The element type T of a declared [T] / [T; N] when a literal element can
// take its type from T: a record or union (lit_target), or an array of
// those. tnone otherwise.
def lit_elem_want(want: Type) -> Type { lit_elem_want_go(want, 0) };

// (depth: a recursive alias such as `type Ids = [Ids]` never bottoms out)
def lit_elem_want_go(want: Type, depth: long) -> Type {
    let w = unfold(want);
    let et: Type = type_node({ k: K.tnone });
    if (w.k == K.tarr) { let a = w as TOf; et = a.of; }
    else if (w.k == K.tarrfix) { let a = w as TFix; et = a.of; };
    if (et.k != K.tnone) {
        let u = unfold(et);
        let uk: long = u.k;
        if (uk == K.trec || uk == K.tunion || is_value_record(u) || is_num_kind(u) || void_func(u)) { }
        else if ((uk == K.tarr || uk == K.tarrfix) && depth < 8 && lit_elem_want_go(u, depth + 1).k != K.tnone) { }
        else { et = type_node({ k: K.tnone }); };
    };
    et
};

def lit_target(node: RecLit, want: Type) -> Type {
    let keys: [str] = node.keys;
    let w = unfold(want);
    let wk: long = w.k;
    let found: Type = type_node({ k: K.tnone });
    if ("..." in keys) {
    } else if (wk == K.trec) {
        if (nominal(w) == "" && lit_fits(w, keys)) { found = want; }
    } else if (wk == K.tmap) {
        if (len(keys) == 0) { found = want; };
    } else if (wk == K.tunion) {
        let ps = union_parts(w);
        let exact: Type = type_node({ k: K.tnone });
        let nexact = 0;
        let fit: Type = type_node({ k: K.tnone });
        let nfit = 0;
        foreach (p in ps) {
            if (nominal(p) == "" && lit_fits(unfold(p), keys)) {
                fit = p;
                nfit++;
                if (same_names(unfold(p), keys)) { exact = p; nexact++; };
            };
        };
        if (nexact == 1) { found = exact; } else if (nexact == 0 && nfit == 1) { found = fit; };
    }
    found
};

// Record type t takes a literal with the field names keys: each is a
// field of t, and every field of t but an optional one is among them.
def lit_fits(t: Type, keys: [str]) -> bool {
    let tk: long = t.k;
    if (tk != K.trec) { false }
    else {
        let rec = t as TRec;
        let fs: [Field] = rec.fields;
        let ok = true;
        foreach (key in keys) { if (field_pos(fs, key, 0) < 0) { ok = false; }; };
        foreach (f in fs) { if (!f.opt && !(f.name in keys)) { ok = false; }; };
        ok
    }
};

// Field `key` of record type t is optional (`key?: T`).
def field_opt(t: Type, key: str) -> bool {
    let opt = false;
    if (t.k == K.trec) {
        let rec = t as TRec;
        let fs: [Field] = rec.fields;
        foreach (f in fs) { if (f.name == key && f.opt) { opt = true; }; };
    };
    opt
};

// A value of type vt given for an optional field of type ft (T?) is
// wrapped -- some(v) -- when it is a T and not already a T? (or none).
// native.y gen_reclit decides by it too.
def opt_wraps(vt: Type, ft: Type) -> bool {
    let fu = unfold(ft);
    if (fu.k != K.topt) { false }
    else {
        let fo = fu as TOf;
        !tcompat(vt, fu) && (tcompat(vt, fo.of) || (is_num_kind(vt) && is_num_kind(fo.of)))
    }
};

// Record type t has exactly the field names keys (a name written twice
// counts once).
def same_names(t: Type, keys: [str]) -> bool {
    let tk: long = t.k;
    if (tk != K.trec) { false }
    else {
        let rec = t as TRec;
        let fs: [Field] = rec.fields;
        let distinct: [str] = [];
        let ok = true;
        keys.foreach((e) => {
            let key: str = e;
            if (!(key in distinct)) { distinct += key; }
            if (field_pos(fs, key, 0) < 0) { ok = false; }
        });
        ok && len(distinct) == len(fs)
    }
};

// A record literal checked against the record type target (lit_target):
// each value against its field's type (typeof_want); an optional field's
// against T when it is a plain T (opt_wraps). Its type is target.
def typeof_lit(st: TcSt, node: RecLit, target: Type) -> TcRes {
    let tu = unfold(target);
    let keys: [str] = node.keys;
    let vals: [Node] = node.vals;
    keys.foreach((e, i) => {
        let key: str = e;
        let ft = trec_field_type(tu, key);
        let what = "record field '" + key + "'";
        if (field_opt(tu, key) && ft.k == K.topt) {
            let fo = ft as TOf;
            let r = typeof_want(st, vals[i], fo.of);
            st = expect_value(r.st, r.typ, opt_wraps(r.typ, ft) ? fo.of : ft, vals[i], what, node.line, node.col);
        } else {
            let r = typeof_want(st, vals[i], ft);
            st = expect_value(r.st, r.typ, ft, vals[i], what, node.line, node.col);
        };
    });
    tc_res(target, st)
};

def check_irq_def(st: TcSt, node: Decl, ret: Type) -> TcSt {
    let line = kernel_irq_line(disp(node.name));
    if (line < 0) {
        st
    } else {
        let f = node.v as Func;
        if (st.fdepth != 0) {
            st = fail(st, "an irq handler must be declared at the top level", node.line, node.col);
        };
        if (len(f.params) > 0) {
            st = fail(st, "an irq handler takes no parameters (it is called from the interrupt entry)", node.line, node.col);
        };
        // The result is the annotation or the body's inferred type.
        let rt = f.ret;
        if (rt.k == K.tnone) { rt = facts.checked_ret(st.cu, f); };
        if (rt.k != K.tvoid) {
            st = fail(st, "an irq handler returns void", node.line, node.col);
        };
        st
    }
};

def typeof_decl(st: TcSt, node: Decl) -> TcRes {
    if (node.kind == "def") {
        // named function: full check (signature + body)
        let r = typeof_def(st, node.name, node.v as Func, node.line, node.col, node.nline, node.ncol, false, true);
        // An `irq N def` is a def with a meaning the signature has to match
        // (target.y's KernelIrq): no parameters, void.  It is checked here,
        // where the checked return type is in hand, rather than in the
        // parser, so an omitted `-> void` whose body is void passes.
        let st2 = check_irq_def(r.st, node, r.typ);
        { typ: r.typ, st: st2 }
    } else if (node.kind == "native") {
        // ndef: the signature, and three rules of its own
        typeof_def(st, node.name, node.v as Func, node.line, node.col, node.nline, node.ncol, true)
    } else {
        // let/const. A literal def on the right names a function WITHOUT
        // going through typeof_expr (a bare func value is only legal bound).
        // Same for the `[v; n]` array literal (binds n frame slots).
        // A const binds as kind "const": const_check refuses to rebind it.
        let bk = "local";
        if (node.kind == "const") { bk = "const"; };
        if (node.v.k == K.func) {
            let fn = node.v as Func;
            let want_ft = unfold(node.typ);
            if (want_ft.k == K.tfunc) {
                let tf = want_ft as TFunc;
                for i in 0..len(fn.params) {
                    if (i < len(tf.args) && fn.ptypes[i].k == K.tnone) { fn.ptypes[i] = tf.args[i]; };
                };
                if (tf.eff != 0) { fn.eff = fn.eff | tf.eff; };
            };
            let fr = typeof_def(st, node.name, fn, node.line, node.col, node.nline, node.ncol, false, st.fdepth == 0);
            if node.typ.k != K.tnone {
                if !mentions(fn.body, node.name) && !mentions(fn.body, "self") {
                    if let some(t) = drop_tail(fr.st, fn, fr.typ, node.typ) { fr = tc_res(t, fr.st) }
                } else if drops_inline(fr.typ, node.typ) {
                    // Its calls to itself return nothing either.
                    fn.ret = type_node({ k: K.tvoid });
                    fr = typeof_def(fr.st, node.name, fn, node.line, node.col, node.nline, node.ncol, false, fr.st.fdepth == 0);
                }
            }
            st = fr.st;
            if (node.typ.k != K.tnone) {
                st = expect_type(st, fr.typ, node.typ, "let '" + disp(node.name) + "'", node.line, node.col);
                st = st_bind(st, node.name, node.typ, bk, node.nline, node.ncol);
                { typ: node.typ, st: st }
            } else {
                st = st_bind(st, node.name, fr.typ, "func", node.nline, node.ncol);
                { typ: fr.typ, st: st }
            }
        } else if (node.v.k == K.arrrep) {
            let r = typeof_expr(st, node.v);
            st = r.st;
            if (r.typ.k == K.tunk) {
                st = st_bind(st, node.name, t_unk(), bk, node.nline, node.ncol);
                { typ: t_unk(), st: st }
            } else {
                let at = r.typ;
                if (node.typ.k != K.tnone) {
                    let rep = node.v as ArrRep;
                    let target = lit_elem_want(node.typ);
                    let fits = node.typ.k == K.tarr;
                    if (node.typ.k == K.tarrfix) { let fixed = node.typ as TFix; fits = fixed.n == rep.n; };
                    if (is_num_kind(target) && fits) {
                        st = expect_value(st, arr_elem_of(r.typ), target, rep.v, "array element", rep.line, rep.col);
                    } else if (arr_lit_adopts(r.typ, node.typ, rep.n)) {
                    } else {
                        st = expect_type(st, r.typ, node.typ, "let '" + disp(node.name) + "'", node.line, node.col);
                    };
                    at = node.typ;
                }
                st = st_bind(st, node.name, at, bk, node.nline, node.ncol);
                { typ: at, st: st }
            }
        } else {
            let r = typeof_want(st, node.v, node.typ);
            st = r.st;
            let t = r.typ;
            let vk = node.v.k;
            if (node.typ.k == K.tnone && t.k == K.tptr) {
                let pt = t as TPtr;
                if (pt.to.k == K.tunk) {
                    st = fail(st, "ptr_from does not say which pointer type it makes; write it: let " + disp(node.name) + ": *T = ptr_from(n)", node.line, node.col);
                };
            };
            if (node.typ.k != K.tnone) {
                if (!is_value_type(node.typ)) {
                    st = fail(st, "annotation '" + tstr(node.typ) + "' is not a native value type", node.line, node.col);
                } else if (vk == K.array) {
                    let lit = node.v as ArrLit;
                    if (arr_lit_adopts(r.typ, node.typ, len(lit.elems))) { } else {
                        st = expect_type(st, r.typ, node.typ, "let '" + disp(node.name) + "'", node.line, node.col);
                    };
                    t = node.typ;
                } else if (vk == K.setlit) {
                    let sl = node.v as ArrLit;
                    if (len(sl.elems) == 0 && unfold(node.typ).k == K.tset) {
                        t = node.typ;
                    } else {
                        st = expect_value(st, r.typ, node.typ, node.v, "let '" + disp(node.name) + "'", node.line, node.col);
                        t = node.typ;
                    };
                } else if (vk == K.rec) {
                    let rec = node.v as RecLit;
                    if (len(rec.keys) == 0 && unfold(node.typ).k == K.tmap) {
                        t = node.typ;
                    } else {
                        st = expect_value(st, r.typ, node.typ, node.v, "let '" + disp(node.name) + "'", node.line, node.col);
                        t = node.typ;
                    };
                } else {
                    st = expect_value(st, r.typ, node.typ, node.v, "let '" + disp(node.name) + "'", node.line, node.col);
                    t = node.typ;
                };
            }
            // NOTE: tnone/tname (unannotated initializer shapes) unify
            // quietly (tcompat law) — the missing annotation errors once at
            // its own site, not again at every enclosing let.
            if (t.k == K.tnone) {
                t = t_unk();
            } else if (t.k == K.tname) {
                t = t_unk();
            } else if (t.k == K.tvoid) {
                st = fail(st, "cannot bind a void value to '" + disp(node.name) + "'", node.line, node.col);
                t = t_unk();
            } else if (!is_value_type(t)) {
                st = fail(st, "'" + tstr(t) + "' cannot be bound to a variable", node.line, node.col);
                t = t_unk();
            } else if (has_free(t)) {
                st = fail(st, (node.name[0] == '$' ? "the type of this value" : "the type of '" + disp(node.name) + "'") + " is not fully known (annotate it)", node.line, node.col);
            }
            if tc_index && t.k == K.tmmio && node.v.k == K.call {
                let c = node.v as Call;
                if c.callee.k == K.id && (c.callee as Leaf).v == "mmio" && c.args.length == 2 {
                    let value = mmio_fixed(c.args[1]);
                    if value != none { tci_bases[node.nline * 65536 + node.ncol] = value! }
                }
            }
            if (bk == "const" && t.k == K.tlong) {
                let v = integer_constant(node.v);
                if (v != none) { tc_constants[node.name] = v!; };
            };
            st = st_bind(st, node.name, t, bk, node.nline, node.ncol);
            { typ: t, st: st }
        }
    }
};

// Unhandled errors belong to the current function, including closures.
// Flatten error unions and retain the first occurrence of each member.
def add_error_type(errors: [Type], t: Type) -> void {
    if t.k == K.tunion {
        for member in union_parts(t) { self(errors, member); }
    } else if !errors.some(prev => teq(prev, t)) {
        errors += t;
    }
}

def result_record(st: TcSt, value: Node, key: str, payload: Type) -> Node {
    let member: Type = { k: K.trec, fields: [{ name: key, typ: payload, opt: false }] };
    typed(st, { eid: facts.fresh_eid(st.cu), k: K.rec, keys: [key], vals: [value], line: value.line, col: value.col }, member)
}

def success_expr(st: TcSt, value: Node, result: Type) -> Node {
    let ok = try_parts(result).ok;
    if ok.k != K.tvoid {
        let n = result_record(st, value, "value", ok);
        if view_rank(result) { st.cu.inline_results[n.eid] = true }
        return n
    }
    let unit = typed(st, { eid: facts.fresh_eid(st.cu), k: K.rec, keys: [], vals: [], line: value.line, col: value.col }, void_ok());
    if value.k == K.void { return unit }
    typed_block(st, [value, unit], void_ok())
}

def wrap_result_returns(st: TcSt, n: Node, result: Type) -> void {
    if n.k == K.func { return; }
    if n.k == K.ret {
        let r = n as Wrap;
        if r.e.k == K.un && (r.e as Un).op == "fail" {
            // The failure was lowered before the inferred success type
            // was known. It must use the same ABI as the success path.
            if view_rank(result) {
                if let some(site) = st.lower[n.eid] { st.cu.inline_results[(site as Wrap).e.eid] = true }
            }
        } else if facts.checked_type(st.cu, n).k != K.tunk {
            lower_site(st, n, { ...r, e: success_expr(st, r.e, result) });
        }
        return;
    }
    node_each_child(n, child => wrap_result_returns(st, child, result))
}

def result_tail(st: TcSt, body: Block, ok: Type, result: Type) -> void {
    let last = len(body.stmts) - 1;
    if last >= 0 && body.stmts[last].k == K.ret { return; }
    // Leave the input tree intact: JSON probing and recursive inference
    // may type-check this same body again before committing lowerings.
    let stmts = body.stmts[:];
    if ok.k == K.tvoid {
        let empty: Node = { eid: facts.fresh_eid(st.cu), k: K.void, line: body.line, col: body.col };
        stmts += success_expr(st, empty, result);
    } else if last >= 0 {
        stmts[last] = success_expr(st, stmts[last], result);
    }
    lower_site(st, body, { ...body, stmts });
    facts.checked_set_type(st.cu, body, result);
}

// A `return` in a def whose return type is still being inferred: its type
// and position go into the marker typeof_def put in st.ret (`rl`, a record
// shared by reference), to be checked once the body's type is known.
def ret_note(rl: TInfer, typ: Type, ret: Wrap) -> void {
    let value: long? = none;
    if (typ.k == K.tlong) { value = integer_constant(ret.e); };
    rl.rets += { typ: typ, line: ret.line, col: ret.col, value: value };
};

def return_fits(note: RetNote, want: Type) -> bool {
    tcompat(note.typ, want) || (note.value != none && integer_fits(note.value!, want))
};

def ret_inferred_hint(rt: Type) -> str {
    if (rt.k == K.tvoid) {
        "; write '-> void' on the def to return nothing)"
    } else {
        ")"
    }
};

// `line`/`col` are the KEYWORD's, for the diagnostics inside; `nline`/`ncol` are
// the NAME's, and are what st_bind records. They differ by however much
// whitespace `let`/`def` was followed by.
def typeof_def(st: TcSt, name: str, func: Func, line: long, col: long, nline: long, ncol: long, isnat: bool, hoisted = false) -> TcRes {
    // `isnat` is a `ndef`: the signature is checked exactly as a def's
    // is, but there is no body -- the return type must be written, the label
    // must be a `y_` one, and the declaration must be at the top level.
    if (len(func.params) != len(func.ptypes)) {
        st = fail(st, "internal: params/ptypes length mismatch", line, col);
        tc_res(t_unk(), st)
    } else {
        let args: [Type] = [];
        let fparams: [str] = func.params;
        let fptypes: [Type] = func.ptypes;
        // Each parameter NAME's own position, when the parser recorded it. Empty
        // for a hand-built Func, and then the binding falls back to the def's own
        // position -- which is the imprecision, not a silent wrong answer, because
        // the name is still bound and every use still resolves.
        let fpos: [long] = func.ppos;
        let i = 0;
        let ok = true;
        while (i < len(fparams)) {
            let pt: Type = fptypes[i];
            if (pt.k == K.tnone) {
                // No value of unknown type: a parameter says its type.
                st = fail(st, "parameter '" + disp(fparams[i]) + "' has no type (annotate it)", line, col);
                pt = t_unk();
            } else if pt.k == K.twork {
                if i != 0 || st.fdepth != 0 || (func.eff & parser.promise_bit("compute")) == 0 {
                    st = fail(st, "WorkItem must be the first parameter of a top-level compute kernel", line, col);
                }
            } else if (!is_value_type(pt) && pt.k != K.tfunc) {
                st = fail(st, "parameter '" + disp(fparams[i]) + "' has unpassable type " + tstr(pt) + " (a void value has no representation, and a type pattern cannot be passed by value)", line, col);
                ok = false;
            }
            args += pt;
            i++;
        };
        let ret: Type = func.ret;
        if (isnat) {
            // A native's body holds no code, so the return type has nothing to
            // be inferred from and has to be written. A body that is NOT empty
            // means the parser planted errors in it, which say better than this
            // would -- so wait for them rather than piling on.
            let nbody = func.body as Block;
            if (ret.k == K.tnone && len(nbody.stmts) == 0) {
                st = fail(st, "ndef '" + disp(name) + "' needs a return type (there is no body to infer it from)", line, col);
                ret = t_unk();
            };
            if (!func.label.starts_with("y_")) {
                st = fail(st, "ndef label '" + disp(func.label) + "' must start with 'y_' (generated code calls it by that prefix)", line, col);
            } else if func.label.starts_with("y_ffi_") || func.label.starts_with("y_os_ffi_") {
                st = fail(st, "ndef cannot name a compiler-generated FFI adapter", line, col)
            };
            if (st.fdepth > 0) {
                st = fail(st, "ndef '" + disp(name) + "' must be at the top level (an assembly label has no place inside a function)", line, col);
            };
        };
        let ret_inferred = false;
        // An inferred def's `return`s are checked once its type is known:
        // while the body is checked, st.ret is a marker that notes each one
        // (ret_note) in `rets`.
        let rets: [RetNote] = [];
        let failures: [Type] = [];
        let body_ret: Type = ret;
        if (ret.k == K.tnone) {
            // The return type comes from the body's tail value once the
            // body has been checked; a call before then (the def calling
            // itself) needs it annotated (t_pend).
            ret_inferred = true;
            ret = t_pend_self();
            body_ret = type_node({ k: K.tinfer, rets, failures });
        }
        let ft: Type = type_node({ k: K.tfunc, args: args, ret: ret, eff: func.eff });
        // bind early so recursion via `self`/name works
        st = st_bind(st, name, ft, "func", nline, ncol);
        // check the body one level deeper. Outer locals/params stay in the
        // flat map (one shape per name), so a nested def reading one is a
        // capture — legal, and closure-converted by the emitter.
        let saved_self = st.self;
        let saved_ret = st.ret;
        let saved_depth = st.fdepth;
        st = st_fdepth(st, saved_depth + 1);
        fparams.foreach((e, j) => {
            let pl = nline;
            let pc = ncol;
            if (j < len(fpos) && fpos[j] > 0) {
                pl = fpos[j] / 65536;
                pc = fpos[j] % 65536;
            };
            st = st_bind(st, e, args[j], "param", pl, pc);
            if (tc_index) { tci_note_key(pl * 65536 + pc, args[j]); };
        });
        st = st_self(st, ft);
        st = st_ret(st, body_ret);
        let nerr = len(st.errors);
        let body = func.body as Block;
        // A def's name is in scope before the tests around it have run.
        let previous_floor = flow_floor;
        let previous_late = flow_late;
        if hoisted { flow_floor = len(proved) }
        flow_late = len(proved);
        let outer_work = tc_work;
        tc_work = len(args) && args[0].k == K.twork ? fparams[0] : "";
        let b = typeof_block_want(st, body, body_ret);
        tc_work = outer_work;
        st = b.st;
        if (ret_inferred) {
            // INFERENCE: the def's return type is the body's tail value.
            // Unannotated sub-shapes (tnone) stay poison; tunk stays tunk.
            let br = b.typ;
            if (br.k == K.tnone) {
                br = t_unk();
            }
            // A trailing value of unknown type -- typically a self call,
            // whose type is the one being inferred -- leaves the type to the
            // first `return` that knows its own.
            let rsrc = "the end of the body";
            let ri = 0;
            while (ri < len(rets)) {
                let rt = rets[ri].typ;
                if (br.k == K.tunk && rt.k != K.tunk && rt.k != K.tnone) {
                    br = rt;
                    rsrc = "the first 'return'";
                }
                ri++;
            };
            // Every `return` must conform to it, as to a written type.
            ri = 0;
            while (ri < len(rets)) {
                let rn = rets[ri];
                if (!return_fits(rn, br)) {
                    st = fail(st, "'return': expected " + tstr(br) + ", got " + tstr(rn.typ) + " (the return type is inferred from " + rsrc + ret_inferred_hint(rn.typ), rn.line, rn.col);
                }
                ri++;
            };
            let pend = ret as TPend;
            if len(failures) && (pend.used || br.k == K.tunk || has_free(br)) {
                st = fail(st, "cannot infer both Result types for '" + disp(name) + "'; annotate the return type", line, col);
                br = t_unk();
            } else if ((has_free(br) || (pend.used && br.k == K.tunk)) && len(st.errors) == nerr) {
                st = fail(st, "the return type of '" + disp(name) + "' is not fully known (annotate it)", line, col);
                br = t_unk();
            } else if (pend.used && br.k != K.tunk) {
                // The body calls the def itself, so it was checked with
                // that call's type unknown: check it again, the call now
                // typed br, its `return`s and tail as before (the first
                // pass's errors go; this one reports them).
                let kept: [Diag] = st.errors;
                st = st_errors(st, kept[0:nerr]);
                let ft2: Type = type_node({ k: K.tfunc, args: args, ret: br, eff: func.eff });
                st = st_bind(st, name, ft2, "func", nline, ncol);
                st = st_self(st, ft2);
                let rets2: [RetNote] = [];
                st = st_ret(st, type_node({ k: K.tinfer, rets: rets2, failures: [] }));
                let b2 = typeof_block_want(st, body, br);
                st = b2.st;
                st = expect_type(st, b2.typ, br, "'" + disp(name) + "' body", line, col);
                rets2.foreach((rn2) => {
                    if (!return_fits(rn2, br)) {
                        st = fail(st, "'return': expected " + tstr(br) + ", got " + tstr(rn2.typ) + " (the return type is inferred from " + rsrc + ret_inferred_hint(rn2.typ), rn2.line, rn2.col);
                    }
                });
            }
            if len(failures) && br.k != K.tunk {
                let err = len(failures) == 1 ? failures[0] : type_node({ k: K.tunion, ts: failures });
                if !is_value_type(err) || err.k == K.tvoid {
                    st = fail(st, "cannot infer the Result error type; annotate the return type", line, col);
                }
                if br.k == K.tunion && try_parts(br).err.k != K.tnone {
                    st = fail(st, "ambiguous nested Result; use 'try' or declare the return type", line, col);
                }
                let result = result_type(br, err);
                wrap_result_returns(st, body, result);
                result_tail(st, body, br, result);
                br = result;
            }
            ft = type_node({ k: K.tfunc, args: args, ret: br, eff: func.eff });
            st = st_bind(st, name, ft, "func", nline, ncol);
            if (br.k != K.tunk) {
                facts.checked_set_ret(st.cu, func, br);
            }
        }
        if (isnat) {
            // nothing to check: there is no body, only the header's errors
        } else if (!(ret_inferred)) {
            // `-> void` discards the body's tail value (no value returns)
            let rtk: long = ret.k;
            if rtk != K.tvoid {
                let parts = try_parts(ret);
                if parts.err.k != K.tnone && !tcompat(b.typ, ret) && converts(b.typ, parts.ok, arm_tail(body)) {
                    result_tail(st, body, parts.ok, ret);
                } else {
                    st = expect_value(st, b.typ, ret, body, "'" + disp(name) + "' body", line, col);
                }
            }
        }
        flow_floor = previous_floor;
        flow_late = previous_late;
        st = st_fdepth(st, saved_depth);
        st = st_self(st, saved_self);
        st = st_ret(st, saved_ret);
        if (ok) {
            facts.checked_set_type(st.cu, func, ft);
            tc_res(ft, st)
        } else {
            // poison the binding so follow-on errors don't cascade weirdly
            st = st_bind(st, name, t_unk(), "func", nline, ncol);
            tc_res(t_unk(), st)
        }
    }
};

def st_fdepth(st: TcSt, d: long) -> TcSt { {...st, fdepth: d} };

// ── entry point ──────────────────────────────────────────────────────────

let tc_final: [Binding] = [];
let tc_none: Type = { k: K.tnone };

// Compiler role: check a renamed program against the imported units' symbols
// and return every static diagnostic. Lower resolved calls in place.
//
// Implementation note: pass 1 binds top-level signatures (mutual recursion),
// pass 2 checks statements and leaves the final flat binding table behind for
// bind_type/expr_type.
// Inference may propose several specializations for a call. Only a
// selected instance requires a well-typed body. Follow the final, lowered
// references transitively, including recursive and higher-order calls.
type Candidate = { decl: Node, errors: [Diag], used: bool }
def retain_candidates(n: Node, candidates: {str => Candidate}) -> void {
    if n.k == K.id {
        if let some(c) = candidates[(n as Leaf).v] {
            if !c.used { c.used = true; self(c.decl, candidates) }
        }
        return
    }
    node_each_child(n, (child: Node) => retain_candidates(child, candidates))
}

def check_program(ast: Block, ext: [Sym]) -> [Diag] {
    let numbered = facts.assign_eids(ast);
    check_unit(numbered.ast, ext, numbered.max_eid).errors
}

// The JSON inference pass and editor always check the numbered tree afresh.
type CheckStep = (TcSt, Decl) -> TcSt;
type CheckedResult = { errors: [Diag], checked: CheckedUnit };

def check_definition(st: TcSt, d: Decl) -> TcSt { typeof_expr(st, d).st }

def check_unit(ast: Block, ext: [Sym], max_eid: long) -> CheckedResult {
    check_with(ast, ext, max_eid, check_definition)
}

def check_with(ast: Block, ext: [Sym], max_eid: long, step: CheckStep, probe?: JsonSites, indexed?: CheckedUnit) -> CheckedResult {
    let cu = indexed ?? facts.checked_empty();
    facts.checked_ensure(cu, max_eid);
    let json: JsonSites = probe ?? { value: { k: K.tnone }, sites: {}, shapes: [], direct: false };
    let errors = check_tree(ast, ext, cu, json, step, false);
    { errors, checked: cu }
}

def check_tree(ast: Block, ext: [Sym], cu: CheckedUnit, json: JsonSites, step: CheckStep, infer_only: bool) -> [Diag] {
    builtin_decls = [];
    numeric_imports = {};
    if tc_index { tci_reset() }
    tc_ixn = 0;
    let constants: {str => long} = {};
    tc_constants = constants;
    tc_esc = [];
    tc_methods = [];
    tc_properties = {};
    tc_ctors = [];
    tc_operators = [];
    method_sites = {};
    cond_sources = {};
    proved = [];
    flow_floor = 0;
    flow_late = 0;
    flow_alias = {};
    flow_ast = ast;
    flow_ready = false;
    if len(cu.store.cold) {
        flow_writes = {};
        for s in ast.stmts { facts.open_stmt(cu, s); flow_collect(s, 1) }
        flow_ready = true
    }
    let method_errors: [Diag] = [];
    foreach (x in ext) {
        register_method(x.name, x.typ, 0, 0, method_errors);
        register_ctor(x.name, x.typ, 0, 0, method_errors);
    };
    // pass 1: collect top-level def signatures (allows mutual recursion).
    let defs: [Field] = [];
    if (len(tc_converters) > 0) { tc_converters = []; };
    let has_registrations = false;
    let pstmts: [Node] = ast.stmts;
    pstmts.foreach((e) => {
        let s: Node = e;
        if (s.k == K.convdef) { has_registrations = true; };
        // NOTE: nested ifs, not `&&` (house style — the `s.v.k` read is
        // only reached once `s` is known to be a decl; `&&` would
        // short-circuit to the same place).
        if (s.k == K.decl) {
            let decl = s as Decl;
            if (decl.kind == "def") {
                let func = decl.v as Func;
                let sig = def_sig(decl.name, func);
                defs += sig;
                register_method(decl.name, sig.typ, decl.nline, decl.ncol, method_errors);
                register_ctor(decl.name, sig.typ, decl.nline, decl.ncol, method_errors);
            } else if (decl.v.k == K.func) {
                // top-level let f = def... : also hoisted for mutual recursion
                let func = decl.v as Func;
                defs += def_sig(decl.name, func);
            }
        }
    });
    // pass 2: check everything in order (depth 0 = top level)
    let st: TcSt = { cu, json, kernels: [], rasters: [], statement: 0, lower: {}, drops: {}, bindings: [], errors: [], ret: type_node({ k: K.tnone }), self: type_node({ k: K.tnone }), fdepth: 0, loops: 0, loop_fd: -1 };
    // top-level defs are visible at top level
    let print_type: Type = type_node({ k: K.tfunc, args: [type_node({ k: K.tlong })], ret: type_node({ k: K.tvoid }), eff: 0 });
    // The intrinsics and the externs below have no position: the first two are the
    // language's own, the rest are names the program links against from another
    // unit. -1 is the honest answer and no consumer may read it as line 1.
    for name in ["print", "println", "eprint", "eprintln"] {
        st = st_bind(st, name, print_type, "intrinsic", -1, -1);
    }
    st = st_bind(st, "syscall", type_node({ k: K.tlong }), "intrinsic", 0 - 1, 0 - 1);
    // (name: str, args...) -> long. The binding exists only so `os_call` reads
    // as defined when it appears as a value; typeof_call matches it by name and
    // checks the arity and the argument types itself (os_call takes a varying
    // number of arguments, so there is no single function type to bind).
    st = st_bind(st, "os_call", type_node({ k: K.tlong }), "intrinsic", 0 - 1, 0 - 1);
    // Every intrinsic is matched BY NAME in typeof_call (print, len, some,
    // ... syscall), so these two bindings are never consulted by a call; they
    // exist only so `print`/`syscall` read as defined when they appear as
    // values (e.g. `let p = print;`).
    ext.foreach((xe) => {
        // a package's global (its cell label, native.y arch_global_label)
        // is read-only to its importers
        let xk = "func";
        if (xe.label.starts_with("yg_")) { xk = "const"; }
        st = st_bind(st, xe.name, xe.typ, xk, 0 - 1, 0 - 1);
        if xe.name.starts_with("math.") && xe.label.starts_with("y_num_") {
            let op = xe.name[5:];
            if numeric_arity(op) != 0 && xe.label == "y_num_" + op { numeric_imports[xe.name] = op }
        }
        let pos = index_of(xe.name, CONVERTER_PREFIX);
        if (pos >= 0) { converter_import(xe, pos); };
    });
    defs.foreach((e) => {
        st = st_bind(st, e.name, e.typ, "func", 0 - 1, 0 - 1);
    });
    for sig in defs {
        if !argbind.overloaded(sig.name) { continue }
        let group = argbind.alternatives(sig.name);
        for i in 1..len(group) {
            let ft = lookup(st.bindings, group[i]).typ;
            if ft.k != K.tfunc { continue }
            for j in 0..i {
                let other = lookup(st.bindings, group[j]).typ;
                if other.k == K.tfunc && teq_list((ft as TFunc).args, (other as TFunc).args, 0) {
                    for n in pstmts {
                        if n.k == K.decl && (n as Decl).name == sig.name {
                            st = fail(st, "overloads of '" + disp(sig.name) + "' need distinct parameter types", n.line, n.col);
                            break
                        }
                    }
                }
            }
        }
    }
    if (has_registrations) {
        let kept: [Node] = [];
        foreach (s in pstmts) {
            if (s.k == K.convdef) { st = converter_register(st, s as Narrow, pstmts); }
            else { kept += s; };
        };
        // The JSON pre-pass may return this same tree for the real check.
        if infer_only { ast = { ...ast, stmts: kept }; }
        else { ast.stmts = kept; };
    };
    if (len(tc_converters) > 1) { st = converter_conflicts(st); };
    st.errors += method_errors;
    let candidates: {str => Candidate} = {};
    for i in 0..len(ast.stmts) {
        let stmt = ast.stmts[i];
        st.statement = stmt.eid;
        facts.open_stmt(cu, stmt);
        let trial = stmt.k == K.decl && (stmt as Decl).name.contains("$candidate");
        let saved = st.errors;
        if trial { st = st_errors(st, []) }
        if !trial && stmt.k == K.decl && (stmt as Decl).kind == "def" && !len(st.errors) {
            st = step(st, stmt as Decl)
        } else { st = typeof_expr(st, stmt).st }
        // No later statement can make a structural codec unnecessary.
        if json.direct && len(json.shapes) { return st.errors }
        st = check_let_pattern(st, ast.stmts, i);
        if (len(st.lower) > 0) {
            if !infer_only { ast.stmts[i] = lower_expr(st, stmt); };
            st.lower = {};
        };
        if stmt.k == K.decl && (stmt as Decl).v.k == K.func {
            facts.save_body(cu, (ast.stmts[i] as Decl).v as Func)
        }
        if trial {
            candidates[(stmt as Decl).name] = { decl: ast.stmts[i], errors: st.errors, used: false };
            st = st_errors(st, saved)
        }
    };
    if len(candidates) > 0 && !infer_only {
        for stmt in ast.stmts {
            facts.open_stmt(cu, stmt);
            if stmt.k != K.decl || !((stmt as Decl).name in candidates) { retain_candidates(stmt, candidates) }
        }
        let kept: [Node] = [];
        for stmt in ast.stmts {
            if stmt.k == K.decl {
                if let some(c) = candidates[(stmt as Decl).name] {
                    if !c.used { continue }
                    st.errors += c.errors
                }
            }
            kept += stmt
        }
        ast.stmts = kept
    }
    if len(st.rasters) && !infer_only && !len(st.errors) {
        st = check_rasters(st, ast);
    }
    if len(st.kernels) && !infer_only && !len(st.errors) {
        st = check_host_kernels(st, ast);
    }
    if cu.saw_view_cases && !infer_only && !len(st.errors) {
        let names: {str => long} = {};
        for s in ast.stmts { facts.open_stmt(cu, s); check_view_cases(st, s, names, 0, false) }
    }
    tc_final = st.bindings;
    for b in st.bindings { if b.name != "" { cu.fn_types[b.name] = b.typ } }
    st.errors
};

def finish_tree() -> void {
    flow_ast = { eid: 0, k: K.void, line: 0, col: 0 };
    cond_sources = {};
    builtin_decls = [];
    tc_final = []
}

def bind_at(name: str) -> long {
    let at = -1;
    if (tc_ixn > 0) {
        at = parser.nameix_get(tc_ix, name);
    } else {
        let i = len(tc_final) - 1;
        while (i >= 0) {
            if (tc_final[i].name == name) { at = i; i = -1; };
            i = i - 1;
        };
    };
    at
};

def bind_type(name: str) -> Type {
    let i = bind_at(name);
    if (i < 0) { tc_none } else { tc_final[i].typ }
};

def bind_kind(name: str) -> str {
    let i = bind_at(name);
    if (i < 0) { "" } else { tc_final[i].kind }
};

def def_sig(name: str, func: Func) -> Field {
    // Signature for the pre-pass. Missing annotations are poison (tunk);
    // pass 2 (typeof_def) reports each exactly once.
    let args: [Type] = [];
    let fpt: [Type] = func.ptypes;
    for i in 0..len(func.params) {
        let pt: Type = fpt[i];
        if (pt.k == K.tnone) { pt = t_unk(); };
        args += pt;
    };
    let ret: Type = func.ret;
    if (ret.k == K.tnone) { ret = t_pend(); };
    { name: name, opt: false, typ: type_node({ k: K.tfunc, args: args, ret: ret, eff: func.eff }) }
};

export { note_generic, generic_text, case_list, enum_name, enum_named, of_enum, case_name, case_needs, bare_case, enum_case, case_default, is_unit, is_unit_lit, is_case_lit, builtin_definitions, cond_source, is_num_kind, nominal, fresh_shape, read_view, binary_result, type_numeric_result, numeric_arity, tcompat, accepts, ptr_math_kind, bind_type, bind_kind,
    is_value_record, inline_value,
    pointee_value, int_width, unsigned_word, pack_of, pack_size, pack_offset, pack_ftype, mmio_align, mmio_base_at,
    pack_value_type, pack_scalar_size, pack_field_size, pack_bad, check_program, escaped, in_compares, filter_result,
    os_call_names, tstr, teq, leaf_of, field_pos, field_merge, narrow_type, pat_subject, union_member,
    unfold, members, union_parts, void_ok, is_void_ok, is_readonly, try_parts, view_rank, result_type, pat_members, lit_target, lit_elems_take, field_opt, opt_wraps, t_mutex,
    t_sem, tcanon, tcanon_shared, tsig, str_sorted, rec_names, type_names, member_fields,
    member_field_type, is_prim_type, is_boxable_type, box_field_name, str_method, fmt_spec, fmt_kind,
    finish_tree, expr_type, type_index_on, type_index_off, check_unit, check_with, typeof_expr, lookup, st_bind, tc_constants, has_free,
    output_alloc, alloc_conversion, Sym, method_unit_set, note_identity, type_identity, identity_of, DeclaredType, method_at,
    method_choices, ComputedProperty, property_of, Diag, FmtSpec, JsonSites, StrMethod, TcSt, arr_elem_of, arr_plus_kind,
    converter_exports, disp, err_at, json_infer, sm_mk, t_unk, teq_fields, teq_list, teq_ordered,
    type_node, typeof_block, typeof_call, typeof_conversion, typeof_decl, typeof_matchend, typeof_narrow,
    typeof_rectest, typeof_sliceassign, typeof_special_node, num_is_f32, is_untyped_float_lit, numeric_operands, TcRes };
