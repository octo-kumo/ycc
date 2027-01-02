// A checked tree and its facts have the same lifetime. Zero denotes an
// unnumbered expression. Source positions are only for diagnostics.
import tags from "./tags.y";
import parser from "./parser.y";
import bodies from "./checked_bodies.y";

type PromiseCheck = { name: str, eff: long, line: long, col: long };

type BodyTape = { words: [long], text: [str], types: [Type], lists: [[str]], orders: [[long]] };
type BodyReader = { tape: BodyTape, pos: long, text: long, typ: long, list: long, order: long,
    pool: [[Node]], used: [long], children: [[Node]], next_list: long, empty: Node };
type BodyStore = { cold: {long => BodyTape}, active: Func?, reader: BodyReader, scratch: BodyTape };

def tape() -> BodyTape { { words: [], text: [], types: [], lists: [], orders: [] } }

def body_store() -> BodyStore {
    { cold: {}, active: none, scratch: tape(), reader: { tape: tape(), pos: 0, text: 0, typ: 0, list: 0, order: 0,
        pool: [], used: [], children: [], next_list: 0, empty: { k: K.block, line: 0, col: 0, eid: 0, stmts: [] } } }
}

// Source coordinates and expression numbers are non-negative on the
// indexed path. Keep the full-width representation for synthetic sites.
def tape_header(t: BodyTape, n: Node, shape: long) -> void {
    if n.line >>> 32 || n.col >>> 32 || n.eid >>> 47 || n.k >>> 8 || shape > 255 {
        t.words += -1;
        t.words += shape;
        t.words += n.k;
        t.words += n.eid;
        t.words += n.line;
        t.words += n.col
    } else {
        t.words += (n.eid << 16) | (n.k << 8) | shape;
        t.words += (n.line << 32) | n.col
    }
}

def tape_word(r: BodyReader) -> long { let i = r.pos; r.pos++; r.tape.words[i] }

// Rewrites may replace or share a node's list. Reuse the reader's own
// buffers, never a list taken from a previously rewritten node.
def tape_children(r: BodyReader) -> [Node] {
    if r.next_list == len(r.children) { r.children += [[]] }
    let xs = r.children[r.next_list];
    r.next_list++;
    let count = tape_word(r);
    while len(xs) > count { xs.remove(len(xs) - 1) }
    for i in 0..count {
        let n = bodies.read_node(r);
        if i == len(xs) { xs += n } else { xs[i] = n }
    }
    xs
}

def park(s: BodyStore, f: Func, replace: bool = false) -> void {
    let t = replace ? s.cold[f.eid]! : s.scratch;
    while len(t.words) { t.words.remove(len(t.words) - 1) }
    while len(t.text) { t.text.remove(len(t.text) - 1) }
    while len(t.types) { t.types.remove(len(t.types) - 1) }
    while len(t.lists) { t.lists.remove(len(t.lists) - 1) }
    while len(t.orders) { t.orders.remove(len(t.orders) - 1) }
    bodies.save_node(t, f.body);
    if !replace {
        s.cold[f.eid] = { words: t.words[:], text: t.text[:], types: t.types[:], lists: t.lists[:], orders: t.orders[:] }
    }
    f.body = s.reader.empty
}

def close_body(s: BodyStore) -> void {
    if let some(f) = s.active { f.body = s.reader.empty; s.active = none }
}

def open_body(s: BodyStore, f: Func) -> void {
    if f.eid == 0 || !(f.eid in s.cold) { return }
    if s.active != none && s.active!.eid == f.eid { return }
    close_body(s);
    let r = s.reader;
    r.tape = s.cold[f.eid]!;
    r.pos = 0; r.text = 0; r.typ = 0; r.list = 0; r.order = 0; r.next_list = 0;
    for i in 0..len(r.used) { r.used[i] = 0 }
    f.body = bodies.read_node(r);
    s.active = some(f)
}

// Numbering is preorder, so adjacent declarations usually occupy adjacent
// pages. Allocation is bit 0; the two conversion contexts occupy bits 1-2.
type FactPage = { types: [Type], flags: [byte], last: long };
type CheckedUnit = {
    max_eid: long, pages: [FactPage], store: BodyStore,
    // Only function expressions and resolved calls need these facts.
    inferred_ret: {long => Type}, fn_types: {str => Type}, method_target: {long => str},
    scalar_arrays: {str => bool}, local_options: {long => bool}, inline_results: {long => bool}, catch_types: {long => Type}, group_scratch: {long => bool},
    saw_region: bool, saw_view_cases: bool, promises: [PromiseCheck]
};

def checked_ensure(cu: CheckedUnit, eid: long) -> void {
    let unknown = cu.pages[0].types[0];
    let page = len(cu.pages) - 1;
    while page <= (eid >> 10) {
        if page == len(cu.pages) { cu.pages += { types: [], flags: [], last: -1 } }
        let p = cu.pages[page];
        let end = page == (eid >> 10) ? (eid & 1023) + 1 : 1024;
        while len(p.types) < end { p.types += unknown; p.flags += 0 }
        page++
    }
    if eid > cu.max_eid { cu.max_eid = eid }
}

def checked_empty() -> CheckedUnit {
    { max_eid: 0, pages: [{ types: [{ k: K.tunk }], flags: [0], last: -1 }], store: body_store(),
        inferred_ret: {}, fn_types: {}, method_target: {}, scalar_arrays: {}, local_options: {}, inline_results: {}, catch_types: {}, group_scratch: {}, saw_region: false, saw_view_cases: false, promises: [] }
}

def open_func(cu: CheckedUnit, f: Func) -> void {
    if len(cu.store.cold) { open_body(cu.store, f) }
}

def open_stmt(cu: CheckedUnit, n: Node) -> void {
    if len(cu.store.cold) && n.k == K.decl && (n as Decl).v.k == K.func {
        open_body(cu.store, (n as Decl).v as Func)
    }
}

// A named callback may be read during emission of a different body.
def pin_body(cu: CheckedUnit, f: Func) -> void {
    let s = cu.store;
    if !(f.eid in s.cold) { return }
    close_body(s);
    let r = body_store().reader;
    r.tape = s.cold[f.eid]!;
    f.body = bodies.read_node(r);
    s.cold.remove(f.eid)
}

// Reserve #1 for the enclosing block. Number before parking so that opening
// a body in any order agrees with the eager tree's preorder numbering.
type BodyIndex = { cu: CheckedUnit, ids: NodeIds };
def index_stmt(index: BodyIndex, stmt: Node) -> Node {
    let s = number_node(index.ids, stmt);
    if s.k != K.decl { return s }
    let d = s as Decl;
    if d.kind != "def" || d.v.k != K.func || d.name.contains("$candidate") { return s }
    let f = d.v as Func;
    if len(f.label) { return s }
    let nested = false;
    node_walk(f.body, n => {
        if n.k == K.func { nested = true };
        !nested
    });
    if !nested { park(index.cu.store, f) }
    s
}

// Lint can ask for the source of a lowered condition after the decoder
// has moved on. Copy only these expressions, preserving their original IDs.
def keep_source(cu: CheckedUnit, n: Node) -> Node {
    if cu.store.active == none { return n }
    match n {
        Leaf a => { let v: Node = { ...a }; v },
        Bare a => { let v: Node = { ...a }; v },
        Err a => { let v: Node = { ...a }; v },
        TypeDef a => { let v: Node = { ...a }; v },
        _ => node_map_children(n, child => keep_source(cu, child))
    }
}

def save_body(cu: CheckedUnit, f: Func, snapshot: bool = false) -> void {
    if f.eid in cu.store.cold {
        park(cu.store, f, !snapshot);
        cu.store.active = none
    }
}

def checked_new(max_eid: long) -> CheckedUnit {
    let cu = checked_empty();
    checked_ensure(cu, max_eid);
    cu
}

def checked_add_promise(cu: CheckedUnit, name: str, eff: long, line: long, col: long) -> void {
    cu.promises += { name: name, eff: eff, line: line, col: col };
};
def checked_promises(cu: CheckedUnit) -> [PromiseCheck] { cu.promises };

def fresh_eid(cu: CheckedUnit) -> long {
    checked_ensure(cu, cu.max_eid + 1);
    cu.max_eid
}

def set_type_at(cu: CheckedUnit, id: long, t: Type) -> void {
    if id > 0 { cu.pages[id >> 10].types[id & 1023] = t }
}
def checked_set_type(cu: CheckedUnit, n: Node, t: Type) -> void { set_type_at(cu, n.eid, t) }
def checked_type_at(cu: CheckedUnit, id: long) -> Type { cu.pages[id >> 10].types[id & 1023] }
def checked_type(cu: CheckedUnit, n: Node) -> Type { checked_type_at(cu, n.eid) }
def flags_at(cu: CheckedUnit, id: long) -> long { cu.pages[id >> 10].flags[id & 1023] }
def set_flags_at(cu: CheckedUnit, id: long, flags: long) -> void {
    if id > 0 { cu.pages[id >> 10].flags[id & 1023] = flags as byte }
}
def checked_set_alloc(cu: CheckedUnit, n: Node, context: long) -> void {
    set_flags_at(cu, n.eid, flags_at(cu, n.eid) | 1 | (context << 1))
}
def checked_alloc(cu: CheckedUnit, n: Node) -> bool { (flags_at(cu, n.eid) & 1) != 0 }
def checked_ctx(cu: CheckedUnit, n: Node) -> long { flags_at(cu, n.eid) >> 1 }
// The emitter schedules these after all tree rewrites. A page can include
// synthetic expressions from many functions; don't infer its owner from
// the ID of the nearest declaration.
def needed_until(cu: CheckedUnit, id: long, batch: long) -> void {
    let page = cu.pages[id >> 10];
    if batch > page.last { page.last = batch }
}

def release_schedule(cu: CheckedUnit, count: long) -> [[long]] {
    let ends: [[long]] = [];
    for _i in 0..count { ends += [[]] }
    // Page zero contains the sentinel for synthesized, unnumbered nodes.
    for i in 1..len(cu.pages) {
        let last = cu.pages[i].last;
        if last >= 0 && last < count { ends[last] += i }
    }
    ends
}

def release_pages(cu: CheckedUnit, ids: [long]) -> void {
    for i in ids { cu.pages[i] = { types: [], flags: [], last: -1 } }
}

def checked_set_ret(cu: CheckedUnit, f: Func, t: Type) -> void {
    if f.eid > 0 { cu.inferred_ret[f.eid] = t }
}
def checked_ret(cu: CheckedUnit, f: Func) -> Type { cu.inferred_ret[f.eid] ?? { k: K.tnone } }
def assign_eids(ast: Block) -> { ast: Block, max_eid: long } {
    let ids = { next: 0 };
    let tree = number_node(ids, ast);
    { ast: tree as Block, max_eid: ids.next }
}
