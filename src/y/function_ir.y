// An emission produces a group: the hoisted definition plus any thunks,
// capturing closures and literals it emitted. Keep their original ordering.
type FnTrace = { data: [[str]], descriptors: {str => bool}, inline: [str] };

// A descriptor may already have been emitted by another function. Remember
// the use anyway: after an edit this function may be its first user.
def fn_descriptor(trace: FnTrace, label: str, form: str) -> void {
    if label in trace.descriptors { return }
    trace.descriptors[label] = true;
    trace.data += [label, form]
}

// Only consumers which actually inspected another body (fusion or a GPU
// kernel) depend on it. Plain calls depend on the binding and inferred facts.
def fn_inline_key(c: FunctionCache, st: EmitSt, symbol: str) -> str {
    if let some(key) = c.fingerprints[symbol] { return key }
    let name = c.spelling[symbol] ?? symbol;
    let i = namemap_get(st.fns.ix, name);
    if i < 0 || i >= len(st.unit.array_defs) { return "" }
    let s = fn_emission_inputs(c, st, st.unit.array_defs[i], true, []);
    let key = pkg.pk_hash_text(s.h);
    c.fingerprints[symbol] = key;
    key
}

type FnReloc = {
    labels: {str => str}, names: {str => str}, start: long, end: long, delta: long,
    file: long, new_file: long, shift: long
};

// Symbol names come from this compilation's function table. Labels private
// to an emission instead move by the difference in UID ranges. Generated
// names never replace text inside a string literal or an assembly comment.
def fn_relabel(r: FnReloc, label: str) -> str {
    if let some(value) = r.labels[label] { return value }
    if label.starts_with("yb_yg_") { return "yb_" + fn_relabel(r, label[3:]) }
    let code = label.starts_with("yfn_");
    let at = code ? 4 : label.starts_with("yL_") ? 3 : label.starts_with("ystr_") ? 5 : 0;
    if !at { return label }
    let p = at;
    while p < len(label) && label[p] >= '0' && label[p] <= '9' { p++ }
    let id = (label[at:p] to long) ?? -1;
    if id < r.start || id >= r.end { return label }
    let suffix = label[p:];
    if code && p < len(label) { suffix = "_" + (r.names[label[p + 1:]] ?? label[p + 1:]) }
    let result = label[:at] + (id + r.delta) as str + suffix;
    r.labels[label] = result;
    result
}

def fn_relocate(ir: [long], r: FnReloc) -> void {
    let at = 0;
    while at < len(ir) {
        if ir[at] == insn.IR_LOC {
            if ir[at + 1] == r.file && ir[at + 2] > 0 {
                ir[at + 1] = r.new_file;
                ir[at + 2] += r.shift
            }
        } else {
            let wire = insn.ir_layout(ir[at]);
            for j in 0..len(wire) {
                let pos = at + j + 1;
                if wire[j] == 'l' && ir[pos] >= 0 {
                    let old = lname(ir[pos]);
                    let label = fn_relabel(r, old);
                    if label != old { ir[pos] = lbl_new(label) }
                }
            }
        }
        at += insn.IR_W
    }
}

def fn_load_ir(st: EmitSt, s: FnScan, uid: long, labels: [str], row: str) -> EmitSt? {
    let cur = { s: row, p: 0 };
    let pos = loc_pos(st, s.line);
    let old = pack_num(cur);
    let end = old + pack_num(cur);
    let file = pack_num(cur);
    let line = pack_num(cur);
    let deps = pack_num(cur);
    // An inlined expression can refer to a different source file.
    if deps && st.unit.dbg_lines && (file != pos.file || line != pos.line) { return none }
    for i in 0..deps {
        let symbol = pack_get(cur);
        if fn_inline_key(s.cache, st, symbol) != pack_get(cur) { return none }
    }
    let r: FnReloc = { labels: {}, names: {}, start: old, end, delta: uid - old, file, new_file: pos.file, shift: pos.line - line };
    let move = r.delta != 0 || (st.unit.dbg_lines && (r.file != r.new_file || r.shift != 0));
    for label in labels {
        let prev = pack_get(cur);
        if prev != label { move = true; r.labels[prev] = label }
    }
    if s.nested {
        for name in s.names {
            let prev = pack_get(cur);
            if prev != name { move = true; r.names[prev] = name }
        }
    }
    for record in pack_get_strss(cur) {
        let label = record[0];
        if len(record) == 2 {
            let added = tyset_add(label, record[1]);
            if added < 0 { ty_collision(label, record[1]) }
            if added == 0 { continue }
        } else { record[0] = fn_relabel(r, label) }
        st.rodata += record
    }
    while cur.p < len(row) {
        let body = unpack_body(pack_get(cur));
        if move { fn_relocate(body, r) }
        st.bodies += body;
        st.btext += pack_get_strs(cur);
        st.blabels += lname(body[1])
    }
    some({ ...st, uid: end + r.delta })
}

def fn_emission_inputs(c: FunctionCache, st: EmitSt, d: FnDef, inline: bool, labels: [str]) -> FnScan {
    let s = fn_typed(c, st.unit.checked, d.func, d.name);
    let pos = loc_pos(st, d.func.line);
    for n in s.nodes {
        if st.unit.dbg_lines {
            let site = loc_pos(st, n.line);
            if !inline && site.file == pos.file && site.line > 0 {
                pkg.pk_mix(s.h, 0);
                pkg.pk_mix(s.h, site.line - pos.line + 2147483648)
            } else {
                pkg.pk_mix(s.h, site.file);
                pkg.pk_mix(s.h, site.line)
            }
        }
        if n.k == K.id || n.k == K.dot {
            let num = as_num(n);
            pkg.pk_hash_str(s.h, num.k == K.num ? (num as Leaf).v : "")
        }
    }
    for name in s.names {
        let at = namemap_get(st.fns.ix, name);
        pkg.pk_mix(s.h, at < 0 ? 0 : 1);
        if at < 0 { continue }
        let sym = st.fns.syms[at];
        let label = sym.label;
        // The calling convention and global layout are code inputs. Only
        // direct references have relocation entries in this emission.
        if !inline { labels += label }
        if inline { pkg.pk_hash_str(s.h, label) }
        else if label.starts_with("yfn_") { pkg.pk_hash_str(s.h, "yfn_") }
        else if label.starts_with("yg_buf") { pkg.pk_hash_str(s.h, label[:index_of(label, "_yg_")]) }
        else if label.starts_with("yg_") { pkg.pk_hash_str(s.h, "yg_") }
        else { pkg.pk_hash_str(s.h, label) }
        if sym.typ.k == K.tstr && label.starts_with("yg_") {
            // app_cells adds an owner slot if *any* function appends to it.
            let owner = namemap_get(st.fns.ix, name + "#o");
            pkg.pk_mix(s.h, owner >= 0 ? 1 : 0);
            if owner >= 0 && !inline { labels += st.fns.syms[owner].label }
        }
        // A callee edit can require value snapshots without changing its
        // signature or promises. Hash the proof, not the whole body.
        pkg.pk_mix(s.h, st.fns.ids[at] in st.unit.record_readers ? 1 : 0)
        fn_type_key(s, sym.typ);
        pkg.pk_mix(s.h, lifetime.life_promises(name))
    }
    s
}

def fn_emit(c: FunctionCache, st: EmitSt, i: long, uid: long, d: FnDef) -> EmitSt {
    let labels: [str] = [];
    let s = fn_emission_inputs(c, st, d, false, labels);
    let pos = loc_pos(st, d.func.line);
    let key = "i" + pkg.pk_hash_text(s.h);
    c.ir.total++;
    if let some(row) = c.old[key] {
        if let some(out) = fn_load_ir(st, s, uid, labels, row) {
            c.rows[key] = row;
            c.ir.hits++;
            return out
        }
    }
    let first = len(st.bodies);
    let trace: FnTrace = { data: [], descriptors: {}, inline: [] };
    st.unit.trace = some(trace);
    st = emit_one_fn(st, st.fns.ids[i], uid, d.func, false, false, [], "");
    st.unit.trace = none;
    let fields: [str] = [];
    pack_put(fields, uid as str);
    pack_put(fields, (st.uid - uid) as str);
    pack_put(fields, pos.file as str);
    pack_put(fields, pos.line as str);
    pack_put(fields, len(trace.inline) as str);
    for name in trace.inline {
        let symbol = c.symbols[name] ?? name;
        pack_put(fields, symbol);
        pack_put(fields, fn_inline_key(c, st, symbol))
    }
    for label in labels { pack_put(fields, label) }
    if s.nested { for name in s.names { pack_put(fields, name) } }
    pack_strss(fields, trace.data);
    for j in first..len(st.bodies) {
        pack_put(fields, pack_ir(st.bodies[j]));
        pack_strs(fields, st.btext[j])
    }
    c.rows[key] = join(fields, "");
    st
}
