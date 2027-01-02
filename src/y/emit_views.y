// Static-rank array views. A borrowed descriptor is a pointer to the first
// word documented by y_view_shape. The Result form adds two words before it:
// a record descriptor and either the view pointer or a ShapeError code.
// Return storage is supplied by the caller, before the ordinary arguments.

def view_bytes(t: Type) -> long {
    if types.is_value_record(t) { return types.pack_size(t) }
    let rank = types.view_rank(t);
    if rank == 0 { 0 } else { 32 + 16 * rank + (t.k == K.tunion ? 16 : 0) }
}

def view_load(st: EmitSt, base: long, off: long, dst: long) -> EmitSt {
    emit_insn(st, insn.F_MOV_D_R, base, -1, 1, off, -1, dst, 64)
}

def view_store(st: EmitSt, src: long, base: long, off: long) -> EmitSt {
    emit_insn(st, insn.F_MOV_R_D, src, 64, base, -1, 1, off, -1)
}

def view_push(st: EmitSt, reg: long) -> EmitSt {
    emit_insn(st, insn.F_PUSH_R, reg, 64, 0, 0, 0, 0, 0)
}

def view_pop(st: EmitSt, reg: long) -> EmitSt {
    emit_insn(st, insn.F_POP_R, reg, 64, 0, 0, 0, 0, 0)
}

// Copy the descriptor into an inline destination (rdx). Never copy elements.
// A Result's error may be propagated from another call, so copy only its
// discriminant and payload on failure. Rebase the success pointer on copy.
def view_copy(st: EmitSt, t: Type, packed_slot: bool = false) -> EmitSt {
    // A plain record uses the same caller-owned storage protocol as
    // descriptors, without any interior pointers to rebase.
    if types.is_value_record(t) {
        for i in 0..(view_bytes(t) / 8) {
            st = view_load(st, insn.R_RAX, i * 8, insn.R_RCX);
            st = view_store(st, insn.R_RCX, insn.R_RDX, i * 8);
        }
        return emit_insn(st, insn.F_MOV_R_R, insn.R_RDX, 64, insn.R_RAX, 64, 0, 0, 0)
    }
    let rank = types.view_rank(t);
    let done = next_loc(st);
    if t.k == K.tunion {
        let err = ty_desc(st, types.try_parts(t).err);
        st = err.st;
        st = view_load(st, insn.R_RAX, -8, insn.R_RCX);
        st = view_store(st, insn.R_RCX, insn.R_RDX, 0);
        st = emit_insn(st, insn.F_LEA_P_R, -1, -1, 1, 0, err.label, insn.R_R11, 64);
        st = view_load(st, insn.R_RAX, 0, insn.R_RAX);
        st = view_store(st, insn.R_RAX, insn.R_RDX, 8);
        if packed_slot {
            // An Err has no descriptor. Never copy stale frame words
            // (including old GC roots) into the array on that path.
            for i in 0..(4 + 2 * rank) {
                st = emit_insn(st, insn.F_MOV_I_D, 0, insn.R_RDX, -1, 1, 16 + i * 8, -1, 0)
            }
        }
        st = emit_insn(st, insn.F_CMP_R_R, insn.R_R11, 64, insn.R_RCX, 64, 0, 0, 0);
        st = emit_insn(st, insn.F_JE_L, done, 0, 0, 0, 0, 0, 0);
        if packed_slot {
            // Arrays move. Do not store an interior pointer; recreate
            // it from the copied tag on the next element read.
            st = emit_insn(st, insn.F_MOV_I_R, 0, insn.R_R11, 64, 0, 0, 0, 0)
        } else {
            st = emit_insn(st, insn.F_LEA_D_R, insn.R_RDX, -1, 1, 16, -1, insn.R_R11, 64)
        }
        st = view_store(st, insn.R_R11, insn.R_RDX, 8);
    }
    let start = t.k == K.tunion ? 16 : 0;
    for i in 0..(4 + 2 * rank) {
        st = view_load(st, insn.R_RAX, 8 * i, insn.R_RCX);
        st = view_store(st, insn.R_RCX, insn.R_RDX, start + 8 * i);
    }
    if t.k == K.tunion { st = emit_label(st, done); }
    let payload = t.k == K.tunion && !packed_slot ? 8 : 0;
    emit_insn(st, insn.F_LEA_D_R, insn.R_RDX, -1, 1, payload, -1, insn.R_RAX, 64)
}

// A declaration or assignment owns its metadata, not the previous
// iteration's call/row temporary. Only the backing array is shared.
def view_snapshot(st: EmitSt, t: Type, global: long, packed_slot: bool = false) -> EmitSt {
    if global >= 0 {
        st = emit_insn(st, insn.F_LEA_P_R, -1, -1, 1, 0, lbl_new("yb_" + lname(global)), insn.R_RDX, 64)
    } else {
        st = inline_space_reg(st, view_bytes(t), insn.R_RDX)
    }
    view_copy(st, t, packed_slot)
}

// A parameter slot points at the caller's private copy. Keep that
// address stable even across assignments followed by a tail call.
def view_set_param(st: EmitSt, t: Type, off: long) -> EmitSt {
    st = view_load(st, insn.R_RBP, off, insn.R_RDX);
    if t.k == K.tunion {
        st = emit_insn(st, insn.F_ADD_I_R, -8, insn.R_RDX, 64, 0, 0, 0, 0);
    }
    view_copy(st, t)
}

// In an array, an inline Result starts at its tag, not its payload.
def view_pack(st: EmitSt, t: Type) -> EmitSt {
    // Array helpers accept one word by value and wider elements by address.
    if types.is_value_record(t) {
        if view_bytes(t) == 8 { return view_load(st, insn.R_RAX, 0, insn.R_RAX) }
        return view_snapshot(st, t, -1)
    }
    if t.k == K.tunion && types.view_rank(t) > 0 { view_snapshot(st, t, -1, true) } else { st }
}

def view_unpack(st: EmitSt, t: Type) -> EmitSt {
    let done = next_loc(st);
    let err = ty_desc(st, types.try_parts(t).err);
    st = view_load(err.st, insn.R_RAX, 0, insn.R_RDI);
    st = emit_insn(st, insn.F_ADD_I_R, 8, insn.R_RAX, 64, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_LEA_P_R, -1, -1, 1, 0, err.label, insn.R_R8, 64);
    st = emit_insn(st, insn.F_CMP_R_R, insn.R_R8, 64, insn.R_RDI, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_JE_L, done, 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_LEA_D_R, insn.R_RAX, -1, 1, 8, -1, insn.R_RDI, 64);
    emit_label(view_store(st, insn.R_RDI, insn.R_RAX, 0), done)
}

def gen_view(st: EmitSt, node: Call, dot: Dot, base: Type) -> EmitSt {
    let result = infer(st, node);
    let parts = types.try_parts(result);
    let rank = (parts.ok as TFix).n;
    let shape = node.args[0];
    st = gen_push_value(st, dot.obj);
    st = inline_space(st, 48 + 16 * rank);
    st = view_pop(st, insn.R_RDX);
    st = emit_insn(st, insn.F_ADD_I_R, 16, insn.R_RAX, 64, 0, 0, 0, 0);
    if base.k == K.tview {
        for i in 1..4 {
            st = view_load(st, insn.R_RDX, i * 8, insn.R_RCX);
            st = view_store(st, insn.R_RCX, insn.R_RAX, i * 8);
        }
    } else {
        st = view_store(st, insn.R_RDX, insn.R_RAX, 8);
        st = emit_insn(st, insn.F_MOV_I_D, 0, insn.R_RAX, -1, 1, 16, -1, 0);
        st = view_load(st, insn.R_RDX, 0, insn.R_RCX);
        st = view_store(st, insn.R_RCX, insn.R_RAX, 24);
    }
    st = view_push(st, insn.R_RAX);
    if shape.k == K.array {
        for i, dim in (shape as ArrLit).elems {
            st = gen(st, dim);
            st = view_load(st, insn.R_RSP, 0, insn.R_RDX);
            st = view_store(st, insn.R_RAX, insn.R_RDX, 32 + i * 16);
        }
    } else if shape.k == K.arrrep {
        // [size(); N] evaluates size exactly once, like an ordinary repeat.
        st = gen(st, (shape as ArrRep).v);
        st = view_load(st, insn.R_RSP, 0, insn.R_RDX);
        for i in 0..rank {
            st = view_store(st, insn.R_RAX, insn.R_RDX, 32 + i * 16);
        }
    } else {
        st = gen(st, shape);
        st = view_load(st, insn.R_RAX, 16, insn.R_RAX);
        st = view_load(st, insn.R_RSP, 0, insn.R_RDX);
        for i in 0..rank {
            st = view_load(st, insn.R_RAX, i * 8, insn.R_RCX);
            st = view_store(st, insn.R_RCX, insn.R_RDX, 32 + i * 16);
        }
    }
    st = emit_insn(st, insn.F_PUSH_I, rank, 0, 0, 0, 0, 0, 0);
    st = gen_runtime_call(st, "y_view_shape", 8);
    st = view_pop(st, insn.R_RDX);
    let err = ty_desc(st, parts.err);
    let ok = ty_desc(err.st, types.union_member(result, normtype({ k: K.trec, fields: [{ name: "value", opt: false, typ: parts.ok }] })));
    st = ok.st;
    let finish = next_loc(st);
    st = emit_insn(st, insn.F_LEA_P_R, -1, -1, 1, 0, err.label, insn.R_RCX, 64);
    st = emit_insn(st, insn.F_TEST_R_R, insn.R_RAX, 64, insn.R_RAX, 64, 0, 0, 0);
    st = emit_insn(st, insn.F_JNE_L, finish, 0, 0, 0, 0, 0, 0);
    st = emit_insn(st, insn.F_LEA_P_R, -1, -1, 1, 0, ok.label, insn.R_RCX, 64);
    st = emit_insn(st, insn.F_MOV_R_R, insn.R_RDX, 64, insn.R_RAX, 64, 0, 0, 0);
    st = emit_label(st, finish);
    st = view_store(st, insn.R_RCX, insn.R_RDX, -16);
    st = view_store(st, insn.R_RAX, insn.R_RDX, -8);
    emit_insn(st, insn.F_LEA_D_R, insn.R_RDX, -1, 1, -8, -1, insn.R_RAX, 64)
}

// Resolve contiguous chained indices without materializing the intermediate
// rows. Check each axis before evaluating the next index. On exit rdx holds
// the original header and rcx the absolute index, or rax an aliasing subview.
def gen_view_index(st: EmitSt, arr: Node, idx: Node) -> EmitSt {
    let axes: [Node] = [idx];
    while arr.k == K.index {
        let sub = arr as Index;
        let parent = infer(st, sub.arr);
        // A rank-one index can itself yield a View-valued element.
        // That is a new descriptor, not another axis of its container.
        if parent.k != K.tview || (parent as TFix).n == 1 { break }
        axes += sub.idx;
        arr = sub.arr;
    }
    let t = infer(st, arr);
    let rank = (t as TFix).n;
    // The usual v[y][x] needs no intermediate stack traffic. A general
    // index can call code that rebinds the receiver, so freeze its shape
    // first (but still read the current backing length at the final load).
    let simple = true;
    for axis in axes {
        if axis.k != K.num && !(axis.k == K.id && rcx_free_leaf(st, axis)) { simple = false; }
    }
    st = gen(st, arr);
    if !simple { st = view_snapshot(st, t, -1); }
    st = emit_insn(st, insn.F_MOV_R_R, insn.R_RAX, 64, insn.R_RDX, 64, 0, 0, 0);
    st = view_load(st, insn.R_RDX, 16, insn.R_RCX);
    for i in 0..len(axes) {
        if !simple { st = view_push(view_push(st, insn.R_RDX), insn.R_RCX); }
        st = gen(st, axes[len(axes) - 1 - i]);
        if !simple { st = view_pop(view_pop(st, insn.R_RCX), insn.R_RDX); }
        st = emit_insn(st, insn.F_CMP_M_R, insn.R_RDX, -1, 1, 32 + 16 * i, -1, insn.R_RAX, 64);
        st = emit_insn(st, insn.F_JAE_L, lbl_new("y_oob"), 0, 0, 0, 0, 0, 0);
        if i + 1 < rank {
            st = view_load(st, insn.R_RDX, 40 + 16 * i, insn.R_R11);
            st = emit_insn(st, insn.F_IMUL_R_R, insn.R_R11, 64, insn.R_RAX, 64, 0, 0, 0);
        }
        st = emit_insn(st, insn.F_ADD_R_R, insn.R_RAX, 64, insn.R_RCX, 64, 0, 0, 0);
    }
    let left = rank - len(axes);
    if !left { return view_load(st, insn.R_RDX, 8, insn.R_RDX) }
    st = inline_space(st, 32 + 16 * left);
    st = view_store(st, insn.R_RCX, insn.R_RAX, 16);
    st = view_load(st, insn.R_RDX, 8, insn.R_RCX);
    st = view_store(st, insn.R_RCX, insn.R_RAX, 8);
    let first = 32 + 16 * len(axes);
    st = view_load(st, insn.R_RDX, first - 8, insn.R_RCX);
    st = view_store(st, insn.R_RCX, insn.R_RAX, 24);
    for i in 0..(2 * left) {
        st = view_load(st, insn.R_RDX, first + 8 * i, insn.R_RCX);
        if !i { st = view_store(st, insn.R_RCX, insn.R_RAX, 0); }
        st = view_store(st, insn.R_RCX, insn.R_RAX, 32 + 8 * i);
    }
    st
}

def view_bounds(st: EmitSt) -> EmitSt {
    st = emit_insn(st, insn.F_CMP_M_R, insn.R_RDX, -1, 1, 0, -1, insn.R_RCX, 64);
    emit_insn(st, insn.F_JAE_L, lbl_new("y_oob"), 0, 0, 0, 0, 0, 0)
}

def gen_view_sample(st: EmitSt, node: Call, dot: Dot, elem: Type) -> EmitSt {
    let pad = dot.key == "at";
    // Reserve a word outside the helper's arguments. Evaluate the pad
    // last, exactly once, even when the requested element is in bounds.
    if pad { st = emit_insn(st, insn.F_PUSH_I, 0, 0, 0, 0, 0, 0, 0); }
    st = gen(st, dot.obj);
    st = view_snapshot(st, infer(st, dot.obj), -1);
    st = view_push(st, insn.R_RAX);
    st = gen_push_value(st, node.args[0]);
    st = gen_push_value(st, node.args[1]);
    if pad {
        st = gen_as(st, node.args[2], elem);
        st = view_store(st, insn.R_RAX, insn.R_RSP, 24);
    }
    st = emit_insn(st, insn.F_PUSH_I, pad ? 1 : 0, 0, 0, 0, 0, 0, 0);
    st = gen_runtime_call(st, "y_view_sample", 24);
    st = view_pop(st, insn.R_RDX);
    st = emit_insn(st, insn.F_MOV_R_R, insn.R_RAX, 64, insn.R_RCX, 64, 0, 0, 0);
    let done = next_loc(st);
    if pad {
        st = view_pop(st, insn.R_RAX);
        st = emit_insn(st, insn.F_TEST_R_R, insn.R_RCX, 64, insn.R_RCX, 64, 0, 0, 0);
        st = emit_insn(st, insn.F_JS_L, done, 0, 0, 0, 0, 0, 0);
    }
    st = view_load(st, insn.R_RDX, 8, insn.R_RDX);
    st = elem_load(view_bounds(st), elem, insn.R_RDX, insn.R_RCX, insn.R_RAX);
    emit_label(st, done)
}

// Attach a descriptor to the existing record/capture allocation in rax.
def inline_view_field(st: EmitSt, field: Type, slot: long, dest: long) -> EmitSt {
    st = view_push(st, insn.R_RAX);
    st = emit_insn(st, insn.F_LEA_D_R, insn.R_RAX, -1, 1, dest, -1, insn.R_RDX, 64);
    st = view_load(st, insn.R_RAX, slot, insn.R_RAX);
    st = view_copy(st, field);
    st = view_pop(st, insn.R_RDX);
    st = view_store(st, insn.R_RAX, insn.R_RDX, slot);
    emit_insn(st, insn.F_MOV_R_R, insn.R_RDX, 64, insn.R_RAX, 64, 0, 0, 0)
}

// Freeze a field as it is evaluated, before the next initializer can
// replace the source descriptor. A spread may overwrite the same slot.
// gen_reclit keeps the base of the record in rcx between stores.
def embed_literal_field(st: EmitSt, record: Type, slots: [str], key: str) -> EmitSt {
    let field = rec_field_type(record, key);
    if !types.inline_value(field) { return st }
    let dest = 8 * len(slots) + 16;
    for i, name in slots {
        if name == key {
            st = emit_insn(st, insn.F_MOV_R_R, insn.R_RCX, 64, insn.R_RAX, 64, 0, 0, 0);
            st = inline_view_field(st, field, 8 + i * 8, dest);
            return emit_insn(st, insn.F_MOV_R_R, insn.R_RAX, 64, insn.R_RCX, 64, 0, 0, 0)
        }
        dest += view_bytes(rec_field_type(record, name));
    }
    st
}
