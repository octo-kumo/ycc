// The seed consumes the compiler's actual, checked Node and Type records.
// No serialization: recursive aliases, byte literals and source sites survive intact.
import nativecc from "../../src/y/native.y";
import lexer from "../../src/y/lexer.y";
import resolver from "../../src/y/rename.y";
import meta from "../../src/y/meta.y";
import facts from "../../src/y/checked.y";
import types from "../../src/y/types.y";
import libraries from "./modules.y";
import std.env;
import std.path;
import std.fs;

// Expression IDs are unit-local. Keep the checked unit of each imported
// declaration rather than renumbering nodes or copying type graphs.
type CgTree = { root: Block, unit: CheckedUnit, linked: { str => CheckedUnit } }

def cg_check(source: str) -> CgTree {
    let { value: cwd } = env.cwd() else { eprintln("bootstrap: cannot get working directory"); exit(1) }
    let file = path.join(cwd, source)
    let { value: text } = fs.read_text(file) else { eprintln("bootstrap: cannot read ", file); exit(1) }
    meta.meta_begin()
    let nr = nativecc.native_resolve_x(text, path.dirname(file), 0, file)
    // Compiling std resets import scopes. Install the source's scopes last.
    let units = nativecc.std_units(nr.std, "", none)
    let parsed = nativecc.parse_resolved(lexer.tokenize(nr.src), nr)
    let ext = nativecc.unit_externs(units, nr.std, [], nr.pkgs)
    nativecc.unit_prep(ext)
    let stripped = nativecc.strip_ns(parsed, nr.imports) as Block
    resolver.rn_set_unit("")
    let ast = resolver.rename_program_x(stripped, ext.dfl, nr.origin.file, nr.origin.mods, nr.imports, ext.pkgs)
    let numbered = facts.assign_eids(ast)
    let root = numbered.ast
    let result = types.check_unit(root, ext.ext, numbered.max_eid)
    if len(result.errors) {
        for e in result.errors { eprintln(file, ":", e.line, ":", e.col, ": ", e.msg) }
        exit(1)
    }
    let builtins = types.builtin_definitions()
    if len(builtins) { root.stmts = builtins + root.stmts }
    { root, unit: result.checked, linked: {} }
}

// Only lexical names have a numeric suffix. Intrinsics such as heap$ must
// retain their spelling. Public entry points use their caller's qualified name.
def cg_qualify(mod: str, exported: { str => str }, name: str) -> str {
    let cut = name.last_index_of("$")
    if cut < 0 || cut + 1 == len(name) { return name }
    for i in cut + 1..len(name) { if name[i] < '0' || name[i] > '9' { return name } }
    exported[name] ?? mod + "$" + name
}

def cg_link(tree: CgTree, mod: str, used: { str }) -> void {
    let lib = cg_check("src/y/std/" + mod + ".y")
    let defs: { str => Node } = {}
    let public_names: { str => str } = {}
    for node in lib.root.stmts {
        if node is Decl {
            defs[node.name] = node
            public_names[mod + "." + node.name.split("$")[0]] = node.name
        }
    }
    let exported: { str => str } = {}
    let selected: { str } = set{}
    let pending: [str] = []
    for name in used {
        let some(local) = public_names[name] else { eprintln("bootstrap: missing definition ", name); exit(1) }
        exported[local] = name
        selected.add(local)
        pending += local
    }
    while len(pending) {
        let name = pending.pop()!
        node_walk(defs[name]!, n => {
            if n is Leaf && n.k == K.id && n.v in defs && selected.add(n.v) { pending += n.v }
            true
        })
    }
    let existing: { str } = set{}
    for node in tree.root.stmts { if node is Decl { existing.add(node.name) } }
    let linked: [Node] = []
    let qualify = (name: str) => cg_qualify(mod, exported, name)
    // Preserve declaration order, independent of the dependency walk.
    for name, node in defs {
        if !(name in selected) || qualify(name) in existing { continue }
        tree.linked[qualify(name)] = lib.unit
        node_walk(node, n => {
            if n is Leaf && n.k == K.id { n.v = qualify(n.v) }
            else if n is Decl | Assign | ForRange | Foreach { n.name = qualify(n.name) }
            else if n is Func { n.params = n.params.map(qualify) }
            true
        })
        linked += node
    }
    tree.root.stmts = linked + tree.root.stmts
}

def cg_load(source: str) -> CgTree {
    let tree = cg_check(source)
    for mod, names in libraries.CG_LIBS {
        let wanted: { str } = set{}
        for name in names { wanted.add(mod + "." + name) }
        let used: { str } = set{}
        node_walk(tree.root, n => {
            if n is Leaf && n.k == K.id && n.v in wanted { used.add(n.v) }
            true
        })
        if len(used) { cg_link(tree, mod, used) }
    }
    tree
}

export { CgTree, cg_load };
