// Per-unit queries for an edit. Only compiler-owned facts go on disk, never
// a syntax tree, expression ID, binding index or process-local label ID.
import pkg from "./pkg.y";
import argbind from "./arguments.y";
import fnkeys from "./function_keys.y";
import fnfacts from "./function_facts.y";
import fnir from "./function_ir.y";

// Each pass retains query trees, fingerprints and serialized rows until
// publication. Bound this optional work by the expanded tree, not by the
// entry file's size (a small entry can import a very large program).
const FN_CACHE_MAX_NODES = 131072;
type FnBuild = { slot: str, cid: str, name: str, plan: bool };
type ReuseCount = { hits: long, total: long };
type ShapeDigest = { typ: Type, hash: PkHash };
type FnTree = { hash: PkHash, nodes: [Node], names: [str], nested: bool, captured: bool };
type FunctionCache = {
    path: str, header: str, report: str, old: {str => str}, rows: {str => str},
    symbols: {str => str}, spelling: {str => str}, local: {str => bool},
    leaf_types: {str => Type}, fingerprints: {str => str}, shapes: {str => ShapeDigest},
    typed: {long => FnTree}, epoch: long, slots: long,
    ir: ReuseCount, types: ReuseCount, escape: ReuseCount, life: ReuseCount
};

// The existing unit and image keys include the entire expanded source. Here
// only code-generation policy is shared; each query adds its own actual inputs.
def function_cache(opts: FnBuild, policy: [str]) -> FunctionCache {
    let fields: [str] = ["ycc-functions 1\n"];
    pack_put(fields, opts.cid);
    pack_put(fields, opts.name);
    pack_strs(fields, policy);
    let header = join(fields, "");
    let path = opts.slot + ".yf";
    let old: {str => str} = {};
    if let { value: text } = fs.read_text(path) {
        let cur = { s: text, p: len(header) };
        if text.starts_with(header) && obj_list(cur, len(text), 2) &&
            text[cur.p:] == input_digest(some(text[:cur.p])) {
            cur.p = len(header);
            for i in 0..pack_num(cur) {
                let key = pack_get(cur);
                old[key] = pack_get(cur)
            }
        }
    }
    let report = opts.plan ? opts.name : "";
    let cache: FunctionCache = { path, header, report, old, rows: {}, symbols: {}, spelling: {}, local: {},
        leaf_types: {}, fingerprints: {}, shapes: {}, typed: {}, epoch: 0, slots: 0,
        ir: { hits: 0, total: 0 }, types: { hits: 0, total: 0 },
        escape: { hits: 0, total: 0 }, life: { hits: 0, total: 0 } };
    cache
}

def fn_publish(c: FunctionCache) -> void {
    if c.report != "" && (c.ir.total || c.types.total || c.escape.total || c.life.total) {
        let counts: [str] = [];
        for n in [c.ir, c.types, c.escape, c.life] { counts += n.hits as str + "/" + n.total as str }
        eprintln("plan ", c.report, " functions ir ", counts[0], " types ", counts[1], " escape ", counts[2], " lifetime ", counts[3])
    }
    if !len(c.rows) && !len(c.old) { return }
    let fields: [str] = [c.header];
    pack_put(fields, len(c.rows) as str);
    for key, row in c.rows { pack_put(fields, key); pack_put(fields, row) }
    let body = join(fields, "");
    pkg.pk_publish(c.path, body + input_digest(some(body)));
}

// A read also carries this result into the next snapshot. Drop obsolete
// queries, including deleted definitions, at successful publication.
def fn_query(c: FunctionCache, key: str, counts: ReuseCount) -> str? {
    counts.total++;
    if let some(row) = c.old[key] {
        c.rows[key] = row;
        counts.hits++;
        return some(row)
    }
    none
}

// Strip only the renamer's final numeric suffix. Keep qualification,
// specializations, operator names, overloads and shadowed declarations apart.
def fn_original(name: str) -> str {
    let at = last_index_of(name, "$");
    if at < 0 || at + 1 == len(name) { return name }
    for i in at + 1..len(name) { if name[i] < '0' || name[i] > '9' { return name } }
    name[:at]
}

def fn_add_local(c: FunctionCache, owner: str, name: str, ordinal: long) -> long {
    if name == "" || name in c.symbols { return ordinal }
    let id = owner + "/" + ordinal as str + ":" + fn_original(name);
    c.symbols[name] = id;
    c.spelling[id] = name;
    c.local[name] = true;
    ordinal + 1
}

def fn_index(c: FunctionCache, ast: Block, origin: Origin) -> void {
    // Top-level identities are independent of declaration order. Locals are
    // scoped to their owner; swapping two shadowed bindings changes the query.
    let counts: {str => long} = {};
    for stmt in ast.stmts {
        if stmt.k != K.decl { continue }
        let d = stmt as Decl;
        let file = origin_file(origin, d.line);
        let path = file >= 0 && file < len(origin.files) ? origin.files[file] : "";
        let base = len(path) as str + ":" + path + ":" + fn_original(d.name);
        let n = counts[base] ?? 0;
        counts[base] = n + 1;
        let id = base + ":" + n as str;
        c.symbols[d.name] = id;
        c.spelling[id] = d.name;
        if d.v.k != K.func { continue }
        let seq = 0;
        node_walk(d.v, (node: Node) => {
            if node.k == K.func {
                for p in (node as Func).params { seq = fn_add_local(c, id, p, seq) }
            } else if node.k == K.decl { seq = fn_add_local(c, id, (node as Decl).name, seq) }
            else if node.k == K.forrange { seq = fn_add_local(c, id, (node as ForRange).name, seq) }
            else if node.k == K.kw_foreach {
                let loop = node as Foreach;
                seq = fn_add_local(c, id, loop.name, seq);
                seq = fn_add_local(c, id, loop.other, seq)
            }
            else if node.k == K.trycatch { seq = fn_add_local(c, id, (node as TryCatch).name, seq) }
            true
        })
    }
}
