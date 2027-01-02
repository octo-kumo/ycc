// Collection lowering and emission using the shared function emission context.

def gen_slice_bounds(st: EmitSt, arr: Node, lo: Node, hi: Node) -> EmitSt {
    st = gen_push_value(st, arr);
    st = lo.k == K.void ? emit_insn(st, insn.F_XOR_R_R, insn.R_RAX, 32, insn.R_RAX, 32, 0, 0, 0) : gen(st, lo);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    if (hi.k == K.void) {
        st = emit_insn(st, insn.F_MOV_D_R, insn.R_RSP, -1, 1, 8, -1, insn.R_RAX, 64);
        st = emit_insn(st, insn.F_MOV_0_R, insn.R_RAX, -1, 1, -1, -1, insn.R_RAX, 64);
    } else { st = gen(st, hi); };
    emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0)
};

// Half-open, clamped slices allocate a new array or substring.
def gen_slice(st: EmitSt, node: Slice) -> EmitSt {
    let typ = infer(st, node.arr);
    let string = typ.k == K.tstr;
    st = gen_slice_bounds(st, node.arr, node.lo, node.hi);
    if (!string) {
        st = emit_push_imm(st, arr_elem_bytes(typ));
    };
    st = gen_runtime_call(st, string ? "y_str_slice" : "y_arr_slice", string ? 24 : 32);
    if (string) { st } else { mark_pf_arr(st, arr_elem_of(typ)) }
};

// a[lo:hi] = src: y_arr_setslice (rt.y) checks the range and the
// length, then copies src's elements in. Evaluation order: a, lo, hi, src.
def gen_sliceassign(st: EmitSt, node: SliceAssign) -> EmitSt {
    let at = infer(st, node.arr);
    st = gen_slice_bounds(st, node.arr, node.lo, node.hi);
    st = gen_as(st, node.v, at);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = emit_push_imm(st, arr_elem_bytes(at));
    st = gen_runtime_call(st, "y_arr_setslice", 40);
    emit_insn(st, insn.F_XOR_R_R, insn.R_RAX, 32, insn.R_RAX, 32, 0, 0, 0)
};

// Whether an array of this element type can hold a reference. A long, int,
// bool or float element cannot, and neither can a packed [byte], so the
// collector may skip the data block's payload (y_alloc_pf's bit 2).
def elem_pf(t: Type) -> bool {
    t.k == K.tlong || t.k == K.tbool || t.k == K.tf32 || t.k == K.tfloat || t.k == K.tbyte || t.k == K.tint || types.is_value_record(t)
};

// The array header is in %rax: mark the block its data pointer names as
// pointer-free. The header keeps the data pointer in word 2, and that block's
// own header word (the one before its payload) carries the flags, so bit 2 is
// where y_gc_drain looks. Only for element types that cannot hold a reference.
def mark_pf_arr(st: EmitSt, t: Type) -> EmitSt {
    if (elem_pf(t)) {
        // A nonzero front means data is an interior pointer. Its original
        // allocation has already been marked; growth resets front to zero.
        let skip = next_loc(st)
        st = emit_insn(st, insn.F_MOV_D_R, insn.R_RAX, -1, 1, 24, -1, insn.R_RCX, 64)
        st = emit_insn(st, insn.F_TEST_R_R, insn.R_RCX, 64, insn.R_RCX, 64, 0, 0, 0)
        st = emit_insn(st, insn.F_JNZ_L, skip, 0, 0, 0, 0, 0, 0)
        st = emit_insn(st, insn.F_MOV_D_R, insn.R_RAX, -1, 1, 16, -1, insn.R_RDX, 64)
        st = emit_insn(st, insn.F_OR_I_D, 4, insn.R_RDX, -1, 1, -8, -1, 0)
        emit_label(st, skip)
    } else {
        st
    }
};

def gen_arr_insert_method(st: EmitSt, node: Call) -> EmitSt {
    let dot = node.callee as Dot;
    let elem = arr_elem_of(infer(st, dot.obj));
    let esz = elem_bytes(elem);
    let args: [Node] = node.args;
    st = gen_push_value(st, dot.obj);
    st = gen_push_value(st, args[0]);
    st = view_pack(gen_as(st, args[1], elem), elem);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = emit_push_imm(st, esz);
    st = gen_runtime_call(st, "y_arr_insert", 32);
    st = emit_insn(st, insn.F_XOR_R_R, insn.R_RAX, 32, insn.R_RAX, 32, 0, 0, 0);
    st
};

// Hoisted bodies are in the same order as the leading entries of st.fns.
// This lets a specialized generic or a named callback use the same proof
// as a literal. External functions have no body available here.

def fusion_scalar(t: Type) -> bool {
    t.k == K.tlong || t.k == K.tbool || t.k == K.tbyte || t.k == K.tint || t.k == K.tf32 || t.k == K.tfloat
}

// Fusion interleaves formerly separate passes. Only move total scalar
// expressions with no calls, allocation, writes or observable traps.
def fusion_expr(n: Node, params: [str]) -> bool {
    if n.k == K.id { return name_in(params, (n as Leaf).v) }
    if n.k == K.num || n.k == K.bool || n.k == K.char { return true }
    if n.k == K.un {
        let u = n as Un;
        return u.op in ["!", "-", "~"] && self(u.e, params)
    }
    if n.k != K.bin { return false }
    let b = n as Bin;
    if b.op == "/" || b.op == "%" {
        if imm_lit(b.r) <= 0 { return false }
    } else if !(b.op in ["+", "-", "*", "&", "|", "^", "==", "!=", "<", "<=", ">", ">=", "&&", "||"]) {
        return false
    }
    self(b.l, params) && self(b.r, params)
}

def fusion_callback(st: EmitSt, n: Node) -> Node {
    if n.k == K.id {
        let i = namemap_get(st.fns.ix, (n as Leaf).v);
        if i >= 0 && i < len(st.unit.array_defs) {
            if let some(trace) = st.unit.trace { trace.inline += (n as Leaf).v }
            return st.unit.array_defs[i].func
        }
    }
    n
}

// The consumer and each producer share one traversal. A filter can skip
// the rest of the body, so advance each index at entry to its own stage.
def array_fused(st: EmitSt, node: Call, q: ArrayLowerCtx) -> Node {
    let no: Node = { eid: 0, k: K.void, line: q.line, col: q.col };
    if hard.enabled(hard.OVERFLOW) || q.obj.k != K.call { return no }
    let stages: [Call] = [node];
    let src = q.obj;
    while src.k == K.call {
        let c = src as Call;
        if c.callee.k != K.dot { break }
        let d = c.callee as Dot;
        if d.key != "filter" && d.key != "map" { break }
        if len(c.args) != 1 { return no }
        stages += c;
        src = d.obj
    }
    if len(stages) < 2 { return no }
    let at = infer(st, src);
    if at.k != K.tarr && at.k != K.tarrfix { return no }
    let elem = arr_elem_type(at);
    if !fusion_scalar(elem) { return no }
    let reduce = (node.callee as Dot).key == "reduce";
    let ln = q.line;
    let cl = q.col;
    let arr = n_id(q.prefix + "arr", ln, cl);
    let i = n_id(q.prefix + "i", ln, cl);
    let out = n_id(q.prefix + "out", ln, cl);
    let zero = n_num("0", ln, cl);
    let one = n_num("1", ln, cl);
    let init: Node = { eid: 0, k: K.array, elems: [], line: ln, col: cl };
    if reduce {
        init = node.args[1];
        if !fusion_scalar(q.result) || !(init.k == K.id || fusion_expr(init, [])) { return no }
    }
    let setup: [Node] = [n_decl_typ(arr.v, src, at, ln, cl), n_decl_typ(out.v, init, q.result, ln, cl),
        n_decl(i.v, zero, ln, cl)];
    let value = n_id(q.prefix + "el", ln, cl);
    let body: [Node] = [n_decl_typ(value.v, n_idx(arr, i, ln, cl), elem, ln, cl)];
    let j = len(stages);
    while j > 0 {
        j--;
        let stage = stages[j];
        let key = (stage.callee as Dot).key;
        let fn = fusion_callback(st, stage.args[0]);
        let signature = infer(st, stage.args[0]);
        if signature.k != K.tfunc { return no }
        let ft = signature as TFunc;
        if !fusion_scalar(ft.ret) || !ft.args.all(t => fusion_scalar(t)) { return no }
        let stage_expr = no;
        let f_params: [str] = [];
        if (fn.k == K.func) {
            let f = fn as Func;
            if f.label != "" || f.body.k != K.block || len(f.params) > 2 { return no }
            let stmts = (f.body as Block).stmts;
            if (len(stmts) == 1 && fusion_expr(stmts[0], f.params)) {
                stage_expr = stmts[0];
                f_params = f.params;
            }
        }
        let first = j == len(stages) - 1;
        let idx = i;
        let indexed = key != "reduce" && len(ft.args) == 2;
        if !first && indexed {
            idx = n_id(q.prefix + "idx" + j as str, ln, cl);
            setup += n_decl(idx.v, zero, ln, cl)
        }
        let args = key == "reduce" ? args2(out, value) : args2(value, idx);
        if (stage_expr.k == K.void) {
            // Named pure+total callback: call it directly inside the fused loop.
            if (stage.args[0].k != K.id) { return no };
            let cname = (stage.args[0] as Leaf).v;
            let pt_need = parser.P_PURE | parser.P_TOTAL;
            if ((lifetime.life_promises(cname) & pt_need) != pt_need) { return no };
            // The counter advances before a filter can continue. Capture
            // the current index just as the inlined parameter binding does.
            if indexed {
                let current = q.prefix + "current" + j as str;
                body += n_decl(current, idx, ln, cl);
                args[1] = n_id(current, ln, cl)
            }
            let cargs: [Node] = [];
            for ai in 0..len(ft.args) { cargs += args[ai]; };
            let empty_order: [long] = [];
            let empty_names: [str] = [];
            let call_node: Call = { eid: 0, k: K.call, callee: stage.args[0], args: cargs, names: empty_names, order: empty_order, line: ln, col: cl };
            stage_expr = call_node;
        } else {
            // Use typed bindings to preserve argument conversions, including
            // byte promotion. Renaming has made the parameter names unique.
            for p in 0..len(f_params) { body += n_decl_typ(f_params[p], args[p], ft.args[p], ln, cl) }
        }
        if first || indexed {
            body += n_assign(idx.v, n_bin("+", idx, one, ln, cl), ln, cl)
        }
        if key == "filter" {
            let skip: Node = { eid: 0, k: K.kw_continue, v: "", line: ln, col: cl };
            let reject: Node = { eid: 0, k: K.un, op: "!", e: stage_expr, line: ln, col: cl };
            body += n_if(reject, skip, no, ln, cl)
        } else if key == "map" {
            value = n_id(q.prefix + "v" + j as str, ln, cl);
            body += n_decl_typ(value.v, stage_expr, ft.ret, ln, cl)
        } else {
            body += n_assign(out.v, stage_expr, ln, cl)
        }
    }
    if !reduce { body += { eid: 0, k: K.opassign, op: "+", tgt: out, v: value, line: ln, col: cl } }
    let cond = n_bin("<", i, n_call1("len", arr, ln, cl), ln, cl);
    setup += n_while(cond, block_of(body, ln, cl), ln, cl);
    setup += out;
    block_of(setup, ln, cl)
}

def gen_arr_method(st: EmitSt, node: Call) -> EmitSt {
    let dot = node.callee as Dot;
    let key = dot.key;
    if (key == "insert") { return gen_arr_insert_method(st, node); };
    let at = infer(st, dot.obj);
    let ft = normtype({ k: K.tnone });
    if (key in ["foreach", "map", "filter", "all", "some", "find", "reduce", "sort", "sorted"]) { ft = infer(st, node.args[0]); };
    let nargs = 0;
    if (ft.k == K.tfunc) { let f = ft as TFunc; nargs = len(f.args); };
    let elem = arr_elem_type(at);
    let arr = normtype({ k: K.tarr, of: elem });
    let result = infer(st, node);
    let fresh = next_uid(st);
    st = fresh.st;
    let q: ArrayLowerCtx = { prefix: "~arr" + fresh.uid as str + "_", line: node.line, col: node.col,
        obj: dot.obj, args: node.args, arr: arr, ft: ft, result: result, elem: elem, esz: elem_bytes(elem) };
    if key == "filter" || key == "map" || key == "reduce" {
        let fused = array_fused(st, node, q);
        if fused.k != K.void { return gen(st, fused) }
    }
    gen(st, array_lower(key, nargs, q))
};

// Unboxed/no-alloc lowering for `arr.pop()!`, `arr.shift()!`, `arr.deq()!`,
// `arr.peek()!`, `is_some(arr.peek())`, and discarded `arr.pop();` etc.
def gen_arr_opt_method(st: EmitSt, node: Call, mode: str) -> EmitSt {
    let dot = node.callee as Dot;
    let key = dot.key;
    let ln = node.line;
    let cl = node.col;
    let at = infer(st, dot.obj);
    let elem = arr_elem_type(at);
    let esz = elem_bytes(elem);
    let is_front = key == "shift" || key == "deq";
    let is_peek = key == "peek";
    let r = next_uid(st);
    st = r.st;
    let t = "y_ao" + r.uid as str;
    let arr: Node = n_id(t + "a", ln, cl);
    let end: Node = n_id(t + "e", ln, cl);
    let pt: Type = normtype({ k: K.tptr, to: normtype({ k: K.tlong }) });
    let ptr_word = (hdr: Node, off: str) => {
        let p: Node = n_call1("ptr_from", n_bin("+", n_call1("ptr_addr", hdr, ln, cl), n_num(off, ln, cl), ln, cl), ln, cl);
        { eid: 0, k: K.narrow, e: p, typ: pt, line: ln, col: cl }
    };
    let deref_n = (p: Node) => { { eid: 0, k: K.deref, e: p, line: ln, col: cl } };
    let store_n = (p: Node, v: Node) => { { eid: 0, k: K.store, p: p, v: v, line: ln, col: cl } };
    let sts: [Node] = [];
    sts += n_decl_typ(t + "a", dot.obj, at, ln, cl);
    if (mode == "drop" && is_peek) {
        sts += n_num("0", ln, cl);
        return gen(st, block_of(sts, ln, cl));
    };
    if (mode == "has" && is_peek) {
        sts += n_bin(">", n_call1("len", arr, ln, cl), n_num("0", ln, cl), ln, cl);
        return gen(st, block_of(sts, ln, cl));
    };
    let mut_body: [Node] = [];
    mut_body += n_decl(t + "e", n_bin("-", n_call1("len", arr, ln, cl), n_num("1", ln, cl), ln, cl), ln, cl);
    let out_id: Node = n_id(t + "v", ln, cl);
    if (mode == "val") {
        let idx: Node = is_front ? n_num("0", ln, cl) : end;
        mut_body += n_decl_typ(t + "v", n_idx(arr, idx, ln, cl), elem, ln, cl);
    };
    if (!is_peek) {
        let hdr: Node = { eid: 0, k: K.narrow, e: arr, typ: pt, line: ln, col: cl };
        mut_body += n_decl_typ(t + "h", hdr, pt, ln, cl);
        let hv: Node = n_id(t + "h", ln, cl);
        mut_body += store_n(hv, end);
        if (is_front) {
            mut_body += n_decl_typ(t + "c", ptr_word(hv, "8"), pt, ln, cl);
            mut_body += store_n(n_id(t + "c", ln, cl), n_bin("-", deref_n(n_id(t + "c", ln, cl)), n_num("1", ln, cl), ln, cl));
            mut_body += n_decl_typ(t + "d", ptr_word(hv, "16"), pt, ln, cl);
            if (esz == 8) {
                let slot: Node = { eid: 0, k: K.narrow, e: n_call1("ptr_from", deref_n(n_id(t + "d", ln, cl)), ln, cl), typ: pt, line: ln, col: cl };
                mut_body += store_n(slot, n_num("0", ln, cl));
            };
            mut_body += store_n(n_id(t + "d", ln, cl), n_bin("+", deref_n(n_id(t + "d", ln, cl)), n_num(esz as str, ln, cl), ln, cl));
            mut_body += n_decl_typ(t + "f", ptr_word(hv, "24"), pt, ln, cl);
            mut_body += store_n(n_id(t + "f", ln, cl), n_bin("+", deref_n(n_id(t + "f", ln, cl)), n_num("1", ln, cl), ln, cl));
        } else if (esz == 8) {
            mut_body += n_zero_slot(arr, end, ln, cl);
        };
    };
    if (mode == "val") {
        let miss: [Node] = [];
        miss += n_call1("unwrap", n_id("none", ln, cl), ln, cl);
        let ok: [Node] = [];
        ok += n_num("0", ln, cl);
        sts += n_if(n_bin("==", n_call1("len", arr, ln, cl), n_num("0", ln, cl), ln, cl), block_of(miss, ln, cl), block_of(ok, ln, cl), ln, cl);
        mut_body += out_id;
        sts += block_of(mut_body, ln, cl);
    } else if (mode == "has") {
        let empty_b: [Node] = [];
        empty_b += n_num("0", ln, cl);
        mut_body += n_num("1", ln, cl);
        sts += n_if(n_bin(">", n_call1("len", arr, ln, cl), n_num("0", ln, cl), ln, cl), block_of(mut_body, ln, cl), block_of(empty_b, ln, cl), ln, cl);
        sts[len(sts) - 1] = n_bin("!=", sts[len(sts) - 1], n_num("0", ln, cl), ln, cl);
    } else {
        let empty_b: [Node] = [];
        empty_b += n_num("0", ln, cl);
        mut_body += n_num("0", ln, cl);
        sts += n_if(n_bin(">", n_call1("len", arr, ln, cl), n_num("0", ln, cl), ln, cl), block_of(mut_body, ln, cl), block_of(empty_b, ln, cl), ln, cl);
    };
    gen(st, block_of(sts, ln, cl))
};

def gen_method(st: EmitSt, node: Call) -> EmitSt {
    let mcal = node.callee as Dot;
    let mobj = mcal.obj;
    let sm = types.str_method(mcal.key);
    let margs: [Node] = node.args;
    let args: [Node] = [];
    if (!sm.last) { args += mobj; };
    margs.foreach((e) => {
        args += e;
    });
    if (len(margs) < len(sm.params)) {
        let want: Type = sm.params[len(margs)];
        if (want.k == K.tlong) {
            args += n_num(sm.dflt, node.line, node.col);
        } else {
            args += n_str(sm.dflt, node.line, node.col);
        };
    };
    if (sm.last) { args += mobj; };
    let fname = sm.fn;
    if (len(runtime_base(fname)) > 0) {
        st = gen_push_args(st, args);
        gen_runtime_call(st, fname, len(args) * 8)
    } else {
        gen_call(st, { eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: fname, line: node.line, col: node.col }, args: args, names: [], order: [], line: node.line, col: node.col })
    }
};

// `x :: a` -- cons: a NEW array with x prepended as exactly ONE element
// (types.y typeof_cons keeps even array-typed elements whole).
def gen_cons(st: EmitSt, node: Bin) -> EmitSt {
    let ln = node.line;
    let cl = node.col;
    let crt = infer(st, node.r);
    let cesz = arr_elem_bytes(crt);
    st = gen_array_esz(st, ({ eid: 0, k: K.array, elems: args1(node.l), line: ln, col: cl }), cesz, store_elem_type(crt, cesz));
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = gen_push_value(st, node.r);
    st = emit_push_imm(st, cesz);
    st = gen_runtime_call(st, "y_arr_cat", 24);
    mark_pf_arr(st, crt)
};

def gen_cat_conv(st: EmitSt, node: Bin, lt: Type) -> EmitSt {
    let ln = node.line;
    let cl = node.col;
    let r = next_uid(st);
    st = r.st;
    let t1 = "$mt" + r.uid as str;
    let noelems: [Node] = [];
    let da: Decl = { eid: 0, k: K.decl, kind: "let", typ: normtype({ k: K.tnone }), name: t1 + "l", v: node.l, line: ln, col: cl, nline: ln, ncol: cl };
    let db: Decl = { eid: 0, k: K.decl, kind: "let", typ: normtype({ k: K.tnone }), name: t1 + "r", v: node.r, line: ln, col: cl, nline: ln, ncol: cl };
    let arr_type = lt as ArrTy;
    let dc: Decl = { eid: 0, k: K.decl, kind: "let", typ: type_node({ k: K.tarr, of: arr_type.of }), name: t1 + "c", v: { eid: 0, k: K.array, elems: noelems, line: ln, col: cl }, line: ln, col: cl, nline: ln, ncol: cl };
    let pa: OpAssign = { eid: 0, k: K.opassign, tgt: n_id(t1 + "c", ln, cl), op: "+", v: n_id(t1 + "l", ln, cl), line: ln, col: cl };
    let pb: OpAssign = { eid: 0, k: K.opassign, tgt: n_id(t1 + "c", ln, cl), op: "+", v: n_id(t1 + "r", ln, cl), line: ln, col: cl };
    let panode: Node = pa;
    let pbnode: Node = pb;
    gen(st, block6(da, db, dc, panode, pbnode, n_id(t1 + "c", ln, cl), ln, cl))
};

def gen_cat_arr(st: EmitSt, node: Bin, lt: Type, rt: Type) -> EmitSt {
    let ln = node.line;
    let cl = node.col;
    let lk: long = lt.k;
    let rk: long = rt.k;
    let lisarr = lk == K.tarr || lk == K.tarrfix;
    let risarr = rk == K.tarr || rk == K.tarrfix;
    let how = "elem";
    if (lisarr && risarr) { how = types.arr_plus_kind(lt, rt); };
    if (how == "cat") {
        let la = lt as ArrTy;
        let ra = rt as ArrTy;
        if (!types.teq(la.of, ra.of)) {
            return gen_cat_conv(st, node, lt);
        };
    };
    let larr = lisarr && how != "prepend";
    let esz = 8;
    let ety: Type = { k: K.tnone };
    if (larr) {
        esz = arr_elem_bytes(lt);
        ety = store_elem_type(lt, esz);
    } else {
        esz = arr_elem_bytes(rt);
        ety = store_elem_type(rt, esz);
    };
    let one = { eid: 0, k: K.array, elems: args1(node.r), line: ln, col: cl };
    if (!(larr)) {
        one = { eid: 0, k: K.array, elems: args1(node.l), line: ln, col: cl };
    };
    if (larr) {
        st = gen_push_value(st, node.l);
        st = how == "cat" ? gen(st, node.r) : gen_array_esz(st, one, esz, ety);
    } else {
        st = gen_array_esz(st, one, esz, ety);
        st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
        st = gen(st, node.r);
    };
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = emit_push_imm(st, esz);
    st = gen_runtime_call(st, "y_arr_cat", 24);
    mark_pf_arr(st, ety)
};

// Heap-array fill: the header is in %rdx, the fill value in %rax. Writes
// data[i] for i = n-1 .. 0 (data starts at header+16).
def gen_fill_heap(st: EmitSt, n: long, esz: long) -> EmitSt {
    if (n == 0) {
        st
    } else {
        let r = next_loc(st);
        st = emit_insn(st, insn.F_MOV_R_R, insn.R_RDX, 64, insn.R_R10, 64, 0, 0, 0);
        st = emit_insn(st, insn.F_MOV_R_R, insn.R_RAX, 64, insn.R_RDX, 64, 0, 0, 0);
        st = emit_insn(st, insn.F_MOV_I_R, n, insn.R_RCX, 64, 0, 0, 0, 0);
        st = emit_label(st, r);
        st = emit_insn(st, insn.F_DEC_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
        st = elem_store_rdx(st, esz, insn.R_R10, insn.R_RCX);
        if esz > 8 { st = emit_insn(st, insn.F_TEST_R_R, insn.R_RCX, 64, insn.R_RCX, 64, 0, 0, 0); }
        st = emit_insn(st, insn.F_JNZ_L, r, 0, 0, 0, 0, 0, 0);
        st = emit_insn(st, insn.F_MOV_R_R, insn.R_R10, 64, insn.R_RDX, 64, 0, 0, 0);
        st
    }
};

// [v; n] as a first-class expression: allocate a heap header
// {len, cap, data...}, fill every slot with v, leave the address in %rax.
// Usable anywhere (let, assign, call argument, return), not just `let`.
def gen_arrrep(st: EmitSt, node: ArrRep) -> EmitSt {
    let t = infer(st, node.v);
    gen_arrrep_esz(st, node, elem_bytes(t), t)
};

// Same, with the element width supplied by the declaration (`let b:
// [byte; 4] = [0; 4]` — the literal's own elements infer as long), and
// `ety` the element type the fill value converts to (store_elem_type).
def gen_arrrep_esz(st: EmitSt, node: ArrRep, esz: long, ety: Type, local: bool = false) -> EmitSt {
    let n = node.n;
    st = view_pack(gen_as(st, node.v, ety), ety);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = reserve_array(st, n, esz, insn.R_RDX, local, node.eid in st.unit.checked.group_scratch);
    st = emit_insn(st, insn.F_MOV_I_0, n, insn.R_RAX, -1, 1, -1, -1, 0);
    st = emit_insn(st, insn.F_MOV_I_D, n, insn.R_RAX, -1, 1, 8, -1, 0);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RDX, 64, insn.R_RAX, -1, 1, 16, -1);
    st = emit_insn(st, insn.F_MOV_R_R, insn.R_RAX, 64, insn.R_RDX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_POP_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = gen_fill_heap(st, n, esz);
    emit_insn(st, insn.F_MOV_R_R, insn.R_RDX, 64, insn.R_RAX, 64, 0, 0, 0)
};

def gen_map_repr_rax(st: EmitSt, t: Type, path: [Type]) -> EmitSt {
    let moff = (st.slots + st.temp + 1) * -8;
    let aoff = (st.slots + st.temp + 2) * -8;
    let ioff = (st.slots + st.temp + 3) * -8;
    let koff = (st.slots + st.temp + 4) * -8;
    st = st_temp(st, st.temp + 4);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, moff, -1);
    st = gen_str_const(st, "{");
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, aoff, -1);
    st = emit_zero_slot(st, ioff);
    let r1 = next_loc(st);
    let r2 = next_loc(st);
    let r3 = next_loc(st);
    let map = t as TMap;
    st = emit_label(st, r1);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, moff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RDX, -1, 1, 8, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_0_R, insn.R_RDX, -1, 1, -1, -1, insn.R_RCX, 64);
    st = emit_slot_bound(st, ioff, r2);
    st = emit_jz(st, r3);
    st = gen_acc_cat_slot(st, aoff, ", ");
    st = emit_label(st, r3);
    // the key, quoted when it is a str
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, moff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RDX, -1, 1, 8, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, ioff, -1, insn.R_RCX, 64);
    st = elem_load(st, map.key, insn.R_RDX, insn.R_RCX, insn.R_RAX);
    if (map.key.k == K.tstr) {
        // The key goes to a slot first: appending the opening quote is a call
        // that leaves its result in %rax, so a key still living there would be
        // appended twice over instead.
        st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, koff, -1);
        st = gen_acc_cat_slot(st, aoff, "\"");
        st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, koff, -1, insn.R_RAX, 64);
        st = gen_acc_cat_rax(st, aoff);
        st = gen_acc_cat_slot(st, aoff, "\"");
    } else {
        st = gen_val_tostr_rax(st, map.key, path + t);
        st = gen_acc_cat_rax(st, aoff);
    };
    st = gen_acc_cat_slot(st, aoff, ": ");
    // the value
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, moff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RDX, -1, 1, 16, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, ioff, -1, insn.R_RCX, 64);
    st = elem_load(st, map.of, insn.R_RDX, insn.R_RCX, insn.R_RAX);
    st = gen_val_tostr_rax(st, map.of, path + t);
    st = gen_acc_cat_rax(st, aoff);
    // the counter in place: one instruction, not a load, an inc and a store
    st = emit_loop_next(st, ioff, r1);
    st = emit_label(st, r2);
    st = gen_acc_cat_slot(st, aoff, "}");
    emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, aoff, -1, insn.R_RAX, 64)
};

// Array header in %rax -> "[e0, e1, ...]" in %rax, the same form `as str`
// gives. Slots: [src][acc][i].
def gen_arr_tostr_rax(st: EmitSt, elty: Type, path: [Type]) -> EmitSt {
    let soff = (st.slots + st.temp + 1) * -8;
    let aoff = (st.slots + st.temp + 2) * -8;
    let ioff = (st.slots + st.temp + 3) * -8;
    st = st_temp(st, st.temp + 3);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, soff, -1);
    st = gen_str_const(st, "[");
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, aoff, -1);
    st = emit_zero_slot(st, ioff);
    let r1 = next_loc(st);
    let r2 = next_loc(st);
    let r3 = next_loc(st);
    st = emit_label(st, r1);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, soff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_0_R, insn.R_RDX, -1, 1, -1, -1, insn.R_RCX, 64);
    st = emit_slot_bound(st, ioff, r2);
    st = emit_jz(st, r3);
    st = gen_acc_cat_slot(st, aoff, ", ");
    st = emit_label(st, r3);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, soff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, ioff, -1, insn.R_RCX, 64);
    st = elem_load(st, elty, insn.R_RDX, insn.R_RCX, insn.R_RAX);
    st = gen_val_tostr_rax(st, elty, path);
    st = emit_insn(st, insn.F_MOV_R_R, insn.R_RAX, 64, insn.R_RDX, 64, 0, 0, 0);
    st = emit_push_slot(st, aoff);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RDX, 64, 0, 0, 0, 0, 0);
    st = gen_runtime_call(st, "y_str_cat", 16);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, aoff, -1);
    // the counter in place: one instruction, not a load, an inc and a store
    st = emit_loop_next(st, ioff, r1);
    st = emit_label(st, r2);
    st = gen_acc_cat_slot(st, aoff, "]");
    emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, aoff, -1, insn.R_RAX, 64)
};

// slot(%rbp) = slot(%rbp) + <constant>.

def elem_load(st: EmitSt, elem: Type, base: long, idx: long, dst: long) -> EmitSt {
    st = emit_insn(st, insn.F_MOV_D_R, base, -1, 1, 16, -1, dst, 64);
    if types.inline_value(elem) {
        // A view element is stored inline. Take a snapshot so replacing
        // this slot cannot redirect a previously read view.
        st = emit_insn(st, insn.F_MOV_I_R, elem_bytes(elem), insn.R_R8, 64, 0, 0, 0, 0);
        st = emit_insn(st, insn.F_IMUL_R_R, idx, 64, insn.R_R8, 64, 0, 0, 0);
        st = emit_insn(st, insn.F_ADD_R_R, dst, 64, insn.R_R8, 64, 0, 0, 0);
        st = inline_space(st, elem_bytes(elem));
        for i in 0..(elem_bytes(elem) / 8) {
            st = view_load(st, insn.R_R8, 8 * i, insn.R_RDI);
            st = view_store(st, insn.R_RDI, insn.R_RAX, 8 * i);
        }
        if elem.k == K.tunion { st = view_unpack(st, elem) }
        return emit_insn(st, insn.F_MOV_R_R, insn.R_RAX, 64, dst, 64, 0, 0, 0)
    }
    let width = types.int_width(elem);
    let op = insn.F_MOV_M_R;
    if (width == 8) { op = insn.F_MOVZBQ_M_R; }
    else if (width == -8) { op = insn.F_MOVSBQ_M_R; }
    else if (width == 16) { op = insn.F_MOVZWQ_M_R; }
    else if (width == -16) { op = insn.F_MOVSWQ_M_R; }
    else if (width == 32 || elem.k == K.tf32) { op = insn.F_MOVL_M_R; }
    else if (width == -32) { op = insn.F_MOVSLQ_M_R; };
    emit_insn(st, op, dst, idx, elem_bytes(elem), 0, -1, dst, width == 32 || elem.k == K.tf32 ? 32 : 64)
};

def elem_store(st: EmitSt, esz: long, base: long, idx: long, offset: long, src: long) -> EmitSt {
    if esz > 8 {
        if idx != -1 {
            st = emit_insn(st, insn.F_MOV_I_R, esz, insn.R_R8, 64, 0, 0, 0, 0);
            st = emit_insn(st, insn.F_IMUL_R_R, idx, 64, insn.R_R8, 64, 0, 0, 0);
            st = emit_insn(st, insn.F_ADD_R_R, base, 64, insn.R_R8, 64, 0, 0, 0);
            base = insn.R_R8;
        }
        for i in 0..(esz / 8) {
            st = view_load(st, src, i * 8, insn.R_RDI);
            st = view_store(st, insn.R_RDI, base, offset + i * 8);
        }
        return st
    }
    let op = insn.F_MOV_R_M;
    if (esz == 1) { op = insn.F_MOVB_R_M; }
    else if (esz == 2) { op = insn.F_MOVW_R_M; }
    else if (esz == 4) { op = insn.F_MOVL_R_M; };
    emit_insn(st, op, src, 8 * esz, base, idx, idx == -1 ? 1 : esz, offset, -1)
};

def elem_store_rdx(st: EmitSt, esz: long, base: long, idx: long) -> EmitSt {
    st = emit_insn(st, insn.F_MOV_D_R, base, -1, 1, 16, -1, insn.R_R11, 64);
    elem_store(st, esz, insn.R_R11, idx, 0, insn.R_RDX)
};

// Return the header in rax and data in dr. A frame array has no
// allocator metadata before its data, so it must never receive a GC mark.
def reserve_array(st: EmitSt, n: long, esz: long, dr: long, local: bool, scratch: bool = false) -> EmitSt {
    let size = arr_header_size() + arr_alloc_size(esz, n);
    // Kernel scratch is compiler-owned, nonescaping and separately
    // bounded by gpu_host. Do not enlarge ordinary frame promotion.
    if scratch || (local && n >= 0 && n <= frame_object_max() && frame_fits(st, size)) {
        st = scratch ? inline_space(st, size) : reserve_object(st, size, true);
        st = emit_insn(st, insn.F_MOV_I_D, 0, insn.R_RAX, -1, 1, 24, -1, 0);
        return emit_insn(st, insn.F_LEA_D_R, insn.R_RAX, -1, 1, arr_header_size(), -1, dr, 64)
    }
    st = emit_insn(st, insn.F_MOV_I_R, arr_alloc_size(esz, n), insn.R_RDI, 64, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_CALL_L, lbl_new("y_alloc"), 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_I_R, arr_header_size(), insn.R_RDI, 64, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_CALL_L, lbl_new("y_alloc"), 0, 0, 0, 0, 0, 0);
    emit_insn(st, insn.F_POP_R, dr, 64, 0, 0, 0, 0, 0)
}

def arr_alloc_size(esz: long, n: long) -> long {
    let b = n * esz;
    if (b < 8) { 8 } else { b }
};

// Bytes to allocate for the header itself: {len, cap, data, front}.
def arr_header_size() -> long {
    32
};

// map$keys / map$vals / map$boxes / map$zidx / map$dead / map$live: internal
// slot reads on a map record {boxes@0, keys@8, vals@16, zidx@24, zzdead@32, zzlive@40}.
def gen_map_field(st: EmitSt, node: Call, name: str) -> EmitSt {
    let args: [Node] = node.args;
    st = gen(st, args[0]);
    let slot = 0;
    if (name == "map$keys") { slot = 1 }
    else if (name == "map$vals") { slot = 2 }
    else if (name == "map$zidx") { slot = 3 }
    else if (name == "map$dead") { slot = 4 }
    else if (name == "map$live") { slot = 5 };
    gen_slot_move(st, slot, false)
};

def gen_map_setlive(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let ln = node.line;
    let cl = node.col;
    let pt: Type = normtype({ k: K.tptr, to: normtype({ k: K.tlong }) });
    let addr: Node = n_bin("+", n_call1("ptr_addr", args[0], ln, cl), n_num("40", ln, cl), ln, cl);
    let ptr: Node = n_call1("ptr_from", addr, ln, cl);
    let store_n: Node = { eid: 0, k: K.store, p: { eid: 0, k: K.narrow, e: ptr, typ: pt, line: ln, col: cl }, v: args[1], line: ln, col: cl };
    gen(st, store_n)
};

// Whether a map keyed by kt carries the hash index (zidx): str, long and float
// keys. A byte or bool key has at most 256 or 2 distinct values, which the
// inline scan covers in a few compares; those maps stay on it.
def map_key_of(t: Type) -> Type {
    let mt = unfold(t) as TMap;
    mt.key
};

def map_hashed(kt: Type) -> bool {
    let k: long = unfold(kt).k;
    k == K.tstr || k == K.tlong || k == K.tfloat
};

// The runtime probe/index helpers for a hashed key type.
def map_helper(kt: Type, what: str) -> str {
    let k: long = unfold(kt).k;
    if (k == K.tstr) { "y_map_" + what + "_str" }
    else if (k == K.tfloat) { "y_map_" + what + "_float" }
    else { "y_map_" + what + "_long" }
};

// map$find(m, k): the entry index of key k in map m, or len(m) when absent.
// The runtime helper (rt.y) probes the hash index once the map has one and
// scans the keys before that.
def gen_map_find(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let m = args[0];
    let ln = node.line;
    let cl = node.col;
    let mt = unfold(infer(st, m)) as TMap;
    let pushed: [Node] = [];
    pushed += map_field(m, "keys", ln, cl);
    pushed += map_field(m, "zidx", ln, cl);
    pushed += args[1];
    st = gen_push_args(st, pushed);
    gen_runtime_call(st, map_helper(mt.key, "find"), 24)
};

// map$del(m, k): mark tombstone in zidx if present and return entry index (or len(keys)).
def gen_map_del(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let m = args[0];
    let ln = node.line;
    let cl = node.col;
    let mt = unfold(infer(st, m)) as TMap;
    let pushed: [Node] = [];
    pushed += map_field(m, "keys", ln, cl);
    pushed += map_field(m, "zidx", ln, cl);
    pushed += args[1];
    st = gen_push_args(st, pushed);
    gen_runtime_call(st, map_helper(mt.key, "del"), 24)
};

// map$note(m): keep the hash index in step after a key was pushed.
def gen_map_note(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let m = args[0];
    let ln = node.line;
    let cl = node.col;
    let mt = unfold(infer(st, m)) as TMap;
    let pushed: [Node] = [];
    pushed += map_field(m, "keys", ln, cl);
    pushed += map_field(m, "zidx", ln, cl);
    st = gen_push_args(st, pushed);
    gen_runtime_call(st, map_helper(mt.key, "note"), 16)
};

// map$reindex(m): rebuild zidx after compacting keys/vals/boxes in place.
def gen_map_reindex(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let m = args[0];
    let ln = node.line;
    let cl = node.col;
    let mt = unfold(infer(st, m)) as TMap;
    let pushed: [Node] = [];
    pushed += map_field(m, "keys", ln, cl);
    pushed += map_field(m, "zidx", ln, cl);
    st = gen_push_args(st, pushed);
    gen_runtime_call(st, map_helper(mt.key, "reindex"), 16)
};

// Heap array literal [v, ...]: a data block of arr_alloc_size(esz, n) and a
// separate arr_header_size() header {len, cap, data}; the values are stored
// into the data block through the header's pointer. The header address (an
// 8-byte value like any other) is the expression value.
def gen_array(st: EmitSt, node: ArrLit) -> EmitSt {
    let at = infer(st, node);
    let gsz = arr_elem_bytes(at);
    gen_array_esz(st, node, gsz, store_elem_type(at, gsz))
};

def gen_array_esz(st: EmitSt, node: ArrLit, esz: long, ety: Type, local: bool = false, append_done: long = -1) -> EmitSt {
    let elems: [Node] = node.elems;
    let ek = ety.k;
    let imms: [long] = [];
    foreach (e in elems) {
        let im = if (ek == K.tlong || ek == K.tbyte || ek == K.tbool) { rec_leaf_imm(e) } else { -1 };
        imms += im;
        if (im < 0) {
            st = view_pack(gen_as(st, e, ety), ety);
            st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
        };
    };
    // All side effects have run and the destination is still rooted below
    // the staged words. Only now is it safe to read its length and capacity.
    if append_done >= 0 { st = append_in_place(st, esz, append_done, [], imms) }
    let n = len(elems);
    let dr = n > 0 ? insn.R_R11 : insn.R_RDX;
    let depth = st.slots;
    st = reserve_array(st, n, esz, dr, local);
    // elem_store consumes the staged elements without touching rax. Keep
    // the header there. As for the front field, only a frame header needs
    // explicit zeroes: y_alloc returns zeroed memory even on reuse.
    let heap_header = depth == st.slots
    if n != 0 || !heap_header {
        st = emit_insn(st, insn.F_MOV_I_0, n, insn.R_RAX, -1, 1, -1, -1, 0);
        st = emit_insn(st, insn.F_MOV_I_D, n, insn.R_RAX, -1, 1, 8, -1, 0);
    }
    st = emit_insn(st, insn.F_MOV_R_D, dr, 64, insn.R_RAX, -1, 1, 16, -1);
    let k = n - 1;
    while (k >= 0) {
        let im = imms[k];
        if (im >= 0) {
            st = esz == 1 ? emit_insn(st, insn.F_MOVB_I_D, im, insn.R_R11, -1, 1, k, -1, 0)
                : emit_insn(st, insn.F_MOV_I_D, im, insn.R_R11, -1, 1, k * 8, -1, 0);
        } else {
            st = emit_insn(st, insn.F_POP_R, insn.R_RDX, 64, 0, 0, 0, 0, 0);
            st = elem_store(st, esz, insn.R_R11, -1, k * esz, insn.R_RDX);
        };
        k = k - 1;
    };
    // pointer-free data: the block's own header word, bit 2 (mark_pf_arr)
    if (heap_header && elem_pf(ety)) { st = emit_insn(st, insn.F_OR_I_D, 4, dr, -1, 1, -8, -1, 0); };
    st
};

def gen_len(st: EmitSt, node: Call) -> EmitSt {
    let arg = node.args[0];
    if (arg.k == K.str || arg.k == K.bstr) {
        return emit_insn(st, insn.F_MOV_I_R, len((arg as Leaf).v), insn.R_RAX, 64, 0, 0, 0, 0);
    };
    let at = infer(st, arg);
    if (at.k == K.tmap) {
        return gen(st, map_field(arg, "live", node.line, node.col));
    };
    if (at.k == K.tset) {
        return gen(st, set_field(arg, "live", node.line, node.col));
    };
    // A global read keeps its initializer live at link time. Evaluate
    // other receivers as usual to preserve calls, traps and side effects.
    if (at.k == K.tarrfix && arg.k == K.id && !is_global_slot(env_find(st, (arg as Leaf).v))) {
        return emit_insn(st, insn.F_MOV_I_R, (at as TFix).n, insn.R_RAX, 64, 0, 0, 0, 0);
    };
    st = at.k == K.tstr && arg.k == K.id ? gen_id(st, arg as Leaf, true) : gen(st, arg);
    emit_insn(st, insn.F_MOV_0_R, insn.R_RAX, -1, 1, -1, -1, insn.R_RAX, 64)
};

// arr += v: Y calling convention straight into the prelude helper.
// Returns the (possibly reallocated) header — rebind it: `a += v`.
def gen_push(st: EmitSt, node: Call) -> EmitSt {
    let pargs: [Node] = node.args;
    let pat = infer(st, pargs[0]);
    let pesz = arr_elem_bytes(pat);
    let ptypes: [Type] = [];
    ptypes += type_node({ k: K.tnone });
    ptypes += store_elem_type(pat, pesz);
    st = gen_push_args_as(st, node, ptypes);
    if (pesz > 8 && ptypes[1].k == K.tunion) || (pesz == 8 && types.is_value_record(ptypes[1])) {
        st = view_pop(st, insn.R_RAX);
        st = view_push(view_pack(st, ptypes[1]), insn.R_RAX);
    }
    st = emit_push_imm(st, pesz);
    let name = pesz == 8 && elem_pf(arr_elem_of(pat)) ? "y_arr_push_pf" : "y_arr_push"
    gen_runtime_call(st, name, (len(node.args) * 8 + 8))
};

// A same-element bulk append consumes the slice synchronously. Keep the
// source rooted and pass y_arr_extend a temporary header pointing into it.
// Even for self-append the source ends at or before the old destination end.
def gen_extend_slice(st: EmitSt, dest: Node, s: Slice, stride: long) -> EmitSt {
    st = gen_push_value(st, dest);
    st = gen_slice_bounds(st, s.arr, s.lo, s.hi);
    st = emit_insn(st, insn.F_POP_R, insn.R_RDX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_POP_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_0_R, insn.R_RSP, -1, 1, -1, -1, insn.R_RAX, 64);
    // lo = max(0, lo), hi = min(len(src), hi). Compare before subtraction
    // so extreme, reversed bounds cannot overflow into a positive length.
    let low = next_loc(st);
    let high = next_loc(st);
    let done = next_loc(st);
    st = emit_insn(st, insn.F_CMP_I_R, 0, insn.R_RCX, 64, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_JGE_L, low, 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_XOR_R_R, insn.R_RCX, 32, insn.R_RCX, 32, 0, 0, 0);
    st = emit_label(st, low);
    st = emit_insn(st, insn.F_CMP_M_R, insn.R_RAX, -1, 1, 0, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_JLE_L, high, 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_0_R, insn.R_RAX, -1, 1, -1, -1, insn.R_RDX, 64);
    st = emit_label(st, high);
    st = emit_insn(st, insn.F_CMP_R_R, insn.R_RCX, 64, insn.R_RDX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_JLE_L, done, 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_SUB_R_R, insn.R_RCX, 64, insn.R_RDX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RAX, -1, 1, 16, -1, insn.R_RAX, 64);
    st = emit_insn(st, insn.F_LEA_M_R, insn.R_RAX, insn.R_RCX, stride, 0, -1, insn.R_RAX, 64);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RDX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RDX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_R_R, insn.R_RSP, 64, insn.R_RCX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RSP, -1, 1, 32, -1, insn.R_RAX, 64);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
    st = emit_push_imm(st, stride);
    st = gen_runtime_call(st, "y_arr_extend", 48);
    st = emit_label(st, done);
    st = emit_insn(st, insn.F_ADD_I_R, 8, insn.R_RSP, 64, 0, 0, 0, 0);
    emit_insn(st, insn.F_POP_R, insn.R_RAX, 64, 0, 0, 0, 0, 0)
}

const APPEND_REGS = [insn.R_RDX, insn.R_RSI, insn.R_RDI, insn.R_R8]
// A short run of plain frame loads needs neither a temporary array nor
// stack staging. Captures, conversions and arbitrary expressions instead
// use gen_array_esz's normal left-to-right evaluation.
def append_slots(st: EmitSt, dest: Node, elems: [Node], elem: Type) -> [long] {
    if dest.k != K.id { return [] }
    let receiver = env_find(st, (dest as Leaf).v)
    if !is_frame_slot(receiver) { return [] }
    let offsets = [receiver.off]
    for e in elems {
        if e.k != K.id { return [] }
        let slot = env_find(st, (e as Leaf).v)
        if !is_frame_slot(slot) || slot.typ.k != elem.k || !types.teq(slot.typ, elem) { return [] }
        offsets += slot.off
    }
    offsets
}

// Either the destination and inputs are all plain frame slots,
// or the destination and all non-immediate values are on the stack. Leave
// them intact on the growth edge for the usual y_arr_extend and GC marking.
def append_in_place(st: EmitSt, stride: long, done: long, slots: [long], imms: [long]) -> EmitSt {
    let grow = next_loc(st)
    let n = len(slots) ? len(slots) - 1 : len(imms)
    let staged = 0
    for im in imms { if im < 0 { staged++ } }
    st = emit_insn(st, insn.IR_SPEED, 0, 0, 0, 0, 0, 0, 0)
    st = len(slots) ? view_load(st, insn.R_RBP, slots[0], insn.R_RAX)
        : view_load(st, insn.R_RSP, staged * 8, insn.R_RAX)
    st = view_load(st, insn.R_RAX, 0, insn.R_RCX)
    st = emit_insn(st, insn.F_LEA_D_R, insn.R_RCX, -1, 1, n, -1, insn.R_R10, 64)
    st = emit_insn(st, insn.F_CMP_M_R, insn.R_RAX, -1, 1, 8, -1, insn.R_R10, 64)
    st = emit_insn(st, insn.F_JA_L, grow, 0, 0, 0, 0, 0, 0)
    st = view_load(st, insn.R_RAX, 16, insn.R_R11)
    // Load everything before the first store. A sized integer's unused
    // high bits are discarded by the same-width store, as in gen_array_esz.
    let regs = APPEND_REGS
    for i in 0..n {
        if len(slots) {
            st = view_load(st, insn.R_RBP, slots[i + 1], regs[i])
        } else {
            let j = n - 1 - i
            st = imms[j] < 0 ? view_pop(st, regs[j])
                : emit_insn(st, insn.F_MOV_I_R, imms[j], regs[j], 64, 0, 0, 0, 0)
        }
    }
    if len(imms) { st = view_pop(st, insn.R_RAX) }
    for i in 0..n { st = elem_store(st, stride, insn.R_R11, insn.R_RCX, i * stride, regs[i]) }
    st = view_store(st, insn.R_R10, insn.R_RAX, 0)
    st = emit_insn(st, insn.F_JMP_L, done, 0, 0, 0, 0, 0, 0)
    emit_label(st, grow)
}

// `arr += other` with one element type (gen_opassign_arr makes the call,
// a name no program can write): y_arr_extend appends other's elements in
// bulk.
def gen_push_all(st: EmitSt, node: Call) -> EmitSt {
    let pargs: [Node] = node.args;
    let dest = infer(st, pargs[0])
    let pesz = arr_elem_bytes(dest)
    let elem = arr_elem_of(dest)
    let done = -1
    if pargs[1].k == K.slice && pesz <= 8 {
        st = gen_extend_slice(st, pargs[0], pargs[1] as Slice, pesz)
    } else {
        // The extension consumes the literal synchronously; only its
        // elements, not its header or backing store, can reach the caller.
        if pargs[1].k == K.array && pesz <= 8 && fusion_scalar(elem) {
            let lit = pargs[1] as ArrLit
            let staged = -1
            if len(lit.elems) > 0 && len(lit.elems) <= len(APPEND_REGS) {
                done = next_loc(st)
                let slots = append_slots(st, pargs[0], lit.elems, elem)
                if len(slots) { st = append_in_place(st, pesz, done, slots, []) }
                else { staged = done }
            }
            st = gen_push_value(st, pargs[0])
            st = gen_array_esz(st, lit, pesz, store_elem_type(dest, pesz), true, staged)
            st = view_push(st, insn.R_RAX)
        } else {
            st = gen_push_args_as(st, node, [])
        }
        st = emit_push_imm(st, pesz);
        st = gen_runtime_call(st, "y_arr_extend", 24)
    }
    st = mark_pf_arr(st, elem)
    if done >= 0 { emit_label(st, done) } else { st }
};

def gen_trim(st: EmitSt, node: Call) -> EmitSt {
    st = gen_push_args(st, node.args);
    gen_runtime_call(st, "y_str_trim", 8)
};

// arr *= v -> arr: in-place insert at the front (the header never
// moves, so every alias sees it). The `*=` operator desugars to this.
def gen_prepend(st: EmitSt, node: Call) -> EmitSt {
    let pargs: [Node] = node.args;
    let pat = infer(st, pargs[0]);
    let pesz = arr_elem_bytes(pat);
    let ptypes: [Type] = [];
    ptypes += type_node({ k: K.tnone });
    ptypes += store_elem_type(pat, pesz);
    st = gen_push_args_as(st, node, ptypes);
    if (pesz > 8 && ptypes[1].k == K.tunion) || (pesz == 8 && types.is_value_record(ptypes[1])) {
        st = view_pop(st, insn.R_RAX);
        st = view_push(view_pack(st, ptypes[1]), insn.R_RAX);
    }
    st = emit_push_imm(st, pesz);
    gen_runtime_call(st, "y_arr_prepend", (len(node.args) * 8 + 8))
};

// byte_at(s, i): byte i of string s, trapped when out of bounds. This is
// the primitive every string helper is built on — reading one byte must
// not copy the string the way bytes() does. Inline, four instructions,
// because scanning loops call it per character.
def gen_byte_at(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    st = gen_push_value(st, args[0]);
    st = gen(st, args[1]);
    st = emit_insn(st, insn.F_POP_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_TEST_R_R, insn.R_RAX, 64, insn.R_RAX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_JS_L, lbl_new("y_oob"), 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_CMP_M_R, insn.R_RCX, -1, 1, 0, -1, insn.R_RAX, 64);
    st = emit_insn(st, insn.F_JGE_L, lbl_new("y_oob"), 0, 0, 0, 0, 0, 0);
    emit_insn(st, insn.F_MOVZBQ_M_R, insn.R_RCX, insn.R_RAX, 1, 8, -1, insn.R_RAX, 64)
};

def gen_index_of(st: EmitSt, node: Call, last: bool) -> EmitSt {
    st = gen_push_args(st, node.args);
    if (len(node.args) < 3) {
        st = gen_push_value(st, n_num(default_offset(last), node.line, node.col));
    };
    st = last ? emit_insn(st, insn.F_CALL_L, lbl_new("y_str_lastidx"), 0, 0, 0, 0, 0, 0) : emit_insn(st, insn.F_CALL_L, lbl_new("y_str_index"), 0, 0, 0, 0, 0, 0);
    emit_insn(st, insn.F_ADD_I_R, 24, insn.R_RSP, 64, 0, 0, 0, 0)
};

// The offset a two-argument index_of/last_index_of means: 0 for the forward
// scan (at or after the start) and LONG_MAX for the backward one, which the
// runtime clamps to the last place a match can begin -- "search anywhere".
def default_offset(last: bool) -> str {
    if (last) { "9223372036854775807" } else { "0" }
};

// y_str_join only borrows the array. Bound the frame cost and reserve
// real slots across nested calls and local declarations (as in gen_arg_slots).
def gen_stack_join(st: EmitSt, parts: [Node], sep: Node, concat: bool) -> EmitSt {
    let depth = st.slots;
    let temps = st.temp;
    let n = len(parts);
    let data = -8 * (depth + temps + n);
    st = { ...st, slots: depth + temps + n, temp: 0 };
    for i in 0..n {
        let e = parts[i];
        st = concat ? gen_cat_operand(st, e, infer(st, e)) : gen(st, e);
        st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, data + i * 8, -1);
    };
    // Evaluate the separator last. Push the borrowed {len, cap, data, front}
    // header below the frame, followed by the two arguments.
    st = gen(st, sep);
    st = frame_address(st, data, n, insn.R_RCX);
    st = emit_insn(st, insn.F_PUSH_I, 0, 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_I, n, 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_I, n, 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_R_R, insn.R_RSP, 64, insn.R_RCX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = gen_runtime_call(st, "y_str_join", arr_header_size() + 16);
    st_temp(st_slots(st, depth), temps)
};

def gen_join(st: EmitSt, node: Call) -> EmitSt {
    let jargs: [Node] = node.args;
    let at: Type = infer(st, jargs[0]);
    let eltyp: Type = type_node({ k: K.tunk });
    if (at.k == K.tarr) { let arr = at as TOf; eltyp = arr.of; }
    if (at.k == K.tarrfix) { let arr = at as TFix; eltyp = arr.of; }
    let ek = eltyp.k;
    if (ek == K.tstr && jargs[0].k == K.array && len((jargs[0] as ArrLit).elems) <= join_limit()) {
        gen_stack_join(st, (jargs[0] as ArrLit).elems, jargs[1], false)
    } else if (ek == K.tlong || ek == K.tint || ek == K.tbyte || ek == K.tbool || ek == K.tfloat || ek == K.tf32 || ek == K.tbigint) {
        gen_join_conv(st, node, eltyp)
    } else {
        st = gen_push_args(st, node.args);
        gen_runtime_call(st, "y_str_join", 16)
    }
};

// Slots: [src][dst][i]. Builds dst = [tostr(src[0]), ...] then joins it.
def gen_join_conv(st: EmitSt, node: Call, elem: Type) -> EmitSt {
    let soff = (st.slots + st.temp + 1) * -8;
    let doff = (st.slots + st.temp + 2) * -8;
    let ioff = (st.slots + st.temp + 3) * -8;
    st = st_temp(st, st.temp + 3);
    let jargs: [Node] = node.args;
    st = gen_save_value(st, jargs[0], soff);
    st = emit_insn(st, insn.F_MOV_0_R, insn.R_RAX, -1, 1, -1, -1, insn.R_RDI, 64);
    st = emit_insn(st, insn.F_SHL_I_R, 3, insn.R_RDI, 64, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_CALL_L, lbl_new("y_alloc"), 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_I_R, arr_header_size(), insn.R_RDI, 64, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_CALL_L, lbl_new("y_alloc"), 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_POP_R, insn.R_RDX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, doff, -1);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, soff, -1, insn.R_RCX, 64);
    st = emit_insn(st, insn.F_MOV_0_R, insn.R_RCX, -1, 1, -1, -1, insn.R_RCX, 64);
    st = emit_insn(st, insn.F_MOV_R_0, insn.R_RCX, 64, insn.R_RAX, -1, 1, -1, -1);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RCX, 64, insn.R_RAX, -1, 1, 8, -1);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RDX, 64, insn.R_RAX, -1, 1, 16, -1);
    st = emit_zero_slot(st, ioff);
    let r1 = next_loc(st);
    let r2 = next_loc(st);
    st = emit_label(st, r1);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, soff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_0_R, insn.R_RDX, -1, 1, -1, -1, insn.R_RCX, 64);
    st = emit_slot_bound(st, ioff, r2);
    st = elem_load(st, elem, insn.R_RDX, insn.R_RAX, insn.R_RCX);
    if (elem.k == K.tf32) {
        st = emit_insn(st, insn.F_MOVQ_R_R, insn.R_RCX, 64, insn.R_XMM0, 128, 0, 0, 0);
        st = emit_insn(st, insn.F_CVTSS2SD_R_R, insn.R_XMM0, 128, insn.R_XMM0, 128, 0, 0, 0);
        st = emit_insn(st, insn.F_MOVQ_R_R, insn.R_XMM0, 128, insn.R_RCX, 64, 0, 0, 0);
    };
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
    st = gen_runtime_call(st, elem.k == K.tf32 ? "y_float_tostr" : scalar_string_helper(elem), 8);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, ioff, -1, insn.R_RCX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, doff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RDX, -1, 1, 16, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_R_M, insn.R_RAX, 64, insn.R_RDX, insn.R_RCX, 8, 0, -1);
    st = emit_insn(st, insn.F_INC_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RCX, 64, insn.R_RBP, -1, 1, ioff, -1);
    st = emit_insn(st, insn.F_JMP_L, r1, 0, 0, 0, 0, 0, 0);
    st = emit_label(st, r2);
    st = emit_push_slot(st, doff);
    st = gen_push_value(st, jargs[1]);
    gen_runtime_call(st, "y_str_join", 16)
};

def gen_split(st: EmitSt, node: Call) -> EmitSt {
    st = gen_push_args(st, node.args);
    gen_runtime_call(st, "y_str_split", 16)
};

// ── maps: dynamic {K => V} ────────────────────────────────────────────

def n_str(v: str, line: long, col: long) -> Leaf {
    { eid: 0, k: K.str, v: v, line: line, col: col }
};

def n_dot(obj: Node, key: str, line: long, col: long) -> Dot {
    { eid: 0, k: K.dot, obj: obj, key: key, line: line, col: col, nline: line, ncol: col }
};

def n_idx(arr: Node, idx: Node, line: long, col: long) -> Index {
    { eid: 0, k: K.index, arr: arr, idx: idx, line: line, col: col }
};

def n_bin(op: str, l: Node, r: Node, line: long, col: long) -> Bin {
    { eid: 0, k: K.bin, op: op, l: l, r: r, line: line, col: col }
};

def n_if(c: Node, t: Node, e: Node, ln: long, cl: long) -> If {
    { eid: 0, k: K.kw_if, cond: c, then: t, els: e, has_else: true, line: ln, col: cl }
};

def n_while(c: Node, b: Node, ln: long, cl: long) -> While {
    { eid: 0, k: K.kw_while, cond: c, body: b, line: ln, col: cl }
};

def n_decl(name: str, v: Node, ln: long, cl: long) -> Decl {
    { eid: 0, k: K.decl, kind: "let", typ: type_node({ k: K.tnone }), name: name, v: v, line: ln, col: cl, nline: ln, ncol: cl }
};

// n_decl with a declared type, for a synthetic binding whose value needs the
// context to be created right (an EMPTY `{}` under a map type is the map, not
// an empty record -- gen_decl's rule; see gen_map_set).
def n_decl_typ(name: str, v: Node, typ: Type, ln: long, cl: long) -> Decl {
    { eid: 0, k: K.decl, kind: "let", typ: typ, name: name, v: v, line: ln, col: cl, nline: ln, ncol: cl }
};

def n_assign(name: str, v: Node, ln: long, cl: long) -> Assign {
    { eid: 0, k: K.assign, name: name, v: v, line: ln, col: cl }
};

def block_of(sts: [Node], ln: long, cl: long) -> Block {
    { eid: 0, k: K.block, stmts: sts, line: ln, col: cl }
};

def gen_maplit(st: EmitSt, node: RecLit, hashed: bool) -> EmitSt {
    let ln = node.line;
    let cl = node.col;
    let mkeys: [str] = node.keys;
    let mvals: [Node] = node.vals;
    let keys: [str] = [];
    let vals: [Node] = [];
    mkeys.foreach((el, mi) => {
        let mk: str = el;
        let mv = mvals[mi];
        let found = false;
        keys.foreach((e, fi) => {
            let kk: str = e;
            if (kk == mk) {
                vals[fi] = mv;
                found = true;
            }
        });
        if (!(found)) {
            keys += mk;
            vals += mv;
        };
    });
    let knodes: [Node] = [];
    let bnodes: [Node] = [];
    keys.foreach((e) => {
        let ks: str = e;
        knodes += n_str(ks, ln, cl);
        bnodes += n_id("none", ln, cl);
    });
    let keysarr: ArrLit = { eid: 0, k: K.array, elems: knodes, line: ln, col: cl };
    let valsarr: ArrLit = { eid: 0, k: K.array, elems: vals, line: ln, col: cl };
    let boxesarr: ArrLit = { eid: 0, k: K.array, elems: bnodes, line: ln, col: cl };
    let rkeys: [str] = [];
    rkeys += "keys";
    rkeys += "vals";
    rkeys += "boxes";
    let rvals: [Node] = [];
    rvals += keysarr;
    rvals += valsarr;
    rvals += boxesarr;
    let zarr: ArrLit = { eid: 0, k: K.array, elems: [], line: ln, col: cl };
    let darr: ArrLit = { eid: 0, k: K.array, elems: [], line: ln, col: cl };
    rkeys += "zidx";
    rvals += zarr;
    rkeys += "zzdead";
    rvals += darr;
    rkeys += "zzlive";
    rvals += n_num(len(keys) as str, ln, cl);
    let rec: RecLit = { eid: 0, k: K.rec, keys: rkeys, vals: rvals, line: ln, col: cl };
    gen(st, rec)
};

// m[k] read or test (is_map_read): m[k] on a map value.
def is_map_read(st: EmitSt, e: Node) -> bool {
    if (e.k == K.index) { let index = e as Index; unfold(infer(st, index.arr)).k == K.tmap } else { false }
};

def is_none_id(e: Node) -> bool {
    if (e.k == K.id) { let id = e as Leaf; id.v == "none" } else { false }
};

def map_scan(t: str, ln: long, cl: long) -> While {
    let i: Node = n_id(t + "i", ln, cl);
    let key: Node = n_idx(n_id(t + "ks", ln, cl), i, ln, cl);
    let hit: [Node] = [];
    hit += n_assign(t + "j", i, ln, cl);
    hit += n_num("0", ln, cl);
    let step: [Node] = [];
    step += n_assign(t + "i", n_bin("+", i, n_num("1", ln, cl), ln, cl), ln, cl);
    step += n_num("0", ln, cl);
    let body: [Node] = [];
    body += n_if(n_bin("==", key, n_id(t + "k", ln, cl), ln, cl), block_of(hit, ln, cl), block_of(step, ln, cl), ln, cl);
    n_while(n_bin("<", i, n_id(t + "j", ln, cl), ln, cl), block_of(body, ln, cl), ln, cl)
};

// The statements that find key t+"k" in map t+"m" (both bound by the caller):
// t+"i" is its entry index, t+"n" the entry count, and t+"i" == t+"n" a miss.
// A str, long or float key goes through the runtime probe (map$find), which uses the
// hash index once the map has one; any other key scans inline (map_scan).
def map_locate(st: EmitSt, marr: Node, t: str, sts: [Node], ln: long, cl: long) -> [Node] {
    let m: Node = n_id(t + "m", ln, cl);
    if (map_hashed(map_key_of(infer(st, marr)))) {
        sts += n_decl(t + "n", n_call1("len", map_field(m, "keys", ln, cl), ln, cl), ln, cl);
        sts += n_decl(t + "i", n_call2("map$find", m, n_id(t + "k", ln, cl), ln, cl), ln, cl);
    } else {
        sts += n_decl(t + "ks", map_field(m, "keys", ln, cl), ln, cl);
        sts += n_decl(t + "i", n_num("0", ln, cl), ln, cl);
        sts += n_decl(t + "n", n_call1("len", n_id(t + "ks", ln, cl), ln, cl), ln, cl);
        sts += n_decl(t + "j", n_id(t + "n", ln, cl), ln, cl);
        sts += map_scan(t, ln, cl);
    };
    sts
};

// The hash probe, optional box cache and tombstone compaction are the same
// for every access of a given type. Keep the first inline (the common case
// for a loop), then share the expansion within this function. Like closures,
// these helpers travel with their caller in the relocatable function cache.
// The ordinary lowering below remains the sole definition of the operation.
type MapOp = { typ: Type, write: bool, label: long }

def shared_map_op(st: EmitSt, mt: Type, write: bool) -> MapOp? {
    if mt.k != K.tmap { return none }
    let m = mt as TMap
    if !map_hashed(m.key) || types.inline_value(m.of) { return none }
    for op in st.fn.map_ops {
        if op.write == write && types.teq(op.typ, mt) { return some(op) }
    }
    st.fn.map_ops += { typ: mt, write, label: -1 }
    none
}

// Only the synthesized probe and update move into the helper. Evaluate
// the receiver, key and converted value in the caller, once, left-to-right.
def call_map_op(st: EmitSt, op: MapOp, arr: Node, key: Node, value: Node?) -> EmitSt {
    st = gen_push_value(st, arr)
    st = gen_push_value(st, key)
    if let some(v) = value {
        st = gen_as(st, v, (op.typ as TMap).of)
        st = view_push(st, insn.R_RAX)
    }
    emit_insn(st, insn.F_CALL_L, op.label, 0, 0, 0, 0, 0, 0)
}

def emit_map_op(st: EmitSt, op: MapOp, t: str, body: [Node], ln: long, cl: long) -> EmitSt {
    let m = op.typ as TMap
    let params = [t + "m", t + "k"]
    let ptypes = [op.typ, m.key]
    let ret = type_node({ k: K.topt, of: m.of })
    if op.write {
        params += t + "v"
        ptypes += m.of
        ret = m.of
    }
    let uid = next_uid(st)
    op.label = lbl_new(arch.arch_fn_label(uid.uid, op.write ? "map_set" : "map_get"))
    let fn: EmitMain = { params, ptypes, ret, body: block_of(body, ln, cl), line: ln, col: cl }
    emit_one_fn(uid.st, op.label, uid.uid, fn, false, false, [], "")
}

def gen_map_get(st: EmitSt, node: Index, mode: str) -> EmitSt {
    let shared: MapOp? = none
    if mode == "opt" { shared = shared_map_op(st, infer(st, node.arr), false) }
    if let some(op) = shared {
        if op.label >= 0 { return call_map_op(st, op, node.arr, node.idx, none) }
    }
    let ln = node.line;
    let cl = node.col;
    let r = next_uid(st);
    st = r.st;
    let t = "$mt" + r.uid as str;
    let m: Node = n_id(t + "m", ln, cl);
    let i: Node = n_id(t + "i", ln, cl);
    let n: Node = n_id(t + "n", ln, cl);
    let sts: [Node] = [];
    if shared == none {
        sts += n_decl(t + "m", node.arr, ln, cl);
        sts += n_decl(t + "k", node.idx, ln, cl);
    }
    sts = map_locate(st, node.arr, t, sts, ln, cl);
    if (mode == "has") {
        sts += n_bin("<", i, n, ln, cl);
    } else if (mode == "none") {
        sts += n_bin("==", i, n, ln, cl);
    } else if (mode == "val") {
        let miss: [Node] = [];
        miss += n_call1("unwrap", n_id("none", ln, cl), ln, cl);
        let hit: [Node] = [];
        hit += n_num("0", ln, cl);
        sts += n_if(n_bin("==", i, n, ln, cl), block_of(miss, ln, cl), block_of(hit, ln, cl), ln, cl);
        sts += n_idx(map_field(m, "vals", ln, cl), i, ln, cl);
    } else if mode == "local" {
        // Reserve the payload in the declaration's block, outside the
        // lookup's temporaries. A later overwrite cannot change the result.
        let slot = t + "payload";
        st = gen(st, n_decl(slot, n_num("0", ln, cl), ln, cl));
        let hit: [Node] = [n_assign(slot, n_idx(map_field(m, "vals", ln, cl), i, ln, cl), ln, cl)];
        hit += { eid: 0, k: K.addr, e: n_id(slot, ln, cl), line: ln, col: cl };
        sts += n_if(n_bin("<", i, n, ln, cl), block_of(hit, ln, cl), n_id("none", ln, cl), ln, cl)
    } else if (mode == "dot") {
        // `m.k`: the entry, or stop with the key in the
        // message -- the checker has already said this read is V, not V?.
        let msg: Node = n_bin("+", n_bin("+", n_str("runtime error: no entry '", ln, cl), n_id(t + "k", ln, cl), ln, cl), n_str("' in this map\n", ln, cl), ln, cl);
        let miss: [Node] = [];
        miss += n_call1("eprint", msg, ln, cl);
        miss += n_call1("exit", n_num("1", ln, cl), ln, cl);
        let hit: [Node] = [];
        hit += n_num("0", ln, cl);
        sts += n_if(n_bin("==", i, n, ln, cl), block_of(miss, ln, cl), block_of(hit, ln, cl), ln, cl);
        sts += n_idx(map_field(m, "vals", ln, cl), i, ln, cl);
    } else {
        let b: Node = n_id(t + "b", ln, cl);
        let fill: [Node] = [];
        fill += n_assign(t + "b", n_call1("some", n_idx(map_field(m, "vals", ln, cl), i, ln, cl), ln, cl), ln, cl);
        fill += { eid: 0, k: K.idxassign, arr: map_field(m, "boxes", ln, cl), idx: i, v: b, line: ln, col: cl };
        fill += n_num("0", ln, cl);
        let kept: [Node] = [];
        kept += n_num("0", ln, cl);
        let hit: [Node] = [];
        hit += n_decl(t + "b", n_idx(map_field(m, "boxes", ln, cl), i, ln, cl), ln, cl);
        hit += n_if(n_call1("is_some", b, ln, cl), block_of(kept, ln, cl), block_of(fill, ln, cl), ln, cl);
        hit += b;
        let miss: [Node] = [];
        miss += n_id("none", ln, cl);
        sts += n_if(n_bin("<", i, n, ln, cl), block_of(hit, ln, cl), block_of(miss, ln, cl), ln, cl);
    };
    if let some(op) = shared {
        st = emit_map_op(st, op, t, sts, ln, cl)
        return call_map_op(st, op, node.arr, node.idx, none)
    }
    gen(st, block_of(sts, ln, cl))
};

def map_field(m: Node, field: str, ln: long, cl: long) -> Node {
    let name = "map$" + field;
    n_call1(name, m, ln, cl)
};

def n_trunc_arr(arr: Node, newlen: Node, ln: long, cl: long) -> Node {
    let pt: Type = normtype({ k: K.tptr, to: normtype({ k: K.tlong }) });
    { eid: 0, k: K.store, p: { eid: 0, k: K.narrow, e: arr, typ: pt, line: ln, col: cl }, v: newlen, line: ln, col: cl }
};

def gen_map_set(st: EmitSt, node: IdxAssign) -> EmitSt {
    // Array initializers and closures have declaration-specific lowering.
    let shared: MapOp? = none
    if node.v.k != K.array && node.v.k != K.arrrep && node.v.k != K.func {
        shared = shared_map_op(st, infer(st, node.arr), true)
    }
    if let some(op) = shared {
        if op.label >= 0 { return call_map_op(st, op, node.arr, node.idx, some(node.v)) }
    }
    let ln = node.line;
    let cl = node.col;
    let r = next_uid(st);
    st = r.st;
    let t = "$mt" + r.uid as str;
    let m: Node = n_id(t + "m", ln, cl);
    let k: Node = n_id(t + "k", ln, cl);
    let i: Node = n_id(t + "i", ln, cl);
    let n: Node = n_id(t + "n", ln, cl);
    let v: Node = n_id(t + "v", ln, cl);
    let mt = unfold(infer(st, node.arr));
    let vt: Type = type_node({ k: K.tunk });
    if (mt.k == K.tmap) { let mm = mt as TMap; vt = mm.of; };
    let sts: [Node] = [];
    if shared == none {
        sts += n_decl(t + "m", node.arr, ln, cl);
        sts += n_decl(t + "k", node.idx, ln, cl);
        sts += n_decl_typ(t + "v", node.v, vt, ln, cl);
    }
    sts = map_locate(st, node.arr, t, sts, ln, cl);
    let hit: [Node] = [];
    hit += { eid: 0, k: K.idxassign, arr: map_field(m, "vals", ln, cl), idx: i, v: v, line: ln, col: cl };
    hit += { eid: 0, k: K.idxassign, arr: map_field(m, "boxes", ln, cl), idx: i, v: n_id("none", ln, cl), line: ln, col: cl };
    hit += n_num("0", ln, cl);
    let grow: [Node] = [];
    grow += n_call2("push", map_field(m, "keys", ln, cl), k, ln, cl);
    grow += n_call2("push", map_field(m, "vals", ln, cl), v, ln, cl);
    grow += n_call2("push", map_field(m, "boxes", ln, cl), n_id("none", ln, cl), ln, cl);
    grow += n_call2("map$setlive", m, n_bin("+", map_field(m, "live", ln, cl), n_num("1", ln, cl), ln, cl), ln, cl);
    if (map_hashed(map_key_of(mt))) {
        // When tombstones are present and the table is about to rebuild,
        // compact live entries first so 2-arg map$note never re-indexes dead slots.
        let ks = map_field(m, "keys", ln, cl);
        let vs = map_field(m, "vals", ln, cl);
        let bs = map_field(m, "boxes", ln, cl);
        let d = map_field(m, "dead", ln, cl);
        let zi = map_field(m, "zidx", ln, cl);
        let gcond: Node = n_bin("&&",
            n_bin(">", n_call1("len", d, ln, cl), n_num("0", ln, cl), ln, cl),
            n_bin(">", n_bin("*", n_call1("len", ks, ln, cl), n_num("2", ln, cl), ln, cl), n_call1("len", zi, ln, cl), ln, cl),
            ln, cl);
        let zblk = (ln0: long, cl0: long) => { let zs: [Node] = []; zs += n_num("0", ln0, cl0); normnode(block_of(zs, ln0, cl0)) };
        let w_id: Node = n_id(t + "cw", ln, cl);
        let r_id: Node = n_id(t + "cr", ln, cl);
        let n_id2: Node = n_id(t + "cn", ln, cl);
        let copy_slot: [Node] = [];
        copy_slot += { eid: 0, k: K.idxassign, arr: ks, idx: w_id, v: n_idx(ks, r_id, ln, cl), line: ln, col: cl };
        copy_slot += { eid: 0, k: K.idxassign, arr: vs, idx: w_id, v: n_idx(vs, r_id, ln, cl), line: ln, col: cl };
        copy_slot += { eid: 0, k: K.idxassign, arr: bs, idx: w_id, v: n_idx(bs, r_id, ln, cl), line: ln, col: cl };
        copy_slot += n_num("0", ln, cl);
        let keep_live: [Node] = [];
        keep_live += n_if(n_bin("!=", w_id, r_id, ln, cl), block_of(copy_slot, ln, cl), zblk(ln, cl), ln, cl);
        keep_live += n_assign(t + "cw", n_bin("+", w_id, n_num("1", ln, cl), ln, cl), ln, cl);
        keep_live += n_num("0", ln, cl);
        let is_live: Node = n_bin("||",
            n_bin(">=", r_id, n_call1("len", d, ln, cl), ln, cl),
            n_bin("==", n_idx(d, r_id, ln, cl), { eid: 0, k: K.char, v: "0", line: ln, col: cl }, ln, cl),
            ln, cl);
        let cloop: [Node] = [];
        cloop += n_if(is_live, block_of(keep_live, ln, cl), zblk(ln, cl), ln, cl);
        cloop += n_assign(t + "cr", n_bin("+", r_id, n_num("1", ln, cl), ln, cl), ln, cl);
        let cseq: [Node] = [];
        cseq += n_decl(t + "cn", n_call1("len", ks, ln, cl), ln, cl);
        cseq += n_decl(t + "cw", n_num("0", ln, cl), ln, cl);
        cseq += n_decl(t + "cr", n_num("0", ln, cl), ln, cl);
        cseq += n_while(n_bin("<", r_id, n_id2, ln, cl), block_of(cloop, ln, cl), ln, cl);
        cseq += n_trunc_arr(ks, w_id, ln, cl);
        cseq += n_trunc_arr(vs, w_id, ln, cl);
        cseq += n_trunc_arr(bs, w_id, ln, cl);
        cseq += n_trunc_arr(d, n_num("0", ln, cl), ln, cl);
        cseq += n_call1("map$reindex", m, ln, cl);
        cseq += n_num("0", ln, cl);
        let nseq: [Node] = [];
        nseq += n_call1("map$note", m, ln, cl);
        nseq += n_num("0", ln, cl);
        grow += n_if(gcond, block_of(cseq, ln, cl), block_of(nseq, ln, cl), ln, cl);
    };
    grow += n_num("0", ln, cl);
    sts += n_if(n_bin("<", i, n, ln, cl), block_of(hit, ln, cl), block_of(grow, ln, cl), ln, cl);
    sts += v;
    if let some(op) = shared {
        st = emit_map_op(st, op, t, sts, ln, cl)
        return call_map_op(st, op, node.arr, node.idx, some(node.v))
    }
    gen(st, block_of(sts, ln, cl))
};

def n_zero_slot(arr: Node, idx: Node, ln: long, cl: long) -> Node {
    let pt: Type = normtype({ k: K.tptr, to: normtype({ k: K.tlong }) });
    let data: Node = n_call1("ptr_from", n_bin("+", n_call1("ptr_addr", arr, ln, cl), n_num("16", ln, cl), ln, cl), ln, cl);
    let base: Node = { eid: 0, k: K.deref, e: { eid: 0, k: K.narrow, e: data, typ: pt, line: ln, col: cl }, line: ln, col: cl };
    let slot: Node = n_call1("ptr_from", n_bin("+", base, n_bin("*", idx, n_num("8", ln, cl), ln, cl), ln, cl), ln, cl);
    { eid: 0, k: K.store, p: { eid: 0, k: K.narrow, e: slot, typ: pt, line: ln, col: cl }, v: n_num("0", ln, cl), line: ln, col: cl }
};

def n_zero_arr_all(t: str, arr: Node, ln: long, cl: long) -> Node {
    let j: Node = n_id(t + "z", ln, cl);
    let an: Node = n_id(t + "zn", ln, cl);
    let body: [Node] = [];
    body += n_zero_slot(arr, j, ln, cl);
    body += n_assign(t + "z", n_bin("+", j, n_num("1", ln, cl), ln, cl), ln, cl);
    let seq: [Node] = [];
    seq += n_decl(t + "zn", n_call1("len", arr, ln, cl), ln, cl);
    seq += n_decl(t + "z", n_num("0", ln, cl), ln, cl);
    seq += n_while(n_bin("<", j, an, ln, cl), block_of(body, ln, cl), ln, cl);
    seq += n_trunc_arr(arr, n_num("0", ln, cl), ln, cl);
    block_of(seq, ln, cl)
};

def gen_map_method(st: EmitSt, node: Call) -> EmitSt {
    let dot = node.callee as Dot;
    let key = dot.key;
    let ln = node.line;
    let cl = node.col;
    let args: [Node] = node.args;
    if (key == "get") {
        let idx: Node = { eid: 0, k: K.index, arr: dot.obj, idx: args[0], line: ln, col: cl };
        return gen_map_get(st, idx as Index, "opt");
    };
    if (key == "has") {
        let idx: Node = { eid: 0, k: K.index, arr: dot.obj, idx: args[0], line: ln, col: cl };
        return gen_map_get(st, idx as Index, "has");
    };
    if (key == "put") {
        let ia: IdxAssign = { eid: 0, k: K.idxassign, arr: dot.obj, idx: args[0], v: args[1], line: ln, col: cl };
        st = gen_map_set(st, ia);
        return gen(st, { eid: 0, k: K.void, line: ln, col: cl });
    };
    if (key == "len") {
        return gen(st, map_field(dot.obj, "live", ln, cl));
    };
    if (key == "is_empty") {
        return gen(st, n_bin("==", map_field(dot.obj, "live", ln, cl), n_num("0", ln, cl), ln, cl));
    };
    let r = next_uid(st);
    st = r.st;
    let t = "y_m" + r.uid as str;
    let m: Node = n_id(t + "m", ln, cl);
    let mt = unfold(infer(st, dot.obj)) as TMap;
    let kesz = elem_bytes(mt.key);
    let vesz = elem_bytes(mt.of);
    if (key == "clear") {
        let sts: [Node] = [n_decl(t + "m", dot.obj, ln, cl)];
        let ks = map_field(m, "keys", ln, cl);
        let vs = map_field(m, "vals", ln, cl);
        let bs = map_field(m, "boxes", ln, cl);
        sts += (kesz == 8 ? n_zero_arr_all(t + "k", ks, ln, cl) : n_trunc_arr(ks, n_num("0", ln, cl), ln, cl));
        sts += (vesz == 8 ? n_zero_arr_all(t + "v", vs, ln, cl) : n_trunc_arr(vs, n_num("0", ln, cl), ln, cl));
        sts += n_zero_arr_all(t + "b", bs, ln, cl);
        sts += n_trunc_arr(map_field(m, "zidx", ln, cl), n_num("0", ln, cl), ln, cl);
        sts += n_trunc_arr(map_field(m, "dead", ln, cl), n_num("0", ln, cl), ln, cl);
        sts += n_call2("map$setlive", m, n_num("0", ln, cl), ln, cl);
        sts += { eid: 0, k: K.void, line: ln, col: cl };
        return gen(st, block_of(sts, ln, cl));
    };
    // remove(k) -> V?
    let k: Node = n_id(t + "k", ln, cl);
    let i: Node = n_id(t + "i", ln, cl);
    let n: Node = n_id(t + "n", ln, cl);
    let live: Node = n_id(t + "l", ln, cl);
    let out: Node = n_id(t + "out", ln, cl);
    let d: Node = n_id(t + "d", ln, cl);
    let ks = map_field(m, "keys", ln, cl);
    let vs = map_field(m, "vals", ln, cl);
    let bs = map_field(m, "boxes", ln, cl);
    let zi = map_field(m, "zidx", ln, cl);
    let opt_t: Type = normtype({ k: K.topt, of: mt.of });
    let sts: [Node] = [
        n_decl(t + "m", dot.obj, ln, cl),
        n_decl(t + "k", args[0], ln, cl),
        n_decl_typ(t + "out", n_id("none", ln, cl), opt_t, ln, cl),
    ];
    if (map_hashed(mt.key)) {
        sts += n_decl(t + "n", n_call1("len", ks, ln, cl), ln, cl);
        sts += n_decl(t + "i", n_call2("map$del", m, k, ln, cl), ln, cl);
    } else {
        sts = map_locate(st, dot.obj, t, sts, ln, cl);
    };
    let zero_blk = (ln0: long, cl0: long) => {
        let zs: [Node] = [];
        zs += n_num("0", ln0, cl0);
        normnode(block_of(zs, ln0, cl0))
    };
    let rem_dot = (arr: Node) => {
        let dot_r: Node = { eid: 0, k: K.dot, obj: arr, key: "remove", line: ln, col: cl, nline: ln, ncol: cl };
        normnode({ eid: 0, k: K.call, callee: dot_r, args: [i], names: [], order: [], line: ln, col: cl })
    };
    let small_rm: [Node] = [];
    small_rm += rem_dot(ks);
    small_rm += rem_dot(vs);
    small_rm += rem_dot(bs);
    small_rm += n_num("0", ln, cl);
    let clear_all: [Node] = [];
    clear_all += (kesz == 8 ? n_zero_arr_all(t + "ck", ks, ln, cl) : n_trunc_arr(ks, n_num("0", ln, cl), ln, cl));
    clear_all += (vesz == 8 ? n_zero_arr_all(t + "cv", vs, ln, cl) : n_trunc_arr(vs, n_num("0", ln, cl), ln, cl));
    clear_all += n_zero_arr_all(t + "cb", bs, ln, cl);
    clear_all += n_trunc_arr(zi, n_num("0", ln, cl), ln, cl);
    clear_all += n_trunc_arr(map_field(m, "dead", ln, cl), n_num("0", ln, cl), ln, cl);
    clear_all += n_num("0", ln, cl);
    let w_id: Node = n_id(t + "w", ln, cl);
    let r_id: Node = n_id(t + "r", ln, cl);
    let copy_slot: [Node] = [];
    copy_slot += { eid: 0, k: K.idxassign, arr: ks, idx: w_id, v: n_idx(ks, r_id, ln, cl), line: ln, col: cl };
    copy_slot += { eid: 0, k: K.idxassign, arr: vs, idx: w_id, v: n_idx(vs, r_id, ln, cl), line: ln, col: cl };
    copy_slot += { eid: 0, k: K.idxassign, arr: bs, idx: w_id, v: n_idx(bs, r_id, ln, cl), line: ln, col: cl };
    copy_slot += n_num("0", ln, cl);
    let keep_live: [Node] = [];
    keep_live += n_if(n_bin("!=", w_id, r_id, ln, cl), block_of(copy_slot, ln, cl), zero_blk(ln, cl), ln, cl);
    keep_live += n_assign(t + "w", n_bin("+", w_id, n_num("1", ln, cl), ln, cl), ln, cl);
    keep_live += n_num("0", ln, cl);
    let compact_loop_body: [Node] = [];
    compact_loop_body += n_if(n_bin("==", n_idx(d, r_id, ln, cl), { eid: 0, k: K.char, v: "0", line: ln, col: cl }, ln, cl), block_of(keep_live, ln, cl), zero_blk(ln, cl), ln, cl);
    compact_loop_body += n_assign(t + "r", n_bin("+", r_id, n_num("1", ln, cl), ln, cl), ln, cl);
    let compact: [Node] = [];
    compact += n_decl(t + "w", n_num("0", ln, cl), ln, cl);
    compact += n_decl(t + "r", n_num("0", ln, cl), ln, cl);
    compact += n_while(n_bin("<", r_id, n, ln, cl), block_of(compact_loop_body, ln, cl), ln, cl);
    compact += n_trunc_arr(ks, w_id, ln, cl);
    compact += n_trunc_arr(vs, w_id, ln, cl);
    compact += n_trunc_arr(bs, w_id, ln, cl);
    compact += n_trunc_arr(d, n_num("0", ln, cl), ln, cl);
    compact += n_call1("map$reindex", m, ln, cl);
    compact += n_num("0", ln, cl);
    let push_dead: [Node] = [];
    push_dead += n_call2("push", d, { eid: 0, k: K.char, v: "0", line: ln, col: cl }, ln, cl);
    let tombstone: [Node] = [];
    tombstone += n_decl(t + "d", map_field(m, "dead", ln, cl), ln, cl);
    tombstone += n_while(n_bin("<", n_call1("len", d, ln, cl), n, ln, cl), block_of(push_dead, ln, cl), ln, cl);
    tombstone += { eid: 0, k: K.idxassign, arr: d, idx: i, v: { eid: 0, k: K.char, v: "1", line: ln, col: cl }, line: ln, col: cl };
    tombstone += { eid: 0, k: K.idxassign, arr: bs, idx: i, v: n_id("none", ln, cl), line: ln, col: cl };
    tombstone += (vesz == 8 ? n_zero_slot(vs, i, ln, cl) : n_num("0", ln, cl));
    tombstone += (kesz == 8 ? n_zero_slot(ks, i, ln, cl) : n_num("0", ln, cl));
    tombstone += n_if(n_bin(">=", n_bin("*", n_bin("-", n, live, ln, cl), n_num("2", ln, cl), ln, cl), n, ln, cl), block_of(compact, ln, cl), zero_blk(ln, cl), ln, cl);
    tombstone += n_num("0", ln, cl);
    let non_empty_rm: [Node] = [];
    non_empty_rm += n_if(n_bin("==", live, n_num("0", ln, cl), ln, cl), block_of(clear_all, ln, cl), block_of(tombstone, ln, cl), ln, cl);
    let hit_body: [Node] = [];
    hit_body += n_assign(t + "out", n_call1("some", n_idx(vs, i, ln, cl), ln, cl), ln, cl);
    hit_body += n_decl(t + "l", n_bin("-", map_field(m, "live", ln, cl), n_num("1", ln, cl), ln, cl), ln, cl);
    hit_body += n_call2("map$setlive", m, live, ln, cl);
    hit_body += n_if(n_bin("==", n_call1("len", zi, ln, cl), n_num("0", ln, cl), ln, cl),
        block_of(small_rm, ln, cl),
        block_of(non_empty_rm, ln, cl),
        ln, cl);
    hit_body += n_num("0", ln, cl);
    sts += n_if(n_bin("<", i, n, ln, cl), block_of(hit_body, ln, cl), zero_blk(ln, cl), ln, cl);
    sts += out;
    gen(st, block_of(sts, ln, cl))
};

// ── sets: dynamic {T} reusing map runtime helpers ──────────────────────
// Layout (alphabetically sorted): { keys@0, zidx@8, zzdead@16, zzlive@24 }.

def zero_blk(ln0: long, cl0: long) -> Block {
    let zs: [Node] = [];
    zs += n_num("0", ln0, cl0);
    block_of(zs, ln0, cl0)
};

def set_field(s: Node, field: str, ln: long, cl: long) -> Node {
    n_call1("set$" + field, s, ln, cl)
};

def set_elem_of(t: Type) -> Type {
    let stp = unfold(t) as TOf;
    stp.of
};

def gen_set_field(st: EmitSt, node: Call, name: str) -> EmitSt {
    let args: [Node] = node.args;
    st = gen(st, args[0]);
    let slot = 0;
    if (name == "set$zidx") { slot = 1 }
    else if (name == "set$dead") { slot = 2 }
    else if (name == "set$live") { slot = 3 };
    gen_slot_move(st, slot, false)
};

def gen_set_setlive(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let ln = node.line;
    let cl = node.col;
    let pt: Type = normtype({ k: K.tptr, to: normtype({ k: K.tlong }) });
    let addr: Node = n_bin("+", n_call1("ptr_addr", args[0], ln, cl), n_num("24", ln, cl), ln, cl);
    let ptr: Node = n_call1("ptr_from", addr, ln, cl);
    let store_n: Node = { eid: 0, k: K.store, p: { eid: 0, k: K.narrow, e: ptr, typ: pt, line: ln, col: cl }, v: args[1], line: ln, col: cl };
    gen(st, store_n)
};

def gen_set_find(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let s = args[0];
    let ln = node.line;
    let cl = node.col;
    let et = set_elem_of(infer(st, s));
    let pushed: [Node] = [];
    pushed += set_field(s, "keys", ln, cl);
    pushed += set_field(s, "zidx", ln, cl);
    pushed += args[1];
    st = gen_push_args(st, pushed);
    gen_runtime_call(st, map_helper(et, "find"), 24)
};

def gen_set_del(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let s = args[0];
    let ln = node.line;
    let cl = node.col;
    let et = set_elem_of(infer(st, s));
    let pushed: [Node] = [];
    pushed += set_field(s, "keys", ln, cl);
    pushed += set_field(s, "zidx", ln, cl);
    pushed += args[1];
    st = gen_push_args(st, pushed);
    gen_runtime_call(st, map_helper(et, "del"), 24)
};

def gen_set_note(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let s = args[0];
    let ln = node.line;
    let cl = node.col;
    let et = set_elem_of(infer(st, s));
    let pushed: [Node] = [];
    pushed += set_field(s, "keys", ln, cl);
    pushed += set_field(s, "zidx", ln, cl);
    st = gen_push_args(st, pushed);
    gen_runtime_call(st, map_helper(et, "note"), 16)
};

def gen_set_reindex(st: EmitSt, node: Call) -> EmitSt {
    let args: [Node] = node.args;
    let s = args[0];
    let ln = node.line;
    let cl = node.col;
    let et = set_elem_of(infer(st, s));
    let pushed: [Node] = [];
    pushed += set_field(s, "keys", ln, cl);
    pushed += set_field(s, "zidx", ln, cl);
    st = gen_push_args(st, pushed);
    gen_runtime_call(st, map_helper(et, "reindex"), 16)
};

def set_locate(st: EmitSt, snode: Node, t: str, sts: [Node], ln: long, cl: long) -> [Node] {
    let s: Node = n_id(t + "s", ln, cl);
    if (map_hashed(set_elem_of(infer(st, snode)))) {
        sts += n_decl(t + "n", n_call1("len", set_field(s, "keys", ln, cl), ln, cl), ln, cl);
        sts += n_decl(t + "i", n_call2("set$find", s, n_id(t + "k", ln, cl), ln, cl), ln, cl);
    } else {
        sts += n_decl(t + "ks", set_field(s, "keys", ln, cl), ln, cl);
        sts += n_decl(t + "i", n_num("0", ln, cl), ln, cl);
        sts += n_decl(t + "n", n_call1("len", n_id(t + "ks", ln, cl), ln, cl), ln, cl);
        sts += n_decl(t + "j", n_id(t + "n", ln, cl), ln, cl);
        sts += map_scan(t, ln, cl);
    };
    sts
};

def set_compact_block(t: str, s: Node, et: Type, ln: long, cl: long) -> Node {
    let ks: Node = set_field(s, "keys", ln, cl);
    let dd: Node = set_field(s, "dead", ln, cl);
    let rd: Node = n_id(t + "r", ln, cl);
    let wr: Node = n_id(t + "w", ln, cl);
    let nn: Node = n_id(t + "cn", ln, cl);
    let kesz = elem_bytes(et);
    let cp_body: [Node] = [];
    cp_body += { eid: 0, k: K.idxassign, arr: ks, idx: wr, v: n_idx(ks, rd, ln, cl), line: ln, col: cl };
    cp_body += n_assign(t + "w", n_bin("+", wr, n_num("1", ln, cl), ln, cl), ln, cl);
    cp_body += n_num("0", ln, cl);
    let lp_body: [Node] = [];
    lp_body += n_if(n_bin("==", n_idx(dd, rd, ln, cl), n_num("0", ln, cl), ln, cl), block_of(cp_body, ln, cl), zero_blk(ln, cl), ln, cl);
    lp_body += n_assign(t + "r", n_bin("+", rd, n_num("1", ln, cl), ln, cl), ln, cl);
    lp_body += n_num("0", ln, cl);
    let ztail: [Node] = [];
    let zj: Node = n_id(t + "zj", ln, cl);
    let zbody: [Node] = [];
    zbody += (kesz == 8 ? n_zero_slot(ks, zj, ln, cl) : n_num("0", ln, cl));
    zbody += n_assign(t + "zj", n_bin("+", zj, n_num("1", ln, cl), ln, cl), ln, cl);
    zbody += n_num("0", ln, cl);
    ztail += n_decl(t + "zj", wr, ln, cl);
    ztail += n_while(n_bin("<", zj, nn, ln, cl), block_of(zbody, ln, cl), ln, cl);
    let seq: [Node] = [];
    seq += n_decl(t + "cn", n_call1("len", ks, ln, cl), ln, cl);
    seq += n_decl(t + "r", n_num("0", ln, cl), ln, cl);
    seq += n_decl(t + "w", n_num("0", ln, cl), ln, cl);
    seq += n_while(n_bin("<", rd, nn, ln, cl), block_of(lp_body, ln, cl), ln, cl);
    seq += block_of(ztail, ln, cl);
    seq += n_trunc_arr(ks, wr, ln, cl);
    seq += n_trunc_arr(dd, n_num("0", ln, cl), ln, cl);
    seq += n_call1("set$reindex", s, ln, cl);
    seq += n_num("0", ln, cl);
    block_of(seq, ln, cl)
};

def set_add_ast(t: str, s: Node, kval: Node, et: Type, hashed: bool, ret_bool: bool, ln: long, cl: long) -> Node {
    let ks: Node = set_field(s, "keys", ln, cl);
    let zi: Node = set_field(s, "zidx", ln, cl);
    let dd: Node = set_field(s, "dead", ln, cl);
    let i: Node = n_id(t + "i", ln, cl);
    let n: Node = n_id(t + "n", ln, cl);
    let k: Node = n_id(t + "k", ln, cl);
    let sts: [Node] = [];
    sts += n_decl_typ(t + "k", kval, et, ln, cl);
    if (hashed) {
        sts += n_decl(t + "n", n_call1("len", ks, ln, cl), ln, cl);
        sts += n_decl(t + "i", n_call2("set$find", s, k, ln, cl), ln, cl);
    } else {
        sts += n_decl(t + "ks", ks, ln, cl);
        sts += n_decl(t + "i", n_num("0", ln, cl), ln, cl);
        sts += n_decl(t + "n", n_call1("len", n_id(t + "ks", ln, cl), ln, cl), ln, cl);
        sts += n_decl(t + "j", n_id(t + "n", ln, cl), ln, cl);
        sts += map_scan(t, ln, cl);
    };
    let miss: [Node] = [];
    if (hashed) {
        let do_cmp: [Node] = [];
        do_cmp += set_compact_block(t + "g", s, et, ln, cl);
        miss += n_if(
            n_bin("&&", n_bin(">", n_call1("len", dd, ln, cl), n_num("0", ln, cl), ln, cl),
                n_bin(">", n_bin("*", n_bin("+", n_call1("len", ks, ln, cl), n_num("1", ln, cl), ln, cl), n_num("2", ln, cl), ln, cl), n_call1("len", zi, ln, cl), ln, cl), ln, cl),
            block_of(do_cmp, ln, cl), zero_blk(ln, cl), ln, cl);
    };
    miss += n_call2("push", ks, k, ln, cl);
    miss += n_call2("set$setlive", s, n_bin("+", set_field(s, "live", ln, cl), n_num("1", ln, cl), ln, cl), ln, cl);
    if (hashed) {
        let pad_dead: [Node] = [];
        pad_dead += n_call2("push", dd, n_num("0", ln, cl), ln, cl);
        miss += n_if(n_bin(">", n_call1("len", dd, ln, cl), n_num("0", ln, cl), ln, cl), block_of(pad_dead, ln, cl), zero_blk(ln, cl), ln, cl);
        miss += n_call1("set$note", s, ln, cl);
    };
    miss += n_num("1", ln, cl);
    if (ret_bool) {
        sts += n_bin("!=", n_if(n_bin("==", i, n, ln, cl), block_of(miss, ln, cl), zero_blk(ln, cl), ln, cl), n_num("0", ln, cl), ln, cl);
    } else {
        sts += n_if(n_bin("==", i, n, ln, cl), block_of(miss, ln, cl), zero_blk(ln, cl), ln, cl);
        sts += n_num("0", ln, cl);
    };
    block_of(sts, ln, cl)
};

def gen_setlit(st: EmitSt, node: ArrLit) -> EmitSt {
    gen_setlit_as(st, node, normtype({ k: K.tnone }))
};

def gen_setlit_as(st: EmitSt, node: ArrLit, want: Type) -> EmitSt {
    let ln = node.line;
    let cl = node.col;
    let styp = want.k == K.tset ? want : infer(st, node);
    let et = unfold(styp).k == K.tset ? set_elem_of(styp) : normtype({ k: K.tlong });
    let hashed = map_hashed(et);
    let r = next_uid(st);
    st = r.st;
    let t = "y_sl" + r.uid as str;
    let empty_arr: Node = { eid: 0, k: K.array, elems: [], line: ln, col: cl };
    let rkeys: [str] = ["keys", "zidx", "zzdead", "zzlive"];
    let rvals: [Node] = [n_id(t + "ka", ln, cl), { eid: 0, k: K.array, elems: [], line: ln, col: cl }, { eid: 0, k: K.array, elems: [], line: ln, col: cl }, n_num("0", ln, cl)];
    let rec: RecLit = { eid: 0, k: K.rec, keys: rkeys, vals: rvals, line: ln, col: cl };
    let sts: [Node] = [];
    sts += n_decl_typ(t + "ka", empty_arr, normtype({ k: K.tarr, of: et }), ln, cl);
    sts += n_decl_typ(t + "s", rec, styp, ln, cl);
    let s: Node = n_id(t + "s", ln, cl);
    for i in 0..len(node.elems) {
        sts += set_add_ast(t + "e" + i as str, s, node.elems[i], et, hashed, false, ln, cl);
    };
    sts += s;
    gen(st, block_of(sts, ln, cl))
};

def gen_set_repr_rax(st: EmitSt, t: Type, path: [Type]) -> EmitSt {
    let soff = (st.slots + st.temp + 1) * -8;
    let aoff = (st.slots + st.temp + 2) * -8;
    let ioff = (st.slots + st.temp + 3) * -8;
    let firstoff = (st.slots + st.temp + 4) * -8;
    let koff = (st.slots + st.temp + 5) * -8;
    st = st_temp(st, st.temp + 5);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, soff, -1);
    st = gen_str_const(st, "set{");
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, aoff, -1);
    st = emit_zero_slot(st, ioff);
    st = emit_insn(st, insn.F_MOV_I_D, 1, insn.R_RBP, -1, 1, firstoff, -1, 0);
    let r1 = next_loc(st);
    let r2 = next_loc(st);
    let r3 = next_loc(st);
    let rskip = next_loc(st);
    let rlive = next_loc(st);
    let et = set_elem_of(t);
    st = emit_label(st, r1);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, soff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RDX, -1, 1, 0, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_0_R, insn.R_RDX, -1, 1, -1, -1, insn.R_RCX, 64);
    st = emit_slot_bound(st, ioff, r2);
    // Check tombstone at zzdead@16 (index is in %rax from emit_slot_bound)
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, soff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RDX, -1, 1, 16, -1, insn.R_R10, 64);
    st = emit_insn(st, insn.F_MOV_0_R, insn.R_R10, -1, 1, -1, -1, insn.R_RCX, 64);
    st = emit_insn(st, insn.F_TEST_R_R, insn.R_RCX, 64, insn.R_RCX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_JE_L, rlive, 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_M_R, insn.R_R10, -1, 1, 16, -1, insn.R_R10, 64);
    st = emit_insn(st, insn.F_MOVZBQ_M_R, insn.R_R10, insn.R_RAX, 1, 0, -1, insn.R_RCX, 64);
    st = emit_insn(st, insn.F_TEST_R_R, insn.R_RCX, 64, insn.R_RCX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_JNE_L, rskip, 0, 0, 0, 0, 0, 0);
    st = emit_label(st, rlive);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, firstoff, -1, insn.R_RCX, 64);
    st = emit_insn(st, insn.F_TEST_R_R, insn.R_RCX, 64, insn.R_RCX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_JNE_L, r3, 0, 0, 0, 0, 0, 0);
    st = gen_acc_cat_slot(st, aoff, ", ");
    st = emit_label(st, r3);
    st = emit_insn(st, insn.F_MOV_I_D, 0, insn.R_RBP, -1, 1, firstoff, -1, 0);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, soff, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RDX, -1, 1, 0, -1, insn.R_RDX, 64);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, ioff, -1, insn.R_RCX, 64);
    st = elem_load(st, et, insn.R_RDX, insn.R_RCX, insn.R_RAX);
    if (et.k == K.tstr) {
        st = emit_insn(st, insn.F_MOV_R_D, insn.R_RAX, 64, insn.R_RBP, -1, 1, koff, -1);
        st = gen_acc_cat_slot(st, aoff, "\"");
        st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, koff, -1, insn.R_RAX, 64);
        st = gen_acc_cat_rax(st, aoff);
        st = gen_acc_cat_slot(st, aoff, "\"");
    } else {
        st = gen_val_tostr_rax(st, et, path);
        st = gen_acc_cat_rax(st, aoff);
    };
    st = emit_label(st, rskip);
    st = emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, ioff, -1, insn.R_RCX, 64);
    st = emit_insn(st, insn.F_INC_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_R_D, insn.R_RCX, 64, insn.R_RBP, -1, 1, ioff, -1);
    st = emit_insn(st, insn.F_JMP_L, r1, 0, 0, 0, 0, 0, 0);
    st = emit_label(st, r2);
    st = gen_acc_cat_slot(st, aoff, "}");
    emit_insn(st, insn.F_MOV_D_R, insn.R_RBP, -1, 1, aoff, -1, insn.R_RAX, 64)
};

def set_each_live(t: str, s: Node, elem_name: str, body: Node, ln: long, cl: long) -> Node {
    let ks: Node = set_field(s, "keys", ln, cl);
    let dd: Node = set_field(s, "dead", ln, cl);
    let i: Node = n_id(t + "li", ln, cl);
    let n: Node = n_id(t + "ln", ln, cl);
    let live_chk: Node = n_bin("||", n_bin("==", n_call1("len", dd, ln, cl), n_num("0", ln, cl), ln, cl),
        n_bin("==", n_idx(dd, i, ln, cl), n_num("0", ln, cl), ln, cl), ln, cl);
    let inner: [Node] = [];
    inner += n_decl(elem_name, n_idx(ks, i, ln, cl), ln, cl);
    inner += body;
    let lp: [Node] = [];
    lp += n_if(live_chk, block_of(inner, ln, cl), zero_blk(ln, cl), ln, cl);
    lp += n_assign(t + "li", n_bin("+", i, n_num("1", ln, cl), ln, cl), ln, cl);
    lp += n_num("0", ln, cl);
    let seq: [Node] = [];
    seq += n_decl(t + "ln", n_call1("len", ks, ln, cl), ln, cl);
    seq += n_decl(t + "li", n_num("0", ln, cl), ln, cl);
    seq += n_while(n_bin("<", i, n, ln, cl), block_of(lp, ln, cl), ln, cl);
    block_of(seq, ln, cl)
};

def gen_set_algebra(st: EmitSt, a: Node, b: Node, styp: Type, op: str, ln: long, cl: long) -> EmitSt {
    let et = set_elem_of(styp);
    let hashed = map_hashed(et);
    let r = next_uid(st);
    st = r.st;
    let t = "y_sa" + r.uid as str;
    let sa: Node = n_id(t + "a", ln, cl);
    let sb: Node = n_id(t + "b", ln, cl);
    let el: Node = n_id(t + "el", ln, cl);
    let sts: [Node] = [];
    sts += n_decl_typ(t + "a", a, styp, ln, cl);
    sts += n_decl_typ(t + "b", b, styp, ln, cl);
    if (op == "subset") {
        let ok: Node = n_id(t + "ok", ln, cl);
        sts += n_decl(t + "ok", n_num("1", ln, cl), ln, cl);
        let not_in: [Node] = [];
        not_in += n_assign(t + "ok", n_num("0", ln, cl), ln, cl);
        not_in += n_num("0", ln, cl);
        let chk: Node = set_contains_ast(t + "c", sb, el, et, hashed, ln, cl);
        sts += set_each_live(t + "l", sa, t + "el", n_if(n_bin("==", chk, n_num("0", ln, cl), ln, cl), block_of(not_in, ln, cl), zero_blk(ln, cl), ln, cl), ln, cl);
        sts += n_bin("!=", ok, n_num("0", ln, cl), ln, cl);
        return gen(st, block_of(sts, ln, cl));
    };
    if (op == "eq") {
        let ok: Node = n_id(t + "ok", ln, cl);
        sts += n_decl(t + "ok", n_num("0", ln, cl), ln, cl);
        let cmp_body: [Node] = [];
        cmp_body += n_assign(t + "ok", n_num("1", ln, cl), ln, cl);
        let not_in: [Node] = [];
        not_in += n_assign(t + "ok", n_num("0", ln, cl), ln, cl);
        not_in += n_num("0", ln, cl);
        let chk: Node = set_contains_ast(t + "c", sb, el, et, hashed, ln, cl);
        cmp_body += set_each_live(t + "l", sa, t + "el", n_if(n_bin("==", chk, n_num("0", ln, cl), ln, cl), block_of(not_in, ln, cl), zero_blk(ln, cl), ln, cl), ln, cl);
        cmp_body += n_num("0", ln, cl);
        sts += n_if(n_bin("==", set_field(sa, "live", ln, cl), set_field(sb, "live", ln, cl), ln, cl), block_of(cmp_body, ln, cl), zero_blk(ln, cl), ln, cl);
        sts += n_bin("!=", ok, n_num("0", ln, cl), ln, cl);
        return gen(st, block_of(sts, ln, cl));
    };
    let res: Node = n_id(t + "res", ln, cl);
    let empty_s: ArrLit = { eid: 0, k: K.setlit, elems: [], line: ln, col: cl };
    sts += n_decl_typ(t + "res", empty_s, styp, ln, cl);
    if (op == "union") {
        sts += set_each_live(t + "l1", sa, t + "el", set_add_ast(t + "a1", res, el, et, hashed, false, ln, cl), ln, cl);
        sts += set_each_live(t + "l2", sb, t + "el", set_add_ast(t + "a2", res, el, et, hashed, false, ln, cl), ln, cl);
    } else if (op == "intersect") {
        let chk: Node = set_contains_ast(t + "c", sb, el, et, hashed, ln, cl);
        sts += set_each_live(t + "l1", sa, t + "el", n_if(chk, set_add_ast(t + "a1", res, el, et, hashed, false, ln, cl), zero_blk(ln, cl), ln, cl), ln, cl);
    } else {
        let chk: Node = set_contains_ast(t + "c", sb, el, et, hashed, ln, cl);
        sts += set_each_live(t + "l1", sa, t + "el", n_if(n_bin("==", chk, n_num("0", ln, cl), ln, cl), set_add_ast(t + "a1", res, el, et, hashed, false, ln, cl), zero_blk(ln, cl), ln, cl), ln, cl);
    };
    sts += res;
    gen(st, block_of(sts, ln, cl))
};

def set_contains_ast(t: str, s: Node, kval: Node, et: Type, hashed: bool, ln: long, cl: long) -> Node {
    let ks: Node = set_field(s, "keys", ln, cl);
    let i: Node = n_id(t + "i", ln, cl);
    let n: Node = n_id(t + "n", ln, cl);
    let sts: [Node] = [];
    sts += n_decl_typ(t + "k", kval, et, ln, cl);
    if (hashed) {
        sts += n_decl(t + "n", n_call1("len", ks, ln, cl), ln, cl);
        sts += n_decl(t + "i", n_call2("set$find", s, n_id(t + "k", ln, cl), ln, cl), ln, cl);
    } else {
        sts += n_decl(t + "ks", ks, ln, cl);
        sts += n_decl(t + "i", n_num("0", ln, cl), ln, cl);
        sts += n_decl(t + "n", n_call1("len", n_id(t + "ks", ln, cl), ln, cl), ln, cl);
        sts += n_decl(t + "j", n_id(t + "n", ln, cl), ln, cl);
        sts += map_scan(t, ln, cl);
    };
    sts += n_bin("<", i, n, ln, cl);
    block_of(sts, ln, cl)
};

def gen_set_method(st: EmitSt, node: Call) -> EmitSt {
    let dot = node.callee as Dot;
    let key = dot.key;
    let ln = node.line;
    let cl = node.col;
    let styp = infer(st, dot.obj);
    let et = set_elem_of(styp);
    let hashed = map_hashed(et);
    let kesz = elem_bytes(et);
    if (key == "union" || key == "intersect" || key == "diff" || key == "subset") {
        return gen_set_algebra(st, dot.obj, node.args[0], styp, key, ln, cl);
    };
    let r = next_uid(st);
    st = r.st;
    let t = "y_sm" + r.uid as str;
    let s: Node = n_id(t + "s", ln, cl);
    let sts: [Node] = [];
    sts += n_decl_typ(t + "s", dot.obj, styp, ln, cl);
    if (key == "len") {
        sts += set_field(s, "live", ln, cl);
        return gen(st, block_of(sts, ln, cl));
    };
    if (key == "is_empty") {
        sts += n_bin("==", set_field(s, "live", ln, cl), n_num("0", ln, cl), ln, cl);
        return gen(st, block_of(sts, ln, cl));
    };
    if (key == "has") {
        sts += set_contains_ast(t + "h", s, node.args[0], et, hashed, ln, cl);
        return gen(st, block_of(sts, ln, cl));
    };
    if (key == "add") {
        sts += set_add_ast(t + "a", s, node.args[0], et, hashed, true, ln, cl);
        return gen(st, block_of(sts, ln, cl));
    };
    if (key == "clear") {
        let ks: Node = set_field(s, "keys", ln, cl);
        let zi: Node = set_field(s, "zidx", ln, cl);
        let dd: Node = set_field(s, "dead", ln, cl);
        sts += (kesz == 8 ? n_zero_arr_all(t + "k", ks, ln, cl) : n_trunc_arr(ks, n_num("0", ln, cl), ln, cl));
        sts += n_trunc_arr(zi, n_num("0", ln, cl), ln, cl);
        sts += n_trunc_arr(dd, n_num("0", ln, cl), ln, cl);
        sts += n_call2("set$setlive", s, n_num("0", ln, cl), ln, cl);
        return gen(st, block_of(sts, ln, cl));
    };
    if (key == "to_array") {
        let out: Node = n_id(t + "o", ln, cl);
        let el: Node = n_id(t + "el", ln, cl);
        let empty_arr: Node = { eid: 0, k: K.array, elems: [], line: ln, col: cl };
        sts += n_decl_typ(t + "o", empty_arr, normtype({ k: K.tarr, of: et }), ln, cl);
        sts += set_each_live(t + "l", s, t + "el", n_call2("push", out, el, ln, cl), ln, cl);
        sts += out;
        return gen(st, block_of(sts, ln, cl));
    };
    // remove(k) -> bool
    let ks: Node = set_field(s, "keys", ln, cl);
    let zi: Node = set_field(s, "zidx", ln, cl);
    let dd: Node = set_field(s, "dead", ln, cl);
    let i: Node = n_id(t + "i", ln, cl);
    let n: Node = n_id(t + "n", ln, cl);
    let live: Node = n_id(t + "lv", ln, cl);
    let out: Node = n_id(t + "out", ln, cl);
    sts += n_decl_typ(t + "k", node.args[0], et, ln, cl);
    sts += n_decl(t + "out", n_num("0", ln, cl), ln, cl);
    sts += n_decl(t + "n", n_call1("len", ks, ln, cl), ln, cl);
    if (hashed) {
        sts += n_decl(t + "i", n_call2("set$del", s, n_id(t + "k", ln, cl), ln, cl), ln, cl);
    } else {
        sts += n_decl(t + "ks", ks, ln, cl);
        sts += n_decl(t + "i", n_num("0", ln, cl), ln, cl);
        sts += n_decl(t + "j", n_id(t + "n", ln, cl), ln, cl);
        sts += map_scan(t, ln, cl);
    };
    let shift_lp: [Node] = [];
    let sj: Node = n_id(t + "sj", ln, cl);
    let sbody: [Node] = [];
    sbody += { eid: 0, k: K.idxassign, arr: ks, idx: sj, v: n_idx(ks, n_bin("+", sj, n_num("1", ln, cl), ln, cl), ln, cl), line: ln, col: cl };
    sbody += n_assign(t + "sj", n_bin("+", sj, n_num("1", ln, cl), ln, cl), ln, cl);
    sbody += n_num("0", ln, cl);
    shift_lp += n_decl(t + "sj", i, ln, cl);
    shift_lp += n_while(n_bin("<", sj, n_bin("-", n, n_num("1", ln, cl), ln, cl), ln, cl), block_of(sbody, ln, cl), ln, cl);
    shift_lp += (kesz == 8 ? n_zero_slot(ks, n_bin("-", n, n_num("1", ln, cl), ln, cl), ln, cl) : n_num("0", ln, cl));
    shift_lp += n_trunc_arr(ks, n_bin("-", n, n_num("1", ln, cl), ln, cl), ln, cl);
    shift_lp += n_num("0", ln, cl);
    let clear_all: [Node] = [];
    clear_all += (kesz == 8 ? n_zero_arr_all(t + "k", ks, ln, cl) : n_trunc_arr(ks, n_num("0", ln, cl), ln, cl));
    clear_all += n_trunc_arr(zi, n_num("0", ln, cl), ln, cl);
    clear_all += n_trunc_arr(dd, n_num("0", ln, cl), ln, cl);
    clear_all += n_num("0", ln, cl);
    let alloc_dd: [Node] = [];
    let dj: Node = n_id(t + "dj", ln, cl);
    let dbody: [Node] = [];
    dbody += n_call2("push", dd, n_num("0", ln, cl), ln, cl);
    dbody += n_assign(t + "dj", n_bin("+", dj, n_num("1", ln, cl), ln, cl), ln, cl);
    dbody += n_num("0", ln, cl);
    alloc_dd += n_decl(t + "dj", n_num("0", ln, cl), ln, cl);
    alloc_dd += n_while(n_bin("<", dj, n, ln, cl), block_of(dbody, ln, cl), ln, cl);
    let tombstone: [Node] = [];
    tombstone += n_if(n_bin("==", n_call1("len", dd, ln, cl), n_num("0", ln, cl), ln, cl), block_of(alloc_dd, ln, cl), zero_blk(ln, cl), ln, cl);
    tombstone += { eid: 0, k: K.idxassign, arr: dd, idx: i, v: n_num("1", ln, cl), line: ln, col: cl };
    tombstone += (kesz == 8 ? n_zero_slot(ks, i, ln, cl) : n_num("0", ln, cl));
    tombstone += n_if(n_bin(">=", n_bin("*", n_bin("-", n, live, ln, cl), n_num("2", ln, cl), ln, cl), n, ln, cl), set_compact_block(t + "c", s, et, ln, cl), zero_blk(ln, cl), ln, cl);
    tombstone += n_num("0", ln, cl);
    let non_empty_rm: [Node] = [];
    non_empty_rm += n_if(n_bin("==", live, n_num("0", ln, cl), ln, cl), block_of(clear_all, ln, cl), block_of(tombstone, ln, cl), ln, cl);
    let hit_body: [Node] = [];
    hit_body += n_assign(t + "out", n_num("1", ln, cl), ln, cl);
    hit_body += n_decl(t + "lv", n_bin("-", set_field(s, "live", ln, cl), n_num("1", ln, cl), ln, cl), ln, cl);
    hit_body += n_call2("set$setlive", s, live, ln, cl);
    hit_body += n_if(n_bin("==", n_call1("len", zi, ln, cl), n_num("0", ln, cl), ln, cl), block_of(shift_lp, ln, cl), block_of(non_empty_rm, ln, cl), ln, cl);
    hit_body += n_num("0", ln, cl);
    sts += n_if(n_bin("<", i, n, ln, cl), block_of(hit_body, ln, cl), zero_blk(ln, cl), ln, cl);
    sts += n_bin("!=", out, n_num("0", ln, cl), ln, cl);
    gen(st, block_of(sts, ln, cl))
};
