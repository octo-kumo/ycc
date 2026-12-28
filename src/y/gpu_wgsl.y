// gpu_wgsl.y -- Lower `compute` (C) Y functions directly to WebGPU WGSL source
// text for `--target=web` (and debugging/inspection on native targets).

import types from "./types.y";
import facts from "./checked.y";
import lexer from "./lexer.y";

export { wgsl_compile_kernel, wgsl_compile_map_kernel, wgsl_compile_filter_kernel, wgsl_compile_reduce_kernel };

const WGSL_ENTRY = "fn main(@builtin(global_invocation_id) gid: vec3<u32>, @builtin(local_invocation_id) lid: vec3<u32>, @builtin(workgroup_id) wid: vec3<u32>) {\n";

type WgslOut = {
    ok: bool,
    err: str,
    src: str,
};

type WgslSt = {
    err: str,
    checked: CheckedUnit,
    result_lhs: str,
    local_x: long, local_y: long, local_z: long,
    bufs: [str],
    // Presence means atomic; true additionally requires strong compare-exchange.
    atomic_bufs: {str => bool},
    shared_caps: {str => str},
    shared_decls: [str],
    indent: long,
};

def clean_id(s: str) -> str {
    // Keep distinct bindings distinct, away from WGSL keywords and generated names.
    "v_" + s.replace("_", "_u").replace("$", "_d")
};

def pad(n: long) -> str {
    let s = "";
    for i in 0..n { s += "    "; };
    s
};

def wgsl_type(t: Type) -> str {
    if (t.k == K.tf32 || t.k == K.tfloat) { "f32" }
    else if (t.k == K.tint && types.int_width(t) == 32) { "u32" }
    else if (t.k == K.tbool) { "bool" }
    else { "i32" }
};

def wgsl_type_of_vk(evk: long) -> str {
    if (evk == 4) { "f32" }
    else if (evk == 3) { "u32" }
    else { "i32" }
};

def is_buf(st: WgslSt, name: str) -> bool {
    for i in 0..len(st.bufs) {
        if (st.bufs[i] == name) { return true; };
    };
    false
};

def is_atomic_buf(st: WgslSt, name: str) -> bool {
    st.atomic_bufs[name] != none
};

def buffer_elem(st: WgslSt, name: str, et: str) -> str {
    if (!is_atomic_buf(st, name)) { return et; };
    if (st.atomic_bufs[name]!) {
        // A weak CAS can spuriously fail with old_value == expected.
        // Keep the arguments fixed across retries.
        st.shared_decls += "fn cas_" + name + "(idx: u32, expected: " + et + ", desired: " + et + ") -> " + et + " {\n" +
            "    loop {\n" +
            "        let r = atomicCompareExchangeWeak(&" + name + "[idx], expected, desired);\n" +
            "        if (r.exchanged || r.old_value != expected) { return r.old_value; }\n" +
            "    }\n}\n";
    };
    "atomic<" + et + ">"
};

def norm_call_name(callee: Node) -> str {
    if (callee.k == K.dot) { return (callee as Dot).key; };
    if (callee.k != K.id) { return ""; };
    let nm = (callee as Leaf).v;
    if (nm.starts_with("$numeric_y_num_")) {
        let rest = nm[15:];
        if (len(rest) > 3 && (rest[0] == 'e' || rest[0] == 'f' || rest[0] == 'u')) {
            let sub = rest[1:];
            if (sub in ["abs", "min", "max", "clamp"]) { return sub; };
        };
        return rest;
    };
    let d = last_index_of(nm, "$");
    if (d >= 0 && d + 1 < len(nm)) {
        let sub = nm[d + 1:];
        if (sub in ["abs", "min", "max", "clamp", "sqrt", "sqrtf", "exp", "log", "sin", "cos", "tanh", "floor", "ceil", "round", "fma"]) {
            return sub;
        };
    };
    nm
};

def collect_atomic_bufs(node: Node, out: {str => bool}) -> void {
    if (node.k == K.block) {
        let bl = node as Block;
        for i in 0..len(bl.stmts) { self(bl.stmts[i], out); };
    } else if (node.k == K.decl) {
        self((node as Decl).v, out);
    } else if (node.k == K.ret) {
        self((node as Wrap).e, out);
    } else if (node.k == K.incdec) {
        self((node as IncDec).tgt, out);
    } else if (node.k == K.assign) {
        self((node as Assign).v, out);
    } else if (node.k == K.idxassign) {
        let ia = node as IdxAssign;
        self(ia.idx, out);
        self(ia.v, out);
    } else if (node.k == K.opassign) {
        let oa = node as OpAssign;
        self(oa.tgt, out);
        self(oa.v, out);
    } else if (node.k == K.kw_if) {
        let ifs = node as If;
        self(ifs.cond, out);
        self(ifs.then, out);
        if (ifs.has_else) { self(ifs.els, out); };
    } else if (node.k == K.forrange) {
        let fr = node as ForRange;
        self(fr.lo, out);
        self(fr.hi, out);
        self(fr.body, out);
    } else if (node.k == K.kw_while) {
        let wh = node as While;
        self(wh.cond, out);
        self(wh.body, out);
    } else if (node.k == K.un) {
        self((node as Un).e, out);
    } else if (node.k == K.bin) {
        let b = node as Bin;
        self(b.l, out);
        self(b.r, out);
    } else if (node.k == K.narrow || node.k == K.cast) {
        self((node as Narrow).e, out);
    } else if (node.k == K.index) {
        let ix = node as Index;
        self(ix.arr, out);
        self(ix.idx, out);
    } else if (node.k == K.call) {
        let c = node as Call;
        let nm = norm_call_name(c.callee);
        if ((nm == "atomic_add" || nm == "atomic_min" || nm == "atomic_max" || nm == "atomic_cas") && len(c.args) >= 3 && c.args[0].k == K.id) {
            let name = clean_id((c.args[0] as Leaf).v);
            out[name] = nm == "atomic_cas" || (out[name] ?? false);
        };
        for i in 0..len(c.args) { self(c.args[i], out); };
    };
};

// WGSL select is eager. Only speculate side-effect-free scalar expressions
// without memory accesses or division, not guarded loads or atomics.
def can_select(n: Node) -> bool {
    if (n.k == K.block) {
        let stmts = (n as Block).stmts;
        return len(stmts) == 1 && self(stmts[0]);
    };
    if (n.k == K.un) { return self((n as Un).e); };
    if (n.k == K.cast || n.k == K.narrow) { return self((n as Narrow).e); };
    if (n.k == K.bin) {
        let b = n as Bin;
        return b.op != "/" && b.op != "%" && self(b.l) && self(b.r);
    };
    n.k == K.id || n.k == K.num || n.k == K.bool
};

def wgsl_expr(st: WgslSt, node: Node) -> str {
    if (node.k == K.num) {
        let s = (node as Leaf).v;
        let radix = lexer.radix_of(s);
        if (radix != 0) { lexer.lex_int_value(s, radix) as str }
        else if (types.is_untyped_float_lit(node)) { s + "f" }
        else { s }
    } else if (node.k == K.bool) {
        (node as Leaf).v
    } else if (node.k == K.id) {
        clean_id((node as Leaf).v)
    } else if (node.k == K.index) {
        let ix = node as Index;
        let base = wgsl_expr(st, ix.arr);
        let idx = wgsl_expr(st, ix.idx);
        if (ix.arr.k == K.id && is_atomic_buf(st, clean_id((ix.arr as Leaf).v))) {
            "atomicLoad(&" + base + "[" + idx + "])"
        } else {
            base + "[" + idx + "]"
        }
    } else if (node.k == K.un) {
        let u = node as Un;
        "(" + u.op + wgsl_expr(st, u.e) + ")"
    } else if (node.k == K.bin) {
        let b = node as Bin;
        let l = wgsl_expr(st, b.l);
        let r = wgsl_expr(st, b.r);
        if (b.op == ">>>") { "i32(u32(" + l + ") >> u32(" + r + "))" }
        else if (b.op == ">>" || b.op == "<<") { "(" + l + " " + b.op + " u32(" + r + "))" }
        else { "(" + l + " " + b.op + " " + r + ")" }
    } else if (node.k == K.narrow || node.k == K.cast) {
        let a = node as Narrow;
        wgsl_type(a.typ) + "(" + wgsl_expr(st, a.e) + ")"
    } else if (node.k == K.kw_if) {
        let ifs = node as If;
        if (ifs.has_else && can_select(ifs.then) && can_select(ifs.els)) {
            "select(" + wgsl_expr(st, ifs.els) + ", " + wgsl_expr(st, ifs.then) + ", " + wgsl_expr(st, ifs.cond) + ")"
        } else {
            st.err = "nested conditional expression requires a WGSL statement";
            ""
        }
    } else if (node.k == K.call) {
        let c = node as Call;
        let nm = norm_call_name(c.callee);
        if (nm == "len" && len(c.args) == 1 && c.args[0].k == K.id) {
            let bn = clean_id((c.args[0] as Leaf).v);
            if let some(cap) = st.shared_caps[bn] { cap }
            else if (is_buf(st, bn)) { "_params._len_" + bn }
            else { "i32(arrayLength(&" + bn + "))" }
        } else if (nm == "global_x") { "i32(gid.x)" }
        else if (nm == "global_y") { "i32(gid.y)" }
        else if (nm == "global_z") { "i32(gid.z)" }
        else if (nm == "local_x") { "i32(lid.x)" }
        else if (nm == "local_y") { "i32(lid.y)" }
        else if (nm == "local_z") { "i32(lid.z)" }
        else if (nm == "group_x") { "i32(wid.x)" }
        else if (nm == "group_y") { "i32(wid.y)" }
        else if (nm == "group_z") { "i32(wid.z)" }
        else if (nm == "size_x") { st.local_x as str }
        else if (nm == "size_y") { st.local_y as str }
        else if (nm == "size_z") { st.local_z as str }
        else if (nm == "barrier") { "workgroupBarrier()" }
        else if (nm == "sqrtf" || nm == "sqrt") { "sqrt(" + wgsl_expr(st, c.args[0]) + ")" }
        else if (nm == "atomic_add" && len(c.args) == 3) {
            "atomicAdd(&" + wgsl_expr(st, c.args[0]) + "[" + wgsl_expr(st, c.args[1]) + "], " + wgsl_expr(st, c.args[2]) + ")"
        } else if (nm == "atomic_min" && len(c.args) == 3) {
            "atomicMin(&" + wgsl_expr(st, c.args[0]) + "[" + wgsl_expr(st, c.args[1]) + "], " + wgsl_expr(st, c.args[2]) + ")"
        } else if (nm == "atomic_max" && len(c.args) == 3) {
            "atomicMax(&" + wgsl_expr(st, c.args[0]) + "[" + wgsl_expr(st, c.args[1]) + "], " + wgsl_expr(st, c.args[2]) + ")"
        } else if (nm == "atomic_cas" && len(c.args) == 4) {
            "cas_" + wgsl_expr(st, c.args[0]) + "(u32(" + wgsl_expr(st, c.args[1]) + "), " + wgsl_expr(st, c.args[2]) + ", " + wgsl_expr(st, c.args[3]) + ")"
        } else {
            let parts: [str] = [];
            for i in 0..len(c.args) { parts += wgsl_expr(st, c.args[i]); };
            nm + "(" + join(parts, ", ") + ")"
        }
    } else if (node.k == K.void) {
        ""
    } else if (node.k == K.block) {
        let bl = node as Block;
        if (len(bl.stmts) == 1) { wgsl_expr(st, bl.stmts[0]) }
        else { st.err = "nested block expression requires a WGSL statement"; "" }
    } else {
        st.err = "unsupported expression in WGSL kernel";
        "0"
    }
};

def wgsl_assign_rhs(st: WgslSt, lhs: str, rhs: Node, atomic: bool = false) -> str {
    if (rhs.k == K.ret || rhs.k == K.void) { return wgsl_stmt(st, rhs); };
    if (rhs.k == K.kw_if && (rhs as If).has_else) {
        let ifs = rhs as If;
        let s = pad(st.indent) + "if (" + wgsl_expr(st, ifs.cond) + ") {\n";
        st.indent += 1;
        s += wgsl_assign_rhs(st, lhs, ifs.then, atomic);
        st.indent -= 1;
        s += pad(st.indent) + "} else {\n";
        st.indent += 1;
        s += wgsl_assign_rhs(st, lhs, ifs.els, atomic);
        st.indent -= 1;
        return s + pad(st.indent) + "}\n";
    };
    if (rhs.k == K.block) {
        let bl = rhs as Block;
        if (len(bl.stmts) == 1) { return wgsl_assign_rhs(st, lhs, bl.stmts[0], atomic); };
        let s = "";
        for i in 0..len(bl.stmts) {
            if (i == len(bl.stmts) - 1) { s += wgsl_assign_rhs(st, lhs, bl.stmts[i], atomic); }
            else { s += wgsl_stmt(st, bl.stmts[i]); };
        };
        return s;
    };
    let value = wgsl_expr(st, rhs);
    if (lhs == "_flags[_i]") { value = "select(0, 1, " + value + ")"; };
    if (atomic) { return pad(st.indent) + "atomicStore(&" + lhs + ", " + value + ");\n"; };
    pad(st.indent) + lhs + " = " + value + ";\n"
};

def wgsl_update(st: WgslSt, target: Node, op: str, rhs: str) -> str {
    let atomic = false;
    let lhs = "";
    if (target.k == K.index) {
        let ix = target as Index;
        let base = wgsl_expr(st, ix.arr);
        atomic = is_atomic_buf(st, base);
        lhs = base + "[" + wgsl_expr(st, ix.idx) + "]";
    } else { lhs = wgsl_expr(st, target); };
    let arg = op in ["<<", ">>", ">>>"] ? "u32(" + rhs + ")" : rhs;
    if (!atomic && op != ">>>") { return pad(st.indent) + lhs + " " + op + "= " + arg + ";\n"; };
    let old = atomic ? "atomicLoad(_p)" : "(*_p)";
    let value = old + " " + op + " " + arg;
    if (op == ">>>") {
        let wt = wgsl_type(facts.checked_type(st.checked, target));
        value = wt + "(u32(" + old + ") >> " + arg + ")";
    };
    let store = atomic ? "atomicStore(_p, " + value + ")" : "*_p = " + value;
    pad(st.indent) + "{ let _p = &" + lhs + "; " + store + "; }\n"
};

def wgsl_stmt(st: WgslSt, node: Node) -> str {
    if (node.k == K.void) { return ""; };
    if (node.k == K.block) {
        let bl = node as Block;
        let out = "";
        for i in 0..len(bl.stmts) { out += wgsl_stmt(st, bl.stmts[i]); };
        return out;
    } else if (node.k == K.decl) {
        let d = node as Decl;
        if (d.v.k == K.call) {
            let cc = d.v as Call;
            let cn = norm_call_name(cc.callee);
            if ((cn == "shared_f32" || cn == "shared_i32" || cn == "shared_u32") && len(cc.args) == 1 && cc.args[0].k == K.num) {
                let et = if (cn == "shared_f32") { "f32" } else if (cn == "shared_u32") { "u32" } else { "i32" };
                let cap = (cc.args[0] as Leaf).v;
                let sname = clean_id(d.name);
                st.shared_caps[sname] = cap;
                let elem = buffer_elem(st, sname, et);
                st.shared_decls += "var<workgroup> " + sname + ": array<" + elem + ", " + cap + ">;\n";
                return "";
            };
        };
        let nm = clean_id(d.name);
        let inferred = d.typ.k == K.tnone || d.typ.k == K.tunk;
        if (d.v.k == K.kw_if || d.v.k == K.block) {
            let typ = inferred ? facts.checked_type(st.checked, d.v) : d.typ;
            return pad(st.indent) + "var " + nm + ": " + wgsl_type(typ) + ";\n" + wgsl_assign_rhs(st, nm, d.v);
        };
        let t = inferred ? "" : ": " + wgsl_type(d.typ);
        return pad(st.indent) + "var " + nm + t + " = " + wgsl_expr(st, d.v) + ";\n";
    } else if (node.k == K.assign) {
        let a = node as Assign;
        return wgsl_assign_rhs(st, clean_id(a.name), a.v);
    } else if (node.k == K.idxassign) {
        let ia = node as IdxAssign;
        let base = wgsl_expr(st, ia.arr);
        let idx = wgsl_expr(st, ia.idx);
        let atomic = is_atomic_buf(st, base);
        if (ia.v.k == K.kw_if || ia.v.k == K.block) {
            let s = pad(st.indent) + "{\n";
            st.indent += 1;
            s += pad(st.indent) + "let _idx = " + idx + ";\n";
            s += wgsl_assign_rhs(st, base + "[_idx]", ia.v, atomic);
            st.indent -= 1;
            return s + pad(st.indent) + "}\n";
        };
        return wgsl_assign_rhs(st, base + "[" + idx + "]", ia.v, atomic);
    } else if (node.k == K.opassign) {
        let oa = node as OpAssign;
        return wgsl_update(st, oa.tgt, oa.op, wgsl_expr(st, oa.v));
    } else if (node.k == K.incdec) {
        let ic = node as IncDec;
        return wgsl_update(st, ic.tgt, ic.op == "++" ? "+" : "-", "1");
    } else if (node.k == K.kw_if) {
        let ifs = node as If;
        let s = pad(st.indent) + "if (" + wgsl_expr(st, ifs.cond) + ") {\n";
        st.indent += 1;
        s += wgsl_stmt(st, ifs.then);
        st.indent -= 1;
        s += pad(st.indent) + "}";
        if (ifs.has_else) {
            s += " else {\n";
            st.indent += 1;
            s += wgsl_stmt(st, ifs.els);
            st.indent -= 1;
            s += pad(st.indent) + "}";
        };
        return s + "\n";
    } else if (node.k == K.forrange) {
        let fr = node as ForRange;
        let fnm = clean_id(fr.name);
        // Evaluate lo then hi just once, outside the loop variable's scope.
        let s = pad(st.indent) + "{\n";
        st.indent += 1;
        s += pad(st.indent) + "let _lo = i32(" + wgsl_expr(st, fr.lo) + ");\n";
        s += pad(st.indent) + "let _hi = i32(" + wgsl_expr(st, fr.hi) + ");\n";
        s += pad(st.indent) + "for (var " + fnm + " = _lo; " + fnm + " < _hi; " + fnm + "++) {\n";
        st.indent += 1;
        s += wgsl_stmt(st, fr.body);
        st.indent -= 1;
        s += pad(st.indent) + "}\n";
        st.indent -= 1;
        return s + pad(st.indent) + "}\n";
    } else if (node.k == K.kw_while) {
        let wh = node as While;
        let s = pad(st.indent) + "loop {\n";
        st.indent += 1;
        s += pad(st.indent) + "if (!(" + wgsl_expr(st, wh.cond) + ")) { break; }\n";
        s += wgsl_stmt(st, wh.body);
        st.indent -= 1;
        return s + pad(st.indent) + "}\n";
    } else if (node.k == K.kw_break) {
        return pad(st.indent) + "break;\n";
    } else if (node.k == K.kw_continue) {
        return pad(st.indent) + "continue;\n";
    } else if (node.k == K.ret) {
        let value = (node as Wrap).e;
        let s = if (st.result_lhs == "") { wgsl_stmt(st, value) } else { wgsl_assign_rhs(st, st.result_lhs, value) };
        return s + pad(st.indent) + "return;\n";
    } else {
        let e = wgsl_expr(st, node);
        if (e == "") { "" } else { pad(st.indent) + e + ";\n" }
    }
};

def new_wgsl_st(checked: CheckedUnit, result_lhs: str, indent: long, elem_vk: long = 0) -> WgslSt {
    let err = elem_vk == 5 || elem_vk == 6 ? "WGSL does not support 64-bit buffer elements" : "";
    { err, checked, result_lhs, local_x: 64, local_y: 1, local_z: 1, bufs: [], atomic_bufs: {}, shared_caps: {}, shared_decls: [], indent }
};

def wgsl_compile_kernel(fn_node: Func, lx: long, ly: long, lz: long, checked: CheckedUnit) -> WgslOut {
    let glx = if (lx > 0) { lx } else { 64 };
    let gly = if (ly > 0) { ly } else { 1 };
    let glz = if (lz > 0) { lz } else { 1 };
    let st = new_wgsl_st(checked, "", 1);
    st.local_x = glx; st.local_y = gly; st.local_z = glz;
    collect_atomic_bufs(fn_node.body, st.atomic_bufs);
    let decls = "";
    let params_fields = "";
    let first_param = "";
    let param_loads = "";
    let binding = 0;
    for i in 0..len(fn_node.params) {
        let pn = clean_id(fn_node.params[i]);
        let pt = fn_node.ptypes[i];
        let elem = pt.k == K.tarr ? types.arr_elem_of(pt) : pt;
        if (elem.k == K.tfloat || (elem.k == K.tint && abs(types.int_width(elem)) == 64) || (pt.k == K.tarr && elem.k == K.tlong)) {
            return { ok: false, err: "WGSL does not support 64-bit parameters", src: "" };
        };
        if (pt.k == K.tarr) {
            let et = wgsl_type(elem);
            let arr_el = buffer_elem(st, pn, et);
            st.bufs += pn;
            decls += "@group(0) @binding(" + binding as str + ") var<storage, read_write> " + pn + ": array<" + arr_el + ">;\n";
            params_fields += "    _len_" + pn + ": i32,\n";
            if (first_param == "") { first_param = "_len_" + pn; };
            binding += 1;
        } else {
            let wt = wgsl_type(pt);
            params_fields += "    " + pn + ": " + (pt.k == K.tbool ? "u32" : wt) + ",\n";
            if (first_param == "") { first_param = pn; };
            param_loads += "    var " + pn + ": " + wt + " = _params." + pn + (pt.k == K.tbool ? " != 0u" : "") + ";\n";
        };
    };
    if (params_fields != "") {
        decls += "struct _Params {\n" + params_fields + "};\n";
        decls += "@group(0) @binding(" + binding as str + ") var<uniform> _params: _Params;\n";
    };
    let keep_params = if (first_param != "") { "    _ = _params." + first_param + ";\n" } else { "" };
    let body = wgsl_stmt(st, fn_node.body);
    let shared_src = join(st.shared_decls, "");
    let src = decls + shared_src +
        "@compute @workgroup_size(" + glx as str + ", " + gly as str + ", " + glz as str + ")\n" +
        WGSL_ENTRY +
        keep_params + param_loads + body + "}\n";
    { ok: st.err == "", err: st.err, src: src }
};

def wgsl_compile_map_kernel(fn_node: Func, elem_vk: long, checked: CheckedUnit) -> WgslOut {
    let et = wgsl_type_of_vk(elem_vk);
    let st = new_wgsl_st(checked, "_out[_i]", 2, elem_vk);
    let p0 = clean_id(fn_node.params[0]);
    let body = wgsl_assign_rhs(st, st.result_lhs, fn_node.body);
    let src =
        "@group(0) @binding(0) var<storage, read_write> _in: array<" + et + ">;\n" +
        "@group(0) @binding(1) var<storage, read_write> _out: array<" + et + ">;\n" +
        "struct _Params {\n    _len_in: i32,\n    _len_out: i32,\n};\n" +
        "@group(0) @binding(2) var<uniform> _params: _Params;\n" +
        "@compute @workgroup_size(64, 1, 1)\n" +
        WGSL_ENTRY +
        "    let _i = i32(gid.x);\n" +
        "    if (_i < _params._len_in) {\n" +
        "        var " + p0 + ": " + et + " = _in[_i];\n" +
        body +
        "    }\n" +
        "}\n";
    { ok: st.err == "", err: st.err, src: src }
};

def wgsl_compile_filter_kernel(fn_node: Func, elem_vk: long, checked: CheckedUnit) -> WgslOut {
    let et = wgsl_type_of_vk(elem_vk);
    let st = new_wgsl_st(checked, "_flags[_i]", 2, elem_vk);
    let p0 = clean_id(fn_node.params[0]);
    let body = wgsl_assign_rhs(st, st.result_lhs, fn_node.body);
    let src =
        "@group(0) @binding(0) var<storage, read_write> _in: array<" + et + ">;\n" +
        "@group(0) @binding(1) var<storage, read_write> _flags: array<i32>;\n" +
        "struct _Params {\n    _len_in: i32,\n    _len_flags: i32,\n};\n" +
        "@group(0) @binding(2) var<uniform> _params: _Params;\n" +
        "@compute @workgroup_size(64, 1, 1)\n" +
        WGSL_ENTRY +
        "    let _i = i32(gid.x);\n" +
        "    if (_i < _params._len_in) {\n" +
        "        var " + p0 + ": " + et + " = _in[_i];\n" +
        body +
        "    }\n" +
        "}\n";
    { ok: st.err == "", err: st.err, src: src }
};

def wgsl_compile_reduce_kernel(fn_node: Func, elem_vk: long, checked: CheckedUnit) -> WgslOut {
    let et = wgsl_type_of_vk(elem_vk);
    let st = new_wgsl_st(checked, "_out[_g]", 3, elem_vk);
    let p0 = clean_id(fn_node.params[0]);
    let p1 = clean_id(fn_node.params[1]);
    let body = wgsl_assign_rhs(st, st.result_lhs, fn_node.body);
    let src =
        "@group(0) @binding(0) var<storage, read_write> _in: array<" + et + ">;\n" +
        "@group(0) @binding(1) var<storage, read_write> _out: array<" + et + ">;\n" +
        "struct _Params {\n    _len_in: i32,\n    _len_out: i32,\n};\n" +
        "@group(0) @binding(2) var<uniform> _params: _Params;\n" +
        "@compute @workgroup_size(64, 1, 1)\n" +
        WGSL_ENTRY +
        "    let _g = i32(gid.x);\n" +
        "    let _i0 = _g * 2;\n" +
        "    let _i1 = _i0 + 1;\n" +
        "    if (_i0 < _params._len_in) {\n" +
        "        let _v0: " + et + " = _in[_i0];\n" +
        "        if (_i1 < _params._len_in) {\n" +
        "            var " + p0 + ": " + et + " = _v0;\n" +
        "            var " + p1 + ": " + et + " = _in[_i1];\n" +
        body +
        "        } else {\n" +
        "            _out[_g] = _v0;\n" +
        "        }\n" +
        "    }\n" +
        "}\n";
    { ok: st.err == "", err: st.err, src: src }
};
