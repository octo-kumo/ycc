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
    t.k == K.tlong || t.k == K.tbool || t.k == K.tfloat || t.k == K.tbyte || t.k == K.tint
};

// The array header is in %rax: mark the block its data pointer names as
// pointer-free. The header keeps the data pointer in word 2, and that block's
// own header word (the one before its payload) carries the flags, so bit 2 is
// where y_gc_drain looks. Only for element types that cannot hold a reference.
def mark_pf_arr(st: EmitSt, t: Type) -> EmitSt {
    if (elem_pf(t)) {
        st = emit_insn(st, insn.F_MOV_D_R, insn.R_RAX, -1, 1, 16, -1, insn.R_RDX, 64);
        st = emit_insn(st, insn.F_MOV_D_R, insn.R_RDX, -1, 1, -8, -1, insn.R_RCX, 64);
        st = emit_insn(st, insn.F_MOV_I_R, 4, insn.R_R8, 64, 0, 0, 0, 0);
        st = emit_insn(st, insn.F_OR_R_R, insn.R_R8, 64, insn.R_RCX, 64, 0, 0, 0);
        emit_insn(st, insn.F_MOV_R_D, insn.R_RCX, 64, insn.R_RDX, -1, 1, -8, -1)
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
    st = gen_as(st, args[1], elem);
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
    t.k == K.tlong || t.k == K.tbool || t.k == K.tbyte || t.k == K.tint || t.k == K.tfloat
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
        if i >= 0 && i < len(st.unit.array_defs) { return st.unit.array_defs[i].func }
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
        if fn.k != K.func { return no }
        let f = fn as Func;
        if f.label != "" || f.body.k != K.block || len(f.params) > 2 { return no }
        let stmts = (f.body as Block).stmts;
        if len(stmts) != 1 || !fusion_expr(stmts[0], f.params) { return no }
        let signature = infer(st, stage.args[0]);
        if signature.k != K.tfunc { return no }
        let ft = signature as TFunc;
        if !fusion_scalar(ft.ret) || !ft.args.all(t => fusion_scalar(t)) { return no }
        let first = j == len(stages) - 1;
        let idx = i;
        if !first && key != "reduce" && len(f.params) == 2 {
            idx = n_id(q.prefix + "idx" + j as str, ln, cl);
            setup += n_decl(idx.v, zero, ln, cl)
        }
        // Use typed bindings to preserve argument conversions, including
        // byte promotion. Renaming has made the parameter names unique.
        let args = key == "reduce" ? args2(out, value) : args2(value, idx);
        for p in 0..len(f.params) { body += n_decl_typ(f.params[p], args[p], ft.args[p], ln, cl) }
        if first || (key != "reduce" && len(f.params) == 2) {
            body += n_assign(idx.v, n_bin("+", idx, one, ln, cl), ln, cl)
        }
        if key == "filter" {
            let skip: Node = { eid: 0, k: K.kw_continue, v: "", line: ln, col: cl };
            let reject: Node = { eid: 0, k: K.un, op: "!", e: stmts[0], line: ln, col: cl };
            body += n_if(reject, skip, no, ln, cl)
        } else if key == "map" {
            value = n_id(q.prefix + "v" + j as str, ln, cl);
            body += n_decl_typ(value.v, stmts[0], ft.ret, ln, cl)
        } else {
            body += n_assign(out.v, stmts[0], ln, cl)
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
    let t1 = "y_t" + r.uid as str;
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
        st = emit_insn(st, insn.F_JNZ_L, r, 0, 0, 0, 0, 0, 0);
        st = emit_insn(st, insn.F_MOV_R_R, insn.R_R10, 64, insn.R_RDX, 64, 0, 0, 0);
        st
    }
};

// [v; n] as a first-class expression: allocate a heap header
// {len, cap, data...}, fill every slot with v, leave the address in %rax.
// Usable anywhere (let, assign, call argument, return), not just `let`.
def gen_arrrep(st: EmitSt, node: ArrRep) -> EmitSt {
    gen_arrrep_esz(st, node, elem_bytes(infer(st, node.v)), type_node({ k: K.tnone }))
};

// Same, with the element width supplied by the declaration (`let b:
// [byte; 4] = [0; 4]` — the literal's own elements infer as long), and
// `ety` the element type the fill value converts to (store_elem_type).
def gen_arrrep_esz(st: EmitSt, node: ArrRep, esz: long, ety: Type, local: bool = false) -> EmitSt {
    let n = node.n;
    st = gen_as(st, node.v, ety);
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
    st = reserve_array(st, n, esz, insn.R_RDX, local);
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
    let width = types.int_width(elem);
    let op = insn.F_MOV_M_R;
    if (width == 8) { op = insn.F_MOVZBQ_M_R; }
    else if (width == -8) { op = insn.F_MOVSBQ_M_R; }
    else if (width == 16) { op = insn.F_MOVZWQ_M_R; }
    else if (width == -16) { op = insn.F_MOVSWQ_M_R; }
    else if (width == 32) { op = insn.F_MOVL_M_R; }
    else if (width == -32) { op = insn.F_MOVSLQ_M_R; };
    emit_insn(st, op, dst, idx, elem_bytes(elem), 0, -1, dst, width == 32 ? 32 : 64)
};

def elem_store(st: EmitSt, esz: long, base: long, idx: long, offset: long, src: long) -> EmitSt {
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
def reserve_array(st: EmitSt, n: long, esz: long, dr: long, local: bool) -> EmitSt {
    let size = arr_header_size() + arr_alloc_size(esz, n);
    if local && n >= 0 && n <= frame_object_max() && frame_fits(st, size) {
        st = reserve_object(st, size, true);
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

// map$keys / map$vals / map$boxes: the slot read `m.keys` used to be, now
// that a dot on a map is an entry (see map_field). The map is a record of
// boxes, keys, vals in that order.
def gen_map_field(st: EmitSt, node: Call, name: str) -> EmitSt {
    let args: [Node] = node.args;
    st = gen(st, args[0]);
    let slot = 0;
    if (name == "map$keys") { slot = 1 } else if (name == "map$vals") { slot = 2 } else if (name == "map$zidx") { slot = 3 };
    gen_slot_move(st, slot, false)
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

// Heap array literal [v, ...]: a data block of arr_alloc_size(esz, n) and a
// separate arr_header_size() header {len, cap, data}; the values are stored
// into the data block through the header's pointer. The header address (an
// 8-byte value like any other) is the expression value.
def gen_array(st: EmitSt, node: ArrLit) -> EmitSt {
    let at = infer(st, node);
    let gsz = arr_elem_bytes(at);
    gen_array_esz(st, node, gsz, store_elem_type(at, gsz))
};

def gen_array_esz(st: EmitSt, node: ArrLit, esz: long, ety: Type, local: bool = false) -> EmitSt {
    let elems: [Node] = node.elems;
    let ek = ety.k;
    let imms: [long] = [];
    foreach (e in elems) {
        let im = if (ek == K.tlong || ek == K.tbyte || ek == K.tbool) { rec_leaf_imm(e) } else { -1 };
        imms += im;
        if (im < 0) {
            st = gen_as(st, e, ety);
            st = emit_insn(st, insn.F_PUSH_R, insn.R_RAX, 64, 0, 0, 0, 0, 0);
        };
    };
    let n = len(elems);
    let dr = n > 0 ? insn.R_R11 : insn.R_RDX;
    let depth = st.slots;
    st = reserve_array(st, n, esz, dr, local);
    st = emit_insn(st, insn.F_MOV_R_R, insn.R_RAX, 64, insn.R_R10, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_MOV_I_0, n, insn.R_R10, -1, 1, -1, -1, 0);
    st = emit_insn(st, insn.F_MOV_I_D, n, insn.R_R10, -1, 1, 8, -1, 0);
    st = emit_insn(st, insn.F_MOV_R_D, dr, 64, insn.R_R10, -1, 1, 16, -1);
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
    if (depth == st.slots && elem_pf(ety)) { st = emit_insn(st, insn.F_OR_I_D, 4, dr, -1, 1, -8, -1, 0); };
    emit_insn(st, insn.F_MOV_R_R, insn.R_R10, 64, insn.R_RAX, 64, 0, 0, 0)
};

def gen_len(st: EmitSt, node: Call) -> EmitSt {
    let arg = node.args[0];
    if (arg.k == K.str || arg.k == K.bstr) {
        return emit_insn(st, insn.F_MOV_I_R, len((arg as Leaf).v), insn.R_RAX, 64, 0, 0, 0, 0);
    };
    let at = infer(st, arg);
    if (at.k == K.tmap) {
        return gen(st, n_call1("len", map_field(arg, "keys", node.line, node.col), node.line, node.col));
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
    st = emit_push_imm(st, pesz);
    gen_runtime_call(st, "y_arr_push", (len(node.args) * 8 + 8))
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

// `arr += other` with one element type (gen_opassign_arr makes the call,
// a name no program can write): y_arr_extend appends other's elements in
// bulk.
def gen_push_all(st: EmitSt, node: Call) -> EmitSt {
    let pargs: [Node] = node.args;
    let pesz = arr_elem_bytes(infer(st, pargs[0]));
    if pargs[1].k == K.slice {
        st = gen_extend_slice(st, pargs[0], pargs[1] as Slice, pesz)
    } else {
        st = gen_push_args_as(st, node, []);
        st = emit_push_imm(st, pesz);
        st = gen_runtime_call(st, "y_arr_extend", 24)
    }
    mark_pf_arr(st, arr_elem_of(infer(st, pargs[0])))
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
    st = emit_insn(st, insn.F_LEA_D_R, insn.R_RBP, -1, 1, data, -1, insn.R_RCX, 64);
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
    } else if (ek == K.tlong || ek == K.tint || ek == K.tbyte || ek == K.tbool || ek == K.tfloat || ek == K.tbigint) {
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
    st = emit_insn(st, insn.F_PUSH_R, insn.R_RCX, 64, 0, 0, 0, 0, 0);
    st = gen_runtime_call(st, scalar_string_helper(elem), 8);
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
    if (hashed) {
        // the hash index (rt.y y_map_note_*): empty until the map outgrows the scan
        let zarr: ArrLit = { eid: 0, k: K.array, elems: [], line: ln, col: cl };
        rkeys += "zidx";
        rvals += zarr;
    };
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

def gen_map_get(st: EmitSt, node: Index, mode: str) -> EmitSt {
    let ln = node.line;
    let cl = node.col;
    let r = next_uid(st);
    st = r.st;
    let t = "y_t" + r.uid as str;
    let m: Node = n_id(t + "m", ln, cl);
    let i: Node = n_id(t + "i", ln, cl);
    let n: Node = n_id(t + "n", ln, cl);
    let sts: [Node] = [];
    sts += n_decl(t + "m", node.arr, ln, cl);
    sts += n_decl(t + "k", node.idx, ln, cl);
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
    gen(st, block_of(sts, ln, cl))
};

def map_field(m: Node, field: str, ln: long, cl: long) -> Node {
    let name = "map$" + field;
    n_call1(name, m, ln, cl)
};

def gen_map_set(st: EmitSt, node: IdxAssign) -> EmitSt {
    let ln = node.line;
    let cl = node.col;
    let r = next_uid(st);
    st = r.st;
    let t = "y_t" + r.uid as str;
    let m: Node = n_id(t + "m", ln, cl);
    let k: Node = n_id(t + "k", ln, cl);
    let i: Node = n_id(t + "i", ln, cl);
    let n: Node = n_id(t + "n", ln, cl);
    let v: Node = n_id(t + "v", ln, cl);
    let mt = unfold(infer(st, node.arr));
    let vt: Type = type_node({ k: K.tunk });
    if (mt.k == K.tmap) { let mm = mt as TMap; vt = mm.of; };
    let sts: [Node] = [];
    sts += n_decl(t + "m", node.arr, ln, cl);
    sts += n_decl(t + "k", node.idx, ln, cl);
    sts += n_decl_typ(t + "v", node.v, vt, ln, cl);
    sts = map_locate(st, node.arr, t, sts, ln, cl);
    let hit: [Node] = [];
    hit += { eid: 0, k: K.idxassign, arr: map_field(m, "vals", ln, cl), idx: i, v: v, line: ln, col: cl };
    hit += { eid: 0, k: K.idxassign, arr: map_field(m, "boxes", ln, cl), idx: i, v: n_id("none", ln, cl), line: ln, col: cl };
    hit += n_num("0", ln, cl);
    let grow: [Node] = [];
    grow += n_call2("push", map_field(m, "keys", ln, cl), k, ln, cl);
    grow += n_call2("push", map_field(m, "vals", ln, cl), v, ln, cl);
    grow += n_call2("push", map_field(m, "boxes", ln, cl), n_id("none", ln, cl), ln, cl);
    if (map_hashed(map_key_of(mt))) { grow += n_call1("map$note", m, ln, cl); };
    grow += n_num("0", ln, cl);
    sts += n_if(n_bin("<", i, n, ln, cl), block_of(hit, ln, cl), block_of(grow, ln, cl), ln, cl);
    sts += v;
    gen(st, block_of(sts, ln, cl))
};
