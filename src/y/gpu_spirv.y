// gpu_spirv.y -- Lower `compute` (C) Y functions directly to SPIR-V 1.3 binary
// words for Vulkan compute shaders. Zero optional capabilities required for
// f32/i32/u32/bool kernels; adds Int64/Float64 only when used.

import parser from "./parser.y";
import types from "./types.y";
import facts from "./checked.y";

export {
    spv_compile_kernel, compile_map_kernel, compile_filter_kernel, compile_reduce_kernel,
    spv_parse_int,
    PK_I64, PK_I32, PK_U32, PK_F32, PK_F64, PK_BOOL, PK_BUF_BASE,
    KernelBlob,
};

// Parameter kind codes shared with KernelDesc in .rodata and std.gpu runtime.
const PK_I64 = 0;
const PK_I32 = 1;
const PK_U32 = 2;
const PK_F32 = 3;
const PK_F64 = 4;
const PK_BOOL = 5;
const PK_BUF_BASE = 16;

type KernelBlob = {
    ok: bool,
    err: str,
    words: [long],
    n_params: long,
    n_bufs: long,
    pc_bytes: long,
    local_x: long,
    local_y: long,
    local_z: long,
    flags: long,
    param_kinds: [long],
    pc_offsets: [long],
    f32_lit_words: [long],
    f32_lit_strs: [str],
};

// SPIR-V constants.
const SPV_MAGIC = 0x07230203;
const SPV_VER_1_3 = 0x00010300;

const CAP_SHADER = 1;
const CAP_FLOAT64 = 10;
const CAP_INT64 = 11;

const EXEC_GLCOMPUTE = 5;
const EXEC_MODE_LOCAL_SIZE = 17;

const SC_INPUT = 1;
const SC_WORKGROUP = 4;
const SC_FUNCTION = 7;
const SC_PUSH_CONSTANT = 9;
const SC_STORAGE_BUFFER = 12;

const DEC_ARRAY_STRIDE = 6;
const DEC_BLOCK = 2;
const DEC_BUILTIN = 11;
const DEC_BINDING = 33;
const DEC_DESC_SET = 34;
const DEC_OFFSET = 35;

const BI_WORKGROUP_ID = 26;
const BI_LOCAL_ID = 27;
const BI_GLOBAL_ID = 28;

// Opcodes (word 0 = (word_count << 16) | opcode).
const OP_EXT_INST_IMPORT = 11;
const OP_EXT_INST = 12;
const OP_MEMORY_MODEL = 14;
const OP_ENTRY_POINT = 15;
const OP_EXECUTION_MODE = 16;
const OP_CAPABILITY = 17;
const OP_TYPE_VOID = 19;
const OP_TYPE_BOOL = 20;
const OP_TYPE_INT = 21;
const OP_TYPE_FLOAT = 22;
const OP_TYPE_VECTOR = 23;
const OP_TYPE_ARRAY = 28;
const OP_TYPE_RUNTIME_ARRAY = 29;
const OP_TYPE_STRUCT = 30;
const OP_TYPE_POINTER = 32;
const OP_TYPE_FUNCTION = 33;
const OP_CONSTANT_TRUE = 41;
const OP_CONSTANT_FALSE = 42;
const OP_CONSTANT = 43;
const OP_FUNCTION = 54;
const OP_FUNCTION_END = 56;
const OP_VARIABLE = 59;
const OP_LOAD = 61;
const OP_STORE = 62;
const OP_ACCESS_CHAIN = 65;
const OP_DECORATE = 71;
const OP_MEMBER_DECORATE = 72;
const OP_COMPOSITE_EXTRACT = 81;
const OP_CONVERT_F_TO_S = 110;
const OP_CONVERT_F_TO_U = 109;
const OP_CONVERT_S_TO_F = 111;
const OP_CONVERT_U_TO_F = 112;
const OP_U_CONVERT = 113;
const OP_S_CONVERT = 114;
const OP_F_CONVERT = 115;
const OP_BITCAST = 124;
const OP_S_NEGATE = 126;
const OP_F_NEGATE = 127;
const OP_I_ADD = 128;
const OP_F_ADD = 129;
const OP_I_SUB = 130;
const OP_F_SUB = 131;
const OP_I_MUL = 132;
const OP_F_MUL = 133;
const OP_U_DIV = 134;
const OP_S_DIV = 135;
const OP_F_DIV = 136;
const OP_U_MOD = 137;
const OP_F_REM = 140;
const OP_LOGICAL_EQUAL = 164;
const OP_LOGICAL_NOT_EQUAL = 165;
const OP_LOGICAL_OR = 166;
const OP_LOGICAL_AND = 167;
const OP_LOGICAL_NOT = 168;
const OP_SELECT = 169;
const OP_I_EQUAL = 170;
const OP_I_NOT_EQUAL = 171;
const OP_U_GREATER_THAN = 172;
const OP_S_GREATER_THAN = 173;
const OP_U_GREATER_THAN_EQUAL = 174;
const OP_S_GREATER_THAN_EQUAL = 175;
const OP_U_LESS_THAN = 176;
const OP_S_LESS_THAN = 177;
const OP_U_LESS_THAN_EQUAL = 178;
const OP_S_LESS_THAN_EQUAL = 179;
const OP_F_ORD_EQUAL = 180;
const OP_F_UNORD_NOT_EQUAL = 183;
const OP_F_ORD_LESS_THAN = 184;
const OP_F_ORD_GREATER_THAN = 186;
const OP_F_ORD_LESS_THAN_EQUAL = 188;
const OP_F_ORD_GREATER_THAN_EQUAL = 190;
const OP_SHIFT_RIGHT_LOGICAL = 194;
const OP_SHIFT_RIGHT_ARITH = 195;
const OP_SHIFT_LEFT = 196;
const OP_BITWISE_OR = 197;
const OP_BITWISE_XOR = 198;
const OP_BITWISE_AND = 199;
const OP_NOT = 200;
const OP_CONTROL_BARRIER = 224;
const OP_ATOMIC_COMPARE_EXCHANGE = 230;
const OP_ATOMIC_I_ADD = 234;
const OP_ATOMIC_S_MIN = 236;
const OP_ATOMIC_U_MIN = 237;
const OP_ATOMIC_S_MAX = 238;
const OP_ATOMIC_U_MAX = 239;
const OP_LABEL = 248;
const OP_BRANCH = 249;
const OP_BRANCH_COND = 250;
const OP_LOOP_MERGE = 246;
const OP_SELECTION_MERGE = 247;
const OP_RETURN = 253;

// GLSL.std.450 extended instruction numbers.
const GLSL_ROUND = 1;
const GLSL_FABS = 4;
const GLSL_SABS = 5;
const GLSL_FLOOR = 8;
const GLSL_CEIL = 9;
const GLSL_SIN = 13;
const GLSL_COS = 14;
const GLSL_TANH = 21;
const GLSL_EXP = 27;
const GLSL_LOG = 28;
const GLSL_SQRT = 31;
const GLSL_FMIN = 37;
const GLSL_UMIN = 38;
const GLSL_SMIN = 39;
const GLSL_FMAX = 40;
const GLSL_UMAX = 41;
const GLSL_SMAX = 42;
const GLSL_FCLAMP = 43;
const GLSL_UCLAMP = 44;
const GLSL_SCLAMP = 45;
const GLSL_FMA = 50;

// Internal scalar value tags inside the emitter.
const VK_VOID = 0;
const VK_BOOL = 1;
const VK_I32 = 2;
const VK_U32 = 3;
const VK_F32 = 4;
const VK_I64 = 5;
const VK_F64 = 6;

type SpvVal = { id: long, vk: long };
type SpvLocal = { name: str, ptr: long, vk: long };
type SpvBuf = { name: str, var_id: long, elem_vk: long, binding: long, len_member: long, is_shared: bool, shared_cap: long };

type SpvSt = {
    next_id: long,
    err: str,
    use_i64: bool,
    use_f64: bool,
    use_gid: bool,
    use_lid: bool,
    use_wid: bool,
    checked: CheckedUnit,
    result_ptr: long,
    result_vk: long,

    // Pre-allocated type IDs.
    t_void: long,
    t_bool: long,
    t_i32: long,
    t_u32: long,
    t_f32: long,
    t_i64: long,
    t_f64: long,
    t_v3u32: long,
    t_fn_void: long,
    t_ptr_in_v3u32: long,
    t_ptr_in_u32: long,

    ext_glsl: long,
    v_gid: long,
    v_lid: long,
    v_wid: long,

    // Sections emitted in order at finish.
    decs: [long],
    types: [long],
    globals: [long],
    entry_vars: [long],
    locals_code: [long],
    body_code: [long],

    // Constant deduplication.
    const_keys: [str],
    const_ids: [long],
    ptr_keys: [str],
    ptr_ids: [long],

    // Bindings / locals / push constants.
    bufs: [SpvBuf],
    shared_vars: [SpvBuf],
    locals: [SpvLocal],
    pc_types: [long],
    pc_offsets: [long],
    pc_bytes: long,
    pc_struct_t: long,
    pc_ptr_t: long,
    pc_var: long,
    param_kinds: [long],
    local_x: long,
    local_y: long,
    local_z: long,
    terminated: bool,
    break_stack: [long],
    cont_stack: [long],
    consts_i32: [str],
    consts_i32_v: [long],
    f32_lit_off: [long],
    f32_lit_txt: [str],
};

def new_id(st: SpvSt) -> long {
    let id = st.next_id;
    st.next_id = id + 1;
    id
};

def emit_op(buf: [long], op: long, args: [long]) -> void {
    buf += ((len(args) + 1) << 16) | op;
    for i in 0..len(args) { buf += args[i]; };
};

def emit_str_words(buf: [long], s: str) -> void {
    let n = len(s);
    let w = 0;
    let shift = 0;
    for i in 0..n {
        w = w | ((s[i] & 0xff) << shift);
        shift += 8;
        if (shift == 32) {
            buf += w;
            w = 0;
            shift = 0;
        };
    };
    buf += w;
};

def op_len_str(s: str) -> long { (len(s) / 4) + 1 };

def emit_entry_point(buf: [long], fn_id: long, name: str, iface: [long]) -> void {
    let wc = 3 + op_len_str(name) + len(iface);
    buf += (wc << 16) | OP_ENTRY_POINT;
    buf += EXEC_GLCOMPUTE;
    buf += fn_id;
    emit_str_words(buf, name);
    for i in 0..len(iface) { buf += iface[i]; };
};

def emit_ext_import(buf: [long], id: long, name: str) -> void {
    let wc = 2 + op_len_str(name);
    buf += (wc << 16) | OP_EXT_INST_IMPORT;
    buf += id;
    emit_str_words(buf, name);
};

def spv_fail(st: SpvSt, msg: str) -> void {
    if (st.err == "") { st.err = msg; };
};

def spv_parse_int(s: str) -> long {
    let i = 0;
    let neg = false;
    if (len(s) > 0 && s[0] == '-') { neg = true; i = 1; };
    let base = 10;
    if (i + 1 < len(s) && s[i] == '0') {
        let p = s[i + 1];
        if (p == 'x' || p == 'X') { base = 16; i += 2; }
        else if (p == 'b' || p == 'B') { base = 2; i += 2; }
        else if (p == 'o' || p == 'O') { base = 8; i += 2; };
    };
    let v = 0;
    while (i < len(s)) {
        let c = s[i];
        if (c == '_') { i += 1; continue; };
        let d = -1;
        if (c >= '0' && c <= '9') { d = c - '0'; }
        else if (c >= 'a' && c <= 'f') { d = 10 + (c - 'a'); }
        else if (c >= 'A' && c <= 'F') { d = 10 + (c - 'A'); };
        if (d < 0 || d >= base) { break; };
        v = v * base + d;
        i += 1;
    };
    neg ? -v : v
};

def norm_gpu_call_name(callee: Node) -> str {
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

def alloc_temp_local(st: SpvSt, vk: long) -> long {
    let ptr_t = get_ptr_type(st, SC_FUNCTION, spv_type_id(st, vk));
    let ptr = new_id(st);
    emit_op(st.locals_code, OP_VARIABLE, [ptr_t, ptr, SC_FUNCTION]);
    ptr
};

def spv_vk_of_type(t: Type) -> long {
    if (t.k == K.tf32) { VK_F32 }
    else if (t.k == K.tfloat) { VK_F64 }
    else if (t.k == K.tint) {
        let w = types.int_width(t);
        if (w == 32) { VK_U32 } else if (w == -32) { VK_I32 }
        else if (w == -64) { VK_I64 }
        else { -1 }
    }
    else if (t.k == K.tbool) { VK_BOOL }
    else if (t.k == K.tlong) { VK_I32 }
    else if (t.k == K.tvoid) { VK_VOID }
    else { -1 }
};

def spv_scalar_pk(t: Type) -> long {
    if (t.k == K.tf32) { PK_F32 }
    else if (t.k == K.tfloat) { PK_F64 }
    else if (t.k == K.tint) {
        let w = types.int_width(t);
        if (w == 32) { PK_U32 } else if (w == -32) { PK_I32 }
        else if (w == -64) { PK_I64 }
        else { -1 }
    }
    else if (t.k == K.tbool) { PK_BOOL }
    else if (t.k == K.tlong) { PK_I32 }
    else { -1 }
};

def spv_pk_of_type(t: Type) -> long {
    if (t.k == K.tarr) {
        let et = types.arr_elem_of(t);
        let ev = if (et.k == K.tlong) { PK_I64 } else { spv_scalar_pk(et) };
        if (ev < 0 || ev == PK_BOOL) { -1 } else { PK_BUF_BASE + ev }
    } else { spv_scalar_pk(t) }
};

def spv_type_id(st: SpvSt, vk: long) -> long {
    if (vk == VK_BOOL) { st.t_bool }
    else if (vk == VK_I32) { st.t_i32 }
    else if (vk == VK_U32) { st.t_u32 }
    else if (vk == VK_F32) { st.t_f32 }
    else if (vk == VK_I64) { st.t_i64 }
    else if (vk == VK_F64) { st.t_f64 }
    else { st.t_void }
};

def vk_elem_bytes(vk: long) -> long {
    if (vk == VK_I64 || vk == VK_F64) { 8 } else { 4 }
};

def get_ptr_type(st: SpvSt, sc: long, elem_t: long) -> long {
    let key = sc as str + ":" + elem_t as str;
    for i in 0..len(st.ptr_keys) {
        if (st.ptr_keys[i] == key) { return st.ptr_ids[i]; };
    };
    let id = new_id(st);
    emit_op(st.types, OP_TYPE_POINTER, [id, sc, elem_t]);
    st.ptr_keys += key;
    st.ptr_ids += id;
    id
};

def get_const_u32(st: SpvSt, v: long) -> long {
    let w = v & 0xffffffff;
    let key = "u:" + w as str;
    for i in 0..len(st.const_keys) {
        if (st.const_keys[i] == key) { return st.const_ids[i]; };
    };
    let id = new_id(st);
    emit_op(st.types, OP_CONSTANT, [st.t_u32, id, w]);
    st.const_keys += key;
    st.const_ids += id;
    id
};

def get_const_i32(st: SpvSt, v: long) -> long {
    let w = v & 0xffffffff;
    let key = "i:" + w as str;
    for i in 0..len(st.const_keys) {
        if (st.const_keys[i] == key) { return st.const_ids[i]; };
    };
    let id = new_id(st);
    emit_op(st.types, OP_CONSTANT, [st.t_i32, id, w]);
    st.const_keys += key;
    st.const_ids += id;
    id
};

def get_const_i64(st: SpvSt, v: long) -> long {
    st.use_i64 = true;
    let lo = v & 0xffffffff;
    let hi = (v >>> 32) & 0xffffffff;
    let key = "I:" + lo as str + ":" + hi as str;
    for i in 0..len(st.const_keys) {
        if (st.const_keys[i] == key) { return st.const_ids[i]; };
    };
    let id = new_id(st);
    emit_op(st.types, OP_CONSTANT, [st.t_i64, id, lo, hi]);
    st.const_keys += key;
    st.const_ids += id;
    id
};

def get_const_f32_bits(st: SpvSt, bits: long) -> long {
    let w = bits & 0xffffffff;
    let key = "f:" + w as str;
    for i in 0..len(st.const_keys) {
        if (st.const_keys[i] == key) { return st.const_ids[i]; };
    };
    let id = new_id(st);
    emit_op(st.types, OP_CONSTANT, [st.t_f32, id, w]);
    st.const_keys += key;
    st.const_ids += id;
    id
};

def get_const_bool(st: SpvSt, b: bool) -> long {
    let key = b ? "b:1" : "b:0";
    for i in 0..len(st.const_keys) {
        if (st.const_keys[i] == key) { return st.const_ids[i]; };
    };
    let id = new_id(st);
    emit_op(st.types, b ? OP_CONSTANT_TRUE : OP_CONSTANT_FALSE, [st.t_bool, id]);
    st.const_keys += key;
    st.const_ids += id;
    id
};

def get_const_f32_lit(st: SpvSt, txt: str) -> long {
    let key = "fl:" + txt;
    for i in 0..len(st.const_keys) {
        if (st.const_keys[i] == key) { return st.const_ids[i]; };
    };
    let id = new_id(st);
    let patch_off = len(st.types) + 3;
    emit_op(st.types, OP_CONSTANT, [st.t_f32, id, 0]);
    st.f32_lit_off += patch_off;
    st.f32_lit_txt += txt;
    st.const_keys += key;
    st.const_ids += id;
    id
};

def find_local(st: SpvSt, name: str) -> long {
    let i = len(st.locals) - 1;
    while (i >= 0) {
        if (st.locals[i].name == name) { return i; };
        i = i - 1;
    };
    -1
};

def find_buf(st: SpvSt, name: str) -> long {
    for i in 0..len(st.bufs) {
        if (st.bufs[i].name == name) { return i; };
    };
    -1
};

def ensure_local(st: SpvSt, name: str, vk: long) -> long {
    let pt = get_ptr_type(st, SC_FUNCTION, spv_type_id(st, vk));
    let ptr = new_id(st);
    emit_op(st.locals_code, OP_VARIABLE, [pt, ptr, SC_FUNCTION]);
    st.locals += { name: name, ptr: ptr, vk: vk };
    ptr
};

def pc_add_scalar(st: SpvSt, vk: long) -> long {
    if (vk == VK_I64) { st.use_i64 = true; };
    if (vk == VK_F64) { st.use_f64 = true; };
    let sz = vk_elem_bytes(vk);
    let align = sz;
    let off = (st.pc_bytes + align - 1) & ~(align - 1);
    let idx = len(st.pc_types);
    st.pc_types += spv_type_id(st, vk);
    st.pc_offsets += off;
    st.pc_bytes = off + sz;
    idx
};

def load_pc_member(st: SpvSt, member_idx: long, vk: long) -> SpvVal {
    let idx_c = get_const_u32(st, member_idx);
    let pt = get_ptr_type(st, SC_PUSH_CONSTANT, spv_type_id(st, vk));
    let ptr = new_id(st);
    emit_op(st.body_code, OP_ACCESS_CHAIN, [pt, ptr, st.pc_var, idx_c]);
    let res = new_id(st);
    emit_op(st.body_code, OP_LOAD, [spv_type_id(st, vk), res, ptr]);
    { id: res, vk: vk }
};

def spv_cast(st: SpvSt, v: SpvVal, dst_vk: long) -> SpvVal {
    if (v.vk == dst_vk) { return v; };
    if (dst_vk == VK_F32) {
        let id = new_id(st);
        if (v.vk == VK_I32 || v.vk == VK_I64) {
            emit_op(st.body_code, OP_CONVERT_S_TO_F, [st.t_f32, id, v.id]);
        } else if (v.vk == VK_U32) {
            emit_op(st.body_code, OP_CONVERT_U_TO_F, [st.t_f32, id, v.id]);
        } else if (v.vk == VK_F64) {
            emit_op(st.body_code, OP_F_CONVERT, [st.t_f32, id, v.id]);
        } else {
            return v;
        };
        return { id: id, vk: VK_F32 };
    };
    if (dst_vk == VK_F64) {
        st.use_f64 = true;
        let id = new_id(st);
        if (v.vk == VK_F32) {
            emit_op(st.body_code, OP_F_CONVERT, [st.t_f64, id, v.id]);
        } else if (v.vk == VK_I32 || v.vk == VK_I64) {
            emit_op(st.body_code, OP_CONVERT_S_TO_F, [st.t_f64, id, v.id]);
        } else if (v.vk == VK_U32) {
            emit_op(st.body_code, OP_CONVERT_U_TO_F, [st.t_f64, id, v.id]);
        } else { return v; };
        return { id: id, vk: VK_F64 };
    };
    if (dst_vk == VK_I32) {
        let id = new_id(st);
        if (v.vk == VK_U32) {
            emit_op(st.body_code, OP_BITCAST, [st.t_i32, id, v.id]);
        } else if (v.vk == VK_I64) {
            emit_op(st.body_code, OP_S_CONVERT, [st.t_i32, id, v.id]);
        } else if (v.vk == VK_F32 || v.vk == VK_F64) {
            emit_op(st.body_code, OP_CONVERT_F_TO_S, [st.t_i32, id, v.id]);
        } else if (v.vk == VK_BOOL) {
            emit_op(st.body_code, OP_SELECT, [st.t_i32, id, v.id, get_const_i32(st, 1), get_const_i32(st, 0)]);
        } else { return v; };
        return { id: id, vk: VK_I32 };
    };
    if (dst_vk == VK_U32) {
        let id = new_id(st);
        if (v.vk == VK_I32) {
            emit_op(st.body_code, OP_BITCAST, [st.t_u32, id, v.id]);
        } else if (v.vk == VK_I64) {
            emit_op(st.body_code, OP_U_CONVERT, [st.t_u32, id, v.id]);
        } else if (v.vk == VK_F32 || v.vk == VK_F64) {
            emit_op(st.body_code, OP_CONVERT_F_TO_U, [st.t_u32, id, v.id]);
        } else if (v.vk == VK_BOOL) {
            emit_op(st.body_code, OP_SELECT, [st.t_u32, id, v.id, get_const_u32(st, 1), get_const_u32(st, 0)]);
        } else { return v; };
        return { id: id, vk: VK_U32 };
    };
    if (dst_vk == VK_I64) {
        st.use_i64 = true;
        let id = new_id(st);
        if (v.vk == VK_I32) { emit_op(st.body_code, OP_S_CONVERT, [st.t_i64, id, v.id]); }
        else if (v.vk == VK_U32) {
            let tmp = new_id(st);
            emit_op(st.body_code, OP_S_CONVERT, [st.t_i64, tmp, v.id]);
            emit_op(st.body_code, OP_BITWISE_AND, [st.t_i64, id, tmp, get_const_i64(st, 0xffffffff)]);
        }
        else if (v.vk == VK_F32 || v.vk == VK_F64) { emit_op(st.body_code, OP_CONVERT_F_TO_S, [st.t_i64, id, v.id]); }
        else { return v; };
        return { id: id, vk: VK_I64 };
    };
    v
};

def promote_pair(a: long, b: long) -> long {
    if (a == b) { return a; };
    if (a == VK_F64 || b == VK_F64) { return VK_F64; };
    if (a == VK_F32 || b == VK_F32) { return VK_F32; };
    if (a == VK_I64 || b == VK_I64) { return VK_I64; };
    if (a == VK_U32 || b == VK_U32) { return VK_U32; };
    VK_I32
};

def buf_elem_ptr(st: SpvSt, bi: long, idx: SpvVal) -> long {
    let b = st.bufs[bi];
    let ii = spv_cast(st, idx, VK_I32);
    let sc = b.is_shared ? SC_WORKGROUP : SC_STORAGE_BUFFER;
    let pt = get_ptr_type(st, sc, spv_type_id(st, b.elem_vk));
    let ptr = new_id(st);
    if (b.is_shared) {
        emit_op(st.body_code, OP_ACCESS_CHAIN, [pt, ptr, b.var_id, ii.id]);
    } else {
        emit_op(st.body_code, OP_ACCESS_CHAIN, [pt, ptr, b.var_id, get_const_i32(st, 0), ii.id]);
    };
    ptr
};

def load_builtin_comp(st: SpvSt, kind: str, comp: long) -> SpvVal {
    let var_id = 0;
    if (kind == "gid") {
        st.use_gid = true;
        if (st.v_gid == 0) {
            st.v_gid = new_id(st);
            emit_op(st.decs, OP_DECORATE, [st.v_gid, DEC_BUILTIN, BI_GLOBAL_ID]);
            emit_op(st.globals, OP_VARIABLE, [st.t_ptr_in_v3u32, st.v_gid, SC_INPUT]);
            st.entry_vars += st.v_gid;
        };
        var_id = st.v_gid;
    } else if (kind == "lid") {
        st.use_lid = true;
        if (st.v_lid == 0) {
            st.v_lid = new_id(st);
            emit_op(st.decs, OP_DECORATE, [st.v_lid, DEC_BUILTIN, BI_LOCAL_ID]);
            emit_op(st.globals, OP_VARIABLE, [st.t_ptr_in_v3u32, st.v_lid, SC_INPUT]);
            st.entry_vars += st.v_lid;
        };
        var_id = st.v_lid;
    } else {
        st.use_wid = true;
        if (st.v_wid == 0) {
            st.v_wid = new_id(st);
            emit_op(st.decs, OP_DECORATE, [st.v_wid, DEC_BUILTIN, BI_WORKGROUP_ID]);
            emit_op(st.globals, OP_VARIABLE, [st.t_ptr_in_v3u32, st.v_wid, SC_INPUT]);
            st.entry_vars += st.v_wid;
        };
        var_id = st.v_wid;
    };
    let cp = new_id(st);
    emit_op(st.body_code, OP_ACCESS_CHAIN, [st.t_ptr_in_u32, cp, var_id, get_const_u32(st, comp)]);
    let val = new_id(st);
    emit_op(st.body_code, OP_LOAD, [st.t_u32, val, cp]);
    let ival = new_id(st);
    emit_op(st.body_code, OP_BITCAST, [st.t_i32, ival, val]);
    { id: ival, vk: VK_I32 }
};

def emit_glsl1(st: SpvSt, inst: long, v: SpvVal) -> SpvVal {
    let f = if (v.vk == VK_F64) { v } else { spv_cast(st, v, VK_F32) };
    let t = spv_type_id(st, f.vk);
    let id = new_id(st);
    emit_op(st.body_code, OP_EXT_INST, [t, id, st.ext_glsl, inst, f.id]);
    { id: id, vk: f.vk }
};

def emit_expr(st: SpvSt, node: Node, hint_vk: long) -> SpvVal {
    if (node.k == K.num) {
        let s = (node as Leaf).v;
        if (types.num_is_f32(s) || types.is_untyped_float_lit(node)) {
            return { id: get_const_f32_lit(st, s), vk: VK_F32 };
        };
        let n = spv_parse_int(s);
        if (hint_vk == VK_F32) {
            return { id: get_const_f32_lit(st, n as str + ".0"), vk: VK_F32 };
        };
        if (hint_vk == VK_I64) {
            return { id: get_const_i64(st, n), vk: VK_I64 };
        };
        if (hint_vk == VK_U32) {
            return { id: get_const_u32(st, n), vk: VK_U32 };
        };
        return { id: get_const_i32(st, n), vk: VK_I32 };
    } else if (node.k == K.bool) {
        let s = (node as Leaf).v;
        return { id: get_const_bool(st, s == "true"), vk: VK_BOOL };
    } else if (node.k == K.id) {
        let name = (node as Leaf).v;
        let li = find_local(st, name);
        if (li >= 0) {
            let loc = st.locals[li];
            let id = new_id(st);
            emit_op(st.body_code, OP_LOAD, [spv_type_id(st, loc.vk), id, loc.ptr]);
            return { id: id, vk: loc.vk };
        };
        for i in 0..len(st.consts_i32) {
            if (st.consts_i32[i] == name) {
                return { id: get_const_i32(st, st.consts_i32_v[i]), vk: VK_I32 };
            };
        };
        spv_fail(st, "unsupported identifier in GPU kernel: '" + name + "'");
        return { id: get_const_i32(st, 0), vk: VK_I32 };
    } else if (node.k == K.index) {
        let ix = node as Index;
        if (ix.arr.k != K.id) { spv_fail(st, "GPU kernel index requires buffer variable"); return { id: get_const_i32(st, 0), vk: VK_I32 }; };
        let bname = (ix.arr as Leaf).v;
        let bi = find_buf(st, bname);
        if (bi < 0) { spv_fail(st, "unknown buffer in GPU kernel: '" + bname + "'"); return { id: get_const_i32(st, 0), vk: VK_I32 }; };
        let idx = emit_expr(st, ix.idx, VK_I32);
        let ptr = buf_elem_ptr(st, bi, idx);
        let evk = st.bufs[bi].elem_vk;
        let id = new_id(st);
        emit_op(st.body_code, OP_LOAD, [spv_type_id(st, evk), id, ptr]);
        return { id: id, vk: evk };
    } else if (node.k == K.un) {
        let u = node as Un;
        let v = emit_expr(st, u.e, hint_vk);
        if (u.op == "-") {
            let id = new_id(st);
            if (v.vk == VK_F32 || v.vk == VK_F64) {
                emit_op(st.body_code, OP_F_NEGATE, [spv_type_id(st, v.vk), id, v.id]);
            } else {
                emit_op(st.body_code, OP_S_NEGATE, [spv_type_id(st, v.vk), id, v.id]);
            };
            return { id: id, vk: v.vk };
        } else if (u.op == "!") {
            let id = new_id(st);
            emit_op(st.body_code, OP_LOGICAL_NOT, [st.t_bool, id, v.id]);
            return { id: id, vk: VK_BOOL };
        } else if (u.op == "~") {
            let id = new_id(st);
            emit_op(st.body_code, OP_NOT, [spv_type_id(st, v.vk), id, v.id]);
            return { id: id, vk: v.vk };
        };
        v
    } else if (node.k == K.bin) {
        let b = node as Bin;
        if (b.op == "&&" || b.op == "||") {
            let l = emit_expr(st, b.l, VK_BOOL);
            let res_ptr = alloc_temp_local(st, VK_BOOL);
            emit_op(st.body_code, OP_STORE, [res_ptr, l.id]);
            let l_rhs = new_id(st);
            let l_merge = new_id(st);
            emit_op(st.body_code, OP_SELECTION_MERGE, [l_merge, 0]);
            if (b.op == "&&") {
                emit_op(st.body_code, OP_BRANCH_COND, [l.id, l_rhs, l_merge]);
            } else {
                emit_op(st.body_code, OP_BRANCH_COND, [l.id, l_merge, l_rhs]);
            };
            emit_op(st.body_code, OP_LABEL, [l_rhs]);
            st.terminated = false;
            let r = emit_expr(st, b.r, VK_BOOL);
            if (!st.terminated) {
                emit_op(st.body_code, OP_STORE, [res_ptr, r.id]);
                emit_op(st.body_code, OP_BRANCH, [l_merge]);
            };
            emit_op(st.body_code, OP_LABEL, [l_merge]);
            st.terminated = false;
            let id = new_id(st);
            emit_op(st.body_code, OP_LOAD, [st.t_bool, id, res_ptr]);
            return { id: id, vk: VK_BOOL };
        };
        let lv = emit_expr(st, b.l, hint_vk);
        let rv = emit_expr(st, b.r, lv.vk);
        emit_binary(st, b.op, lv, rv)
    } else if (node.k == K.narrow || node.k == K.cast) {
        let a = node as Narrow;
        let tvk = spv_vk_of_type(a.typ);
        if (tvk < 0) { spv_fail(st, "unsupported cast in GPU kernel"); };
        // Convert the result, not the operands (e.g. (3 / 2) as f32).
        let v = emit_expr(st, a.e, a.e.k == K.num ? tvk : -1);
        spv_cast(st, v, tvk)
    } else if (node.k == K.kw_if) {
        // Short-circuit value-producing if expression via structured CFG + temp local.
        let ifs = node as If;
        if (!ifs.has_else) {
            emit_stmt(st, node);
            return { id: 0, vk: VK_VOID };
        };
        let result = facts.checked_type(st.checked, node);
        let cvk = spv_vk_of_type(result);
        if (result.k == K.tlong && hint_vk == VK_I64) { cvk = VK_I64; };
        if (result.k == K.tfloat && hint_vk == VK_F32) { cvk = VK_F32; };
        if (cvk < 0) {
            spv_fail(st, "unsupported conditional result in GPU kernel");
            return { id: 0, vk: VK_VOID };
        };
        if (cvk == VK_VOID) {
            emit_stmt(st, node);
            return { id: 0, vk: VK_VOID };
        };
        let res_ptr = alloc_temp_local(st, cvk);
        let cond = emit_expr(st, ifs.cond, VK_BOOL);
        let l_then = new_id(st);
        let l_else = new_id(st);
        let l_merge = new_id(st);
        emit_op(st.body_code, OP_SELECTION_MERGE, [l_merge, 0]);
        emit_op(st.body_code, OP_BRANCH_COND, [cond.id, l_then, l_else]);
        emit_op(st.body_code, OP_LABEL, [l_then]);
        st.terminated = false;
        let tv = spv_cast(st, emit_expr(st, ifs.then, cvk), cvk);
        if (!st.terminated) {
            emit_op(st.body_code, OP_STORE, [res_ptr, tv.id]);
            emit_op(st.body_code, OP_BRANCH, [l_merge]);
        };
        emit_op(st.body_code, OP_LABEL, [l_else]);
        st.terminated = false;
        let ev = spv_cast(st, emit_expr(st, ifs.els, cvk), cvk);
        if (!st.terminated) {
            emit_op(st.body_code, OP_STORE, [res_ptr, ev.id]);
            emit_op(st.body_code, OP_BRANCH, [l_merge]);
        };
        emit_op(st.body_code, OP_LABEL, [l_merge]);
        st.terminated = false;
        let id = new_id(st);
        emit_op(st.body_code, OP_LOAD, [spv_type_id(st, cvk), id, res_ptr]);
        { id, vk: cvk }
    } else if (node.k == K.call) {
        let c = node as Call;
        let cname = norm_gpu_call_name(c.callee);
        if (cname == "len" && len(c.args) == 1 && c.args[0].k == K.id) {
            let bi = find_buf(st, (c.args[0] as Leaf).v);
            if (bi < 0) { spv_fail(st, "len() in GPU kernel requires a buffer parameter"); return { id: get_const_i32(st, 0), vk: VK_I32 }; };
            if (st.bufs[bi].is_shared) { return { id: get_const_i32(st, st.bufs[bi].shared_cap), vk: VK_I32 }; };
            return load_pc_member(st, st.bufs[bi].len_member, VK_I32);
        } else if (cname == "gpu_global_id") { return load_builtin_comp(st, "gid", 0); }
        else if (cname == "gpu_global_id_y") { return load_builtin_comp(st, "gid", 1); }
        else if (cname == "gpu_global_id_z") { return load_builtin_comp(st, "gid", 2); }
        else if (cname == "gpu_local_id") { return load_builtin_comp(st, "lid", 0); }
        else if (cname == "gpu_local_id_y") { return load_builtin_comp(st, "lid", 1); }
        else if (cname == "gpu_group_id") { return load_builtin_comp(st, "wid", 0); }
        else if (cname == "gpu_group_id_y") { return load_builtin_comp(st, "wid", 1); }
        else if (cname == "gpu_group_size") { return { id: get_const_i32(st, st.local_x), vk: VK_I32 }; }
        else if (cname == "gpu_barrier") {
            let scope_wg = get_const_u32(st, 2); // Workgroup
            let sem_acqrel_wg = get_const_u32(st, 0x108); // AcquireRelease | WorkgroupMemory
            emit_op(st.body_code, OP_CONTROL_BARRIER, [scope_wg, scope_wg, sem_acqrel_wg]);
            return { id: 0, vk: VK_VOID };
        } else if ((cname == "sqrtf" || cname == "sqrt") && len(c.args) == 1) {
            return emit_glsl1(st, GLSL_SQRT, emit_expr(st, c.args[0], VK_F32));
        } else if (cname == "abs" && len(c.args) == 1) {
            let v = emit_expr(st, c.args[0], hint_vk);
            if (v.vk == VK_U32) { return v; };
            let id = new_id(st);
            let is_f = v.vk == VK_F32 || v.vk == VK_F64;
            emit_op(st.body_code, OP_EXT_INST, [spv_type_id(st, v.vk), id, st.ext_glsl, is_f ? GLSL_FABS : GLSL_SABS, v.id]);
            return { id, vk: v.vk };
        } else if ((cname == "min" || cname == "max") && len(c.args) == 2) {
            let a = emit_expr(st, c.args[0], hint_vk);
            let b = emit_expr(st, c.args[1], a.vk);
            let cvk = promote_pair(a.vk, b.vk);
            a = spv_cast(st, a, cvk);
            b = spv_cast(st, b, cvk);
            let ext = if (cvk == VK_F32 || cvk == VK_F64) { if (cname == "min") { GLSL_FMIN } else { GLSL_FMAX } }
                else if (cvk == VK_U32) { if (cname == "min") { GLSL_UMIN } else { GLSL_UMAX } }
                else { if (cname == "min") { GLSL_SMIN } else { GLSL_SMAX } };
            let id = new_id(st);
            emit_op(st.body_code, OP_EXT_INST, [spv_type_id(st, cvk), id, st.ext_glsl, ext, a.id, b.id]);
            return { id, vk: cvk };
        } else if (cname == "clamp" && len(c.args) == 3) {
            let x = emit_expr(st, c.args[0], hint_vk);
            let lo = spv_cast(st, emit_expr(st, c.args[1], x.vk), x.vk);
            let hi = spv_cast(st, emit_expr(st, c.args[2], x.vk), x.vk);
            let ext = if (x.vk == VK_F32 || x.vk == VK_F64) { GLSL_FCLAMP } else if (x.vk == VK_U32) { GLSL_UCLAMP } else { GLSL_SCLAMP };
            let id = new_id(st);
            emit_op(st.body_code, OP_EXT_INST, [spv_type_id(st, x.vk), id, st.ext_glsl, ext, x.id, lo.id, hi.id]);
            return { id, vk: x.vk };
        } else if (cname == "exp" && len(c.args) == 1) { return emit_glsl1(st, GLSL_EXP, emit_expr(st, c.args[0], VK_F32)); }
        else if (cname == "log" && len(c.args) == 1) { return emit_glsl1(st, GLSL_LOG, emit_expr(st, c.args[0], VK_F32)); }
        else if (cname == "sin" && len(c.args) == 1) { return emit_glsl1(st, GLSL_SIN, emit_expr(st, c.args[0], VK_F32)); }
        else if (cname == "cos" && len(c.args) == 1) { return emit_glsl1(st, GLSL_COS, emit_expr(st, c.args[0], VK_F32)); }
        else if (cname == "tanh" && len(c.args) == 1) { return emit_glsl1(st, GLSL_TANH, emit_expr(st, c.args[0], VK_F32)); }
        else if (cname == "floor" && len(c.args) == 1) { return emit_glsl1(st, GLSL_FLOOR, emit_expr(st, c.args[0], VK_F32)); }
        else if (cname == "ceil" && len(c.args) == 1) { return emit_glsl1(st, GLSL_CEIL, emit_expr(st, c.args[0], VK_F32)); }
        else if (cname == "round" && len(c.args) == 1) { return emit_glsl1(st, GLSL_ROUND, emit_expr(st, c.args[0], VK_F32)); }
        else if (cname == "fma" && len(c.args) == 3) {
            let a = spv_cast(st, emit_expr(st, c.args[0], VK_F32), VK_F32);
            let b = spv_cast(st, emit_expr(st, c.args[1], VK_F32), VK_F32);
            let d = spv_cast(st, emit_expr(st, c.args[2], VK_F32), VK_F32);
            let id = new_id(st);
            emit_op(st.body_code, OP_EXT_INST, [st.t_f32, id, st.ext_glsl, GLSL_FMA, a.id, b.id, d.id]);
            return { id, vk: VK_F32 };
        } else if (cname in ["atomic_add", "atomic_min", "atomic_max", "atomic_cas"] && c.args[0].k == K.id) {
            let bi = find_buf(st, (c.args[0] as Leaf).v);
            if (bi < 0) { spv_fail(st, cname + " requires a buffer variable"); return { id: get_const_i32(st, 0), vk: VK_I32 }; };
            let evk = st.bufs[bi].elem_vk;
            if (evk != VK_I32 && evk != VK_U32) {
                spv_fail(st, "GPU atomics require i32 or u32 elements");
                return { id: get_const_i32(st, 0), vk: VK_I32 };
            };
            let idx = emit_expr(st, c.args[1], VK_I32);
            let ptr = buf_elem_ptr(st, bi, idx);
            let val = spv_cast(st, emit_expr(st, c.args[2], evk), evk);
            let scope = get_const_u32(st, st.bufs[bi].is_shared ? 2 : 1); // Workgroup or Device
            let sem_rel = get_const_u32(st, 0); // Relaxed
            let id = new_id(st);
            if (cname == "atomic_cas") {
                let newv = spv_cast(st, emit_expr(st, c.args[3], evk), evk);
                emit_op(st.body_code, OP_ATOMIC_COMPARE_EXCHANGE, [spv_type_id(st, evk), id, ptr, scope, sem_rel, sem_rel, newv.id, val.id]);
                return { id, vk: evk };
            };
            let op = if (cname == "atomic_add") { OP_ATOMIC_I_ADD }
                else if (cname == "atomic_min") { if (evk == VK_U32) { OP_ATOMIC_U_MIN } else { OP_ATOMIC_S_MIN } }
                else { if (evk == VK_U32) { OP_ATOMIC_U_MAX } else { OP_ATOMIC_S_MAX } };
            emit_op(st.body_code, op, [spv_type_id(st, evk), id, ptr, scope, sem_rel, val.id]);
            return { id, vk: evk };
        };
        spv_fail(st, "unsupported call in GPU kernel: '" + cname + "'");
        { id: get_const_i32(st, 0), vk: VK_I32 }
    } else if (node.k == K.void) {
        { id: 0, vk: VK_VOID }
    } else if (node.k == K.block) {
        let bl = node as Block;
        let last: SpvVal = { id: 0, vk: VK_VOID };
        for i in 0..len(bl.stmts) {
            if (st.terminated) { break; };
            let s = bl.stmts[i];
            if (i == len(bl.stmts) - 1 && s.k != K.decl && s.k != K.assign && s.k != K.idxassign && s.k != K.opassign && s.k != K.incdec && s.k != K.ret && s.k != K.forrange && s.k != K.kw_while) {
                last = emit_expr(st, s, hint_vk);
            } else {
                emit_stmt(st, s);
            };
        };
        last
    } else {
        spv_fail(st, "unsupported expression kind in GPU kernel: " + node.k as str);
        { id: get_const_i32(st, 0), vk: VK_I32 }
    }
};

def emit_binary(st: SpvSt, op: str, left: SpvVal, right: SpvVal) -> SpvVal {
    let vk = promote_pair(left.vk, right.vk);
    let l = spv_cast(st, left, vk);
    let r = spv_cast(st, right, vk);
    let is_f = vk == VK_F32 || vk == VK_F64;
    let is_u = vk == VK_U32;
    if op == "%" && !is_f && !is_u {
        // OpSRem is undefined for negative operands in Vulkan. Y truncates
        // signed division toward zero. Reuse the already evaluated operands.
        let typ = spv_type_id(st, vk);
        let quotient = new_id(st);
        let product = new_id(st);
        let rem = new_id(st);
        emit_op(st.body_code, OP_S_DIV, [typ, quotient, l.id, r.id]);
        emit_op(st.body_code, OP_I_MUL, [typ, product, quotient, r.id]);
        emit_op(st.body_code, OP_I_SUB, [typ, rem, l.id, product]);
        return { id: rem, vk }
    }
    let code = if (op == "+") { is_f ? OP_F_ADD : OP_I_ADD }
        else if (op == "-") { is_f ? OP_F_SUB : OP_I_SUB }
        else if (op == "*") { is_f ? OP_F_MUL : OP_I_MUL }
        else if (op == "/") { is_f ? OP_F_DIV : (is_u ? OP_U_DIV : OP_S_DIV) }
        else if (op == "%") { is_f ? OP_F_REM : OP_U_MOD }
        else if (op == "&") { OP_BITWISE_AND }
        else if (op == "|") { OP_BITWISE_OR }
        else if (op == "^") { OP_BITWISE_XOR }
        else if (op == "<<") { OP_SHIFT_LEFT }
        else if (op == ">>") { is_u ? OP_SHIFT_RIGHT_LOGICAL : OP_SHIFT_RIGHT_ARITH }
        else if (op == ">>>") { OP_SHIFT_RIGHT_LOGICAL }
        else if (op == "==") { is_f ? OP_F_ORD_EQUAL : (vk == VK_BOOL ? OP_LOGICAL_EQUAL : OP_I_EQUAL) }
        else if (op == "!=") { is_f ? OP_F_UNORD_NOT_EQUAL : (vk == VK_BOOL ? OP_LOGICAL_NOT_EQUAL : OP_I_NOT_EQUAL) }
        else if (op == "<") { is_f ? OP_F_ORD_LESS_THAN : (is_u ? OP_U_LESS_THAN : OP_S_LESS_THAN) }
        else if (op == ">") { is_f ? OP_F_ORD_GREATER_THAN : (is_u ? OP_U_GREATER_THAN : OP_S_GREATER_THAN) }
        else if (op == "<=") { is_f ? OP_F_ORD_LESS_THAN_EQUAL : (is_u ? OP_U_LESS_THAN_EQUAL : OP_S_LESS_THAN_EQUAL) }
        else if (op == ">=") { is_f ? OP_F_ORD_GREATER_THAN_EQUAL : (is_u ? OP_U_GREATER_THAN_EQUAL : OP_S_GREATER_THAN_EQUAL) }
        else { spv_fail(st, "unsupported operator in GPU kernel: " + op); 0 };
    let result = op in ["==", "!=", "<", ">", "<=", ">="] ? VK_BOOL : vk;
    let id = new_id(st);
    emit_op(st.body_code, code, [spv_type_id(st, result), id, l.id, r.id]);
    { id, vk: result }
};

def emit_stmt(st: SpvSt, node: Node) -> void {
    if (st.terminated) { return; };
    if (node.k == K.void) { return; };
    if (node.k == K.block) {
        let bl = node as Block;
        for i in 0..len(bl.stmts) {
            if (st.terminated) { break; };
            emit_stmt(st, bl.stmts[i]);
        };
    } else if (node.k == K.decl) {
        let d = node as Decl;
        let hint = spv_vk_of_type(d.typ);
        // Support `let tile = gpu_shared_f32(256)` etc.
        if (d.v.k == K.call) {
            let cc = d.v as Call;
            let cn = if (cc.callee.k == K.id) { (cc.callee as Leaf).v } else { "" };
            if ((cn == "gpu_shared_f32" || cn == "gpu_shared_i32" || cn == "gpu_shared_u32") && len(cc.args) == 1 && cc.args[0].k == K.num) {
                let cap = spv_parse_int((cc.args[0] as Leaf).v);
                if (cap <= 0 || cap > 16384) { spv_fail(st, "gpu_shared size must be 1..16384"); return; };
                let evk = if (cn == "gpu_shared_f32") { VK_F32 } else if (cn == "gpu_shared_u32") { VK_U32 } else { VK_I32 };
                let arr_t = new_id(st);
                emit_op(st.types, OP_TYPE_ARRAY, [arr_t, spv_type_id(st, evk), get_const_u32(st, cap)]);
                let ptr_t = get_ptr_type(st, SC_WORKGROUP, arr_t);
                let vid = new_id(st);
                emit_op(st.globals, OP_VARIABLE, [ptr_t, vid, SC_WORKGROUP]);
                st.bufs += { name: d.name, var_id: vid, elem_vk: evk, binding: -1, len_member: -1, is_shared: true, shared_cap: cap };
                return;
            };
        };
        if (hint < 0 && d.typ.k != K.tnone && d.typ.k != K.tunk) {
            spv_fail(st, "unsupported local type in GPU kernel");
            return;
        };
        let v = emit_expr(st, d.v, hint);
        if (hint >= 0) { v = spv_cast(st, v, hint); };
        let ptr = ensure_local(st, d.name, v.vk);
        emit_op(st.body_code, OP_STORE, [ptr, v.id]);
    } else if (node.k == K.assign) {
        let a = node as Assign;
        let li = find_local(st, a.name);
        if (li < 0) { spv_fail(st, "unknown variable in GPU kernel: '" + a.name + "'"); return; };
        let loc = st.locals[li];
        let v = spv_cast(st, emit_expr(st, a.v, loc.vk), loc.vk);
        emit_op(st.body_code, OP_STORE, [loc.ptr, v.id]);
    } else if (node.k == K.idxassign) {
        let ia = node as IdxAssign;
        if (ia.arr.k != K.id) { spv_fail(st, "GPU kernel index store requires buffer variable"); return; };
        let bi = find_buf(st, (ia.arr as Leaf).v);
        if (bi < 0) { spv_fail(st, "unknown buffer in GPU kernel store"); return; };
        let idx = emit_expr(st, ia.idx, VK_I32);
        let ptr = buf_elem_ptr(st, bi, idx);
        let evk = st.bufs[bi].elem_vk;
        let v = spv_cast(st, emit_expr(st, ia.v, evk), evk);
        emit_op(st.body_code, OP_STORE, [ptr, v.id]);
    } else if (node.k == K.opassign) {
        let oa = node as OpAssign;
        let op = oa.op;
        if (oa.tgt.k == K.id) {
            let nm = (oa.tgt as Leaf).v;
            let bin: Bin = { eid: 0, k: K.bin, op: op, l: oa.tgt, r: oa.v, line: oa.line, col: oa.col };
            emit_stmt(st, { eid: 0, k: K.assign, name: nm, v: bin, line: oa.line, col: oa.col });
        } else if (oa.tgt.k == K.index) {
            // Reuse the address: the index itself can perform an atomic operation.
            let ix = oa.tgt as Index;
            let bi = ix.arr.k == K.id ? find_buf(st, (ix.arr as Leaf).v) : -1;
            if (bi < 0) { spv_fail(st, "GPU compound store requires a buffer variable"); return; };
            let ptr = buf_elem_ptr(st, bi, emit_expr(st, ix.idx, VK_I32));
            let vk = st.bufs[bi].elem_vk;
            let id = new_id(st);
            emit_op(st.body_code, OP_LOAD, [spv_type_id(st, vk), id, ptr]);
            let value = emit_binary(st, op, { id, vk }, emit_expr(st, oa.v, vk));
            emit_op(st.body_code, OP_STORE, [ptr, spv_cast(st, value, vk).id]);
        } else { spv_fail(st, "unsupported compound assignment in GPU kernel"); };
    } else if (node.k == K.incdec) {
        let ic = node as IncDec;
        let op = if (ic.op == "++") { "+" } else { "-" };
        let one: Leaf = { eid: 0, k: K.num, v: "1", line: ic.line, col: ic.col };
        emit_stmt(st, { eid: 0, k: K.opassign, op, tgt: ic.tgt, v: one, line: ic.line, col: ic.col });
    } else if (node.k == K.kw_if) {
        let ifs = node as If;
        let cond = emit_expr(st, ifs.cond, VK_BOOL);
        let l_then = new_id(st);
        let l_else = new_id(st);
        let l_merge = new_id(st);
        emit_op(st.body_code, OP_SELECTION_MERGE, [l_merge, 0]);
        emit_op(st.body_code, OP_BRANCH_COND, [cond.id, l_then, ifs.has_else ? l_else : l_merge]);
        emit_op(st.body_code, OP_LABEL, [l_then]);
        st.terminated = false;
        emit_stmt(st, ifs.then);
        if (!st.terminated) { emit_op(st.body_code, OP_BRANCH, [l_merge]); };
        if (ifs.has_else) {
            emit_op(st.body_code, OP_LABEL, [l_else]);
            st.terminated = false;
            emit_stmt(st, ifs.els);
            if (!st.terminated) { emit_op(st.body_code, OP_BRANCH, [l_merge]); };
        };
        emit_op(st.body_code, OP_LABEL, [l_merge]);
        st.terminated = false;
    } else if (node.k == K.forrange) {
        let fr = node as ForRange;
        let lo = spv_cast(st, emit_expr(st, fr.lo, VK_I32), VK_I32);
        let hi = spv_cast(st, emit_expr(st, fr.hi, VK_I32), VK_I32);
        let i_ptr = ensure_local(st, fr.name, VK_I32);
        emit_op(st.body_code, OP_STORE, [i_ptr, lo.id]);
        let hi_ptr = ensure_local(st, "$hi_" + fr.name, VK_I32);
        emit_op(st.body_code, OP_STORE, [hi_ptr, hi.id]);
        let l_hdr = new_id(st);
        let l_body = new_id(st);
        let l_cont = new_id(st);
        let l_end = new_id(st);
        emit_op(st.body_code, OP_BRANCH, [l_hdr]);
        emit_op(st.body_code, OP_LABEL, [l_hdr]);
        let cur = new_id(st);
        let lim = new_id(st);
        emit_op(st.body_code, OP_LOAD, [st.t_i32, cur, i_ptr]);
        emit_op(st.body_code, OP_LOAD, [st.t_i32, lim, hi_ptr]);
        let cmp = new_id(st);
        emit_op(st.body_code, OP_S_LESS_THAN, [st.t_bool, cmp, cur, lim]);
        emit_op(st.body_code, OP_LOOP_MERGE, [l_end, l_cont, 0]);
        emit_op(st.body_code, OP_BRANCH_COND, [cmp, l_body, l_end]);
        emit_op(st.body_code, OP_LABEL, [l_body]);
        st.break_stack += l_end;
        st.cont_stack += l_cont;
        st.terminated = false;
        emit_stmt(st, fr.body);
        st.break_stack = st.break_stack[:len(st.break_stack) - 1];
        st.cont_stack = st.cont_stack[:len(st.cont_stack) - 1];
        if (!st.terminated) { emit_op(st.body_code, OP_BRANCH, [l_cont]); };
        emit_op(st.body_code, OP_LABEL, [l_cont]);
        let c2 = new_id(st);
        emit_op(st.body_code, OP_LOAD, [st.t_i32, c2, i_ptr]);
        let nx = new_id(st);
        emit_op(st.body_code, OP_I_ADD, [st.t_i32, nx, c2, get_const_i32(st, 1)]);
        emit_op(st.body_code, OP_STORE, [i_ptr, nx]);
        emit_op(st.body_code, OP_BRANCH, [l_hdr]);
        emit_op(st.body_code, OP_LABEL, [l_end]);
        st.terminated = false;
    } else if (node.k == K.kw_while) {
        let wh = node as While;
        let l_hdr = new_id(st);
        let l_body = new_id(st);
        let l_cont = new_id(st);
        let l_end = new_id(st);
        emit_op(st.body_code, OP_BRANCH, [l_hdr]);
        emit_op(st.body_code, OP_LABEL, [l_hdr]);
        // The loop header must dominate the back edge even when a
        // short-circuit condition opens selection blocks of its own.
        let l_test = new_id(st);
        emit_op(st.body_code, OP_LOOP_MERGE, [l_end, l_cont, 0]);
        emit_op(st.body_code, OP_BRANCH, [l_test]);
        emit_op(st.body_code, OP_LABEL, [l_test]);
        let cond = emit_expr(st, wh.cond, VK_BOOL);
        emit_op(st.body_code, OP_BRANCH_COND, [cond.id, l_body, l_end]);
        emit_op(st.body_code, OP_LABEL, [l_body]);
        st.break_stack += l_end;
        st.cont_stack += l_cont;
        st.terminated = false;
        emit_stmt(st, wh.body);
        st.break_stack = st.break_stack[:len(st.break_stack) - 1];
        st.cont_stack = st.cont_stack[:len(st.cont_stack) - 1];
        if (!st.terminated) { emit_op(st.body_code, OP_BRANCH, [l_cont]); };
        emit_op(st.body_code, OP_LABEL, [l_cont]);
        emit_op(st.body_code, OP_BRANCH, [l_hdr]);
        emit_op(st.body_code, OP_LABEL, [l_end]);
        st.terminated = false;
    } else if (node.k == K.kw_break) {
        if (len(st.break_stack) == 0) { spv_fail(st, "break outside loop in GPU kernel"); return; };
        emit_op(st.body_code, OP_BRANCH, [st.break_stack[len(st.break_stack) - 1]]);
        st.terminated = true;
    } else if (node.k == K.kw_continue) {
        if (len(st.cont_stack) == 0) { spv_fail(st, "continue outside loop in GPU kernel"); return; };
        emit_op(st.body_code, OP_BRANCH, [st.cont_stack[len(st.cont_stack) - 1]]);
        st.terminated = true;
    } else if (node.k == K.ret) {
        let value = (node as Wrap).e;
        if (st.result_ptr != 0) { emit_result(st, value); }
        else { emit_stmt(st, value); };
        if (!st.terminated) { emit_op(st.body_code, OP_RETURN, []); };
        st.terminated = true;
    } else {
        let _ = emit_expr(st, node, VK_I32);
    };
};

def new_spv_st(lx: long, ly: long, lz: long, checked: CheckedUnit) -> SpvSt {
    let st: SpvSt = {
        next_id: 1, err: "", use_i64: false, use_f64: false,
        use_gid: false, use_lid: false, use_wid: false, checked, result_ptr: 0, result_vk: VK_VOID,
        t_void: 0, t_bool: 0, t_i32: 0, t_u32: 0, t_f32: 0, t_i64: 0, t_f64: 0,
        t_v3u32: 0, t_fn_void: 0, t_ptr_in_v3u32: 0, t_ptr_in_u32: 0,
        ext_glsl: 0, v_gid: 0, v_lid: 0, v_wid: 0,
        decs: [], types: [], globals: [], entry_vars: [], locals_code: [], body_code: [],
        const_keys: [], const_ids: [], ptr_keys: [], ptr_ids: [],
        bufs: [], shared_vars: [], locals: [],
        pc_types: [], pc_offsets: [], pc_bytes: 0, pc_struct_t: 0, pc_ptr_t: 0, pc_var: 0,
        param_kinds: [], local_x: lx, local_y: ly, local_z: lz,
        terminated: false, break_stack: [], cont_stack: [],
        consts_i32: [], consts_i32_v: [],
        f32_lit_off: [], f32_lit_txt: [],
    };
    st.ext_glsl = new_id(st);
    st.t_void = new_id(st);
    st.t_bool = new_id(st);
    st.t_i32 = new_id(st);
    st.t_u32 = new_id(st);
    st.t_f32 = new_id(st);
    st.t_i64 = new_id(st);
    st.t_f64 = new_id(st);
    st.t_v3u32 = new_id(st);
    st.t_fn_void = new_id(st);
    st.t_ptr_in_v3u32 = new_id(st);
    st.t_ptr_in_u32 = new_id(st);
    emit_op(st.types, OP_TYPE_VOID, [st.t_void]);
    emit_op(st.types, OP_TYPE_BOOL, [st.t_bool]);
    emit_op(st.types, OP_TYPE_INT, [st.t_i32, 32, 1]);
    emit_op(st.types, OP_TYPE_INT, [st.t_u32, 32, 0]);
    emit_op(st.types, OP_TYPE_FLOAT, [st.t_f32, 32]);
    emit_op(st.types, OP_TYPE_VECTOR, [st.t_v3u32, st.t_u32, 3]);
    emit_op(st.types, OP_TYPE_FUNCTION, [st.t_fn_void, st.t_void]);
    emit_op(st.types, OP_TYPE_POINTER, [st.t_ptr_in_v3u32, SC_INPUT, st.t_v3u32]);
    emit_op(st.types, OP_TYPE_POINTER, [st.t_ptr_in_u32, SC_INPUT, st.t_u32]);
    st.pc_struct_t = new_id(st);
    st.pc_ptr_t = new_id(st);
    st.pc_var = new_id(st);
    st
};

def declare_buffer(st: SpvSt, name: str, elem_vk: long, binding: long) -> long {
    if (elem_vk == VK_I64) { st.use_i64 = true; };
    if (elem_vk == VK_F64) { st.use_f64 = true; };
    let rarr_t = new_id(st);
    emit_op(st.types, OP_TYPE_RUNTIME_ARRAY, [rarr_t, spv_type_id(st, elem_vk)]);
    emit_op(st.decs, OP_DECORATE, [rarr_t, DEC_ARRAY_STRIDE, vk_elem_bytes(elem_vk)]);
    let st_t = new_id(st);
    emit_op(st.types, OP_TYPE_STRUCT, [st_t, rarr_t]);
    emit_op(st.decs, OP_DECORATE, [st_t, DEC_BLOCK]);
    emit_op(st.decs, OP_MEMBER_DECORATE, [st_t, 0, DEC_OFFSET, 0]);
    let ptr_t = get_ptr_type(st, SC_STORAGE_BUFFER, st_t);
    let vid = new_id(st);
    emit_op(st.globals, OP_VARIABLE, [ptr_t, vid, SC_STORAGE_BUFFER]);
    emit_op(st.decs, OP_DECORATE, [vid, DEC_DESC_SET, 0]);
    emit_op(st.decs, OP_DECORATE, [vid, DEC_BINDING, binding]);
    let len_m = pc_add_scalar(st, VK_I32);
    st.bufs += { name: name, var_id: vid, elem_vk: elem_vk, binding: binding, len_member: len_m, is_shared: false, shared_cap: 0 };
    len_m
};

def finish_module(st: SpvSt, main_id: long, entry_lbl: long) -> KernelBlob {
    if (st.err != "") {
        return { ok: false, err: st.err, words: [], n_params: len(st.param_kinds), n_bufs: len(st.bufs), pc_bytes: 0, local_x: st.local_x, local_y: st.local_y, local_z: st.local_z, flags: 0, param_kinds: [], pc_offsets: [], f32_lit_words: [], f32_lit_strs: [] };
    };
    let out: [long] = [];
    // Header (bound patched at index 3).
    out += SPV_MAGIC;
    out += SPV_VER_1_3;
    out += 0;
    out += 0;
    out += 0;
    // Capabilities.
    emit_op(out, OP_CAPABILITY, [CAP_SHADER]);
    if (st.use_i64) { emit_op(out, OP_CAPABILITY, [CAP_INT64]); };
    if (st.use_f64) { emit_op(out, OP_CAPABILITY, [CAP_FLOAT64]); };
    // ExtInstImport.
    emit_ext_import(out, st.ext_glsl, "GLSL.std.450");
    // MemoryModel Logical GLSL450.
    emit_op(out, OP_MEMORY_MODEL, [0, 1]);
    // EntryPoint.
    emit_entry_point(out, main_id, "main", st.entry_vars);
    // ExecutionMode LocalSize.
    emit_op(out, OP_EXECUTION_MODE, [main_id, EXEC_MODE_LOCAL_SIZE, st.local_x, st.local_y, st.local_z]);
    // Decorations (all OpDecorate/OpMemberDecorate must precede all type declarations).
    for i in 0..len(st.decs) { out += st.decs[i]; };
    if (len(st.pc_types) > 0) {
        emit_op(out, OP_DECORATE, [st.pc_struct_t, DEC_BLOCK]);
        for i in 0..len(st.pc_offsets) {
            emit_op(out, OP_MEMBER_DECORATE, [st.pc_struct_t, i, DEC_OFFSET, st.pc_offsets[i]]);
        };
    };
    // Optional 64-bit types emitted right after decorations, before core types.
    if (st.use_i64) { emit_op(out, OP_TYPE_INT, [st.t_i64, 64, 1]); };
    if (st.use_f64) { emit_op(out, OP_TYPE_FLOAT, [st.t_f64, 64]); };
    // Rest of types & constants.
    let types_base = len(out);
    for i in 0..len(st.types) { out += st.types[i]; };
    let patched_words: [long] = [];
    for i in 0..len(st.f32_lit_off) { patched_words += types_base + st.f32_lit_off[i]; };
    if (len(st.pc_types) > 0) {
        let sargs: [long] = [st.pc_struct_t];
        for i in 0..len(st.pc_types) { sargs += st.pc_types[i]; };
        emit_op(out, OP_TYPE_STRUCT, sargs);
        emit_op(out, OP_TYPE_POINTER, [st.pc_ptr_t, SC_PUSH_CONSTANT, st.pc_struct_t]);
        emit_op(out, OP_VARIABLE, [st.pc_ptr_t, st.pc_var, SC_PUSH_CONSTANT]);
    };
    // Global variables.
    for i in 0..len(st.globals) { out += st.globals[i]; };
    // Function main.
    emit_op(out, OP_FUNCTION, [st.t_void, main_id, 0, st.t_fn_void]);
    emit_op(out, OP_LABEL, [entry_lbl]);
    for i in 0..len(st.locals_code) { out += st.locals_code[i]; };
    for i in 0..len(st.body_code) { out += st.body_code[i]; };
    if (!st.terminated) { emit_op(out, OP_RETURN, []); };
    emit_op(out, OP_FUNCTION_END, []);
    // Patch bound.
    out[3] = st.next_id;
    let flags = 0;
    if (st.use_gid) { flags = flags | 4; };
    if (st.use_lid) { flags = flags | 8; };
    let n_storage = 0;
    for i in 0..len(st.bufs) { if (!st.bufs[i].is_shared) { n_storage = n_storage + 1; }; };
    {
        ok: true, err: "", words: out,
        n_params: len(st.param_kinds), n_bufs: n_storage,
        pc_bytes: st.pc_bytes,
        local_x: st.local_x, local_y: st.local_y, local_z: st.local_z,
        flags: flags, param_kinds: st.param_kinds, pc_offsets: st.pc_offsets,
        f32_lit_words: patched_words, f32_lit_strs: st.f32_lit_txt,
    }
};

def spv_compile_kernel(fn_node: Func, lx: long, ly: long, lz: long, checked: CheckedUnit) -> KernelBlob {
    let glx = if (lx > 0) { lx } else { 64 };
    let gly = if (ly > 0) { ly } else { 1 };
    let glz = if (lz > 0) { lz } else { 1 };
    let st = new_spv_st(glx, gly, glz, checked);
    if (fn_node.ret.k != K.tvoid) {
        spv_fail(st, "gpu_kernel requires a function returning void");
        return finish_module(st, 0, 0);
    };
    let main_id = new_id(st);
    let entry_lbl = new_id(st);
    let binding = 0;
    let scalar_pcs: [long] = [];
    let scalar_vks: [long] = [];
    let scalar_names: [str] = [];
    for i in 0..len(fn_node.params) {
        let pname = fn_node.params[i];
        let pt = fn_node.ptypes[i];
        let pk = spv_pk_of_type(pt);
        if (pk < 0) {
            spv_fail(st, "GPU kernel parameter '" + pname + "' has unsupported type");
            return finish_module(st, main_id, entry_lbl);
        };
        st.param_kinds += pk;
        if (pk >= PK_BUF_BASE) {
            let ek = pk - PK_BUF_BASE;
            let evk = if (ek == PK_F32) { VK_F32 } else if (ek == PK_F64) { VK_F64 }
                else if (ek == PK_I64) { VK_I64 } else if (ek == PK_U32) { VK_U32 }
                else { VK_I32 };
            let _ = declare_buffer(st, pname, evk, binding);
            binding = binding + 1;
        } else {
            let svk = spv_vk_of_type(pt);
            // Vulkan cannot store OpTypeBool in a push constant block.
            let m = pc_add_scalar(st, svk == VK_BOOL ? VK_U32 : svk);
            scalar_pcs += m;
            scalar_vks += svk;
            scalar_names += pname;
        };
    };
    // Load scalar args from push constants into locals.
    for i in 0..len(scalar_names) {
        let vk = scalar_vks[i];
        let val = load_pc_member(st, scalar_pcs[i], vk == VK_BOOL ? VK_U32 : vk);
        if (vk == VK_BOOL) {
            let id = new_id(st);
            emit_op(st.body_code, OP_I_NOT_EQUAL, [st.t_bool, id, val.id, get_const_u32(st, 0)]);
            val = { id, vk: VK_BOOL };
        };
        let ptr = ensure_local(st, scalar_names[i], vk);
        emit_op(st.body_code, OP_STORE, [ptr, val.id]);
    };
    emit_stmt(st, fn_node.body);
    finish_module(st, main_id, entry_lbl)
};

def check_callback(st: SpvSt, fn_node: Func, mode: str) -> void {
    let arity = mode == "reduce" ? 2 : 1;
    let name = "gpu_" + mode + "_kernel";
    if (len(fn_node.params) != arity) {
        spv_fail(st, name + " requires a callback with " + (arity == 1 ? "1 parameter" : "2 parameters"));
        return;
    };
    let elem = types.unfold(fn_node.ptypes[0]);
    if (!(elem.k in [K.tf32, K.tfloat, K.tlong] || (elem.k == K.tint && types.int_width(elem) in [-32, 32]))) {
        spv_fail(st, name + " requires a numeric scalar element type");
    } else if (mode == "reduce" && !types.teq(elem, fn_node.ptypes[1])) {
        spv_fail(st, name + " requires matching parameter types");
    } else if (mode == "filter") {
        if (fn_node.ret.k != K.tbool) { spv_fail(st, name + " requires a callback returning bool"); };
    } else if (!types.teq(elem, fn_node.ret)) {
        spv_fail(st, name + " requires a callback returning its element type");
    };
};

// Both explicit returns and a callback's tail must write the output. A
// filter represents its boolean in the storage buffer as a 32-bit flag.
def emit_result(st: SpvSt, node: Node) -> void {
    let v = emit_expr(st, node, st.result_vk);
    if (st.terminated) { return; };
    if (v.vk == VK_VOID) {
        spv_fail(st, "GPU callback requires a value");
        return;
    };
    let value = spv_cast(st, v, st.result_vk == VK_BOOL ? VK_I32 : st.result_vk);
    emit_op(st.body_code, OP_STORE, [st.result_ptr, value.id]);
};

def emit_callback(st: SpvSt, body: Node, gid: SpvVal, result_vk: long, merge: long) -> void {
    st.result_ptr = buf_elem_ptr(st, 1, gid);
    st.result_vk = result_vk;
    emit_result(st, body);
    if (!st.terminated) { emit_op(st.body_code, OP_BRANCH, [merge]); };
    st.terminated = false;
};

// Built-in wrapper for `buf.map(fn)` where `fn: (T) -> T`.
def compile_map_kernel(fn_node: Func, elem_vk: long, checked: CheckedUnit) -> KernelBlob {
    let st = new_spv_st(64, 1, 1, checked);
    check_callback(st, fn_node, "map");
    if (st.err != "") { return finish_module(st, 0, 0); };
    let main_id = new_id(st);
    let entry_lbl = new_id(st);
    let _ = declare_buffer(st, "$in", elem_vk, 0);
    let _ = declare_buffer(st, "$out", elem_vk, 1);
    let pk = if (elem_vk == VK_F32) { PK_F32 } else if (elem_vk == VK_F64) { PK_F64 }
        else if (elem_vk == VK_I64) { PK_I64 } else if (elem_vk == VK_U32) { PK_U32 } else { PK_I32 };
    st.param_kinds = [PK_BUF_BASE + pk, PK_BUF_BASE + pk];
    let gid = load_builtin_comp(st, "gid", 0);
    let n = load_pc_member(st, 0, VK_I32);
    let cond = new_id(st);
    emit_op(st.body_code, OP_S_LESS_THAN, [st.t_bool, cond, gid.id, n.id]);
    let l_then = new_id(st);
    let l_merge = new_id(st);
    emit_op(st.body_code, OP_SELECTION_MERGE, [l_merge, 0]);
    emit_op(st.body_code, OP_BRANCH_COND, [cond, l_then, l_merge]);
    emit_op(st.body_code, OP_LABEL, [l_then]);
    let in_ptr = buf_elem_ptr(st, 0, gid);
    let in_val = new_id(st);
    emit_op(st.body_code, OP_LOAD, [spv_type_id(st, elem_vk), in_val, in_ptr]);
    let p_ptr = ensure_local(st, fn_node.params[0], elem_vk);
    emit_op(st.body_code, OP_STORE, [p_ptr, in_val]);
    emit_callback(st, fn_node.body, gid, elem_vk, l_merge);
    emit_op(st.body_code, OP_LABEL, [l_merge]);
    finish_module(st, main_id, entry_lbl)
};

// Built-in wrapper for `buf.filter(pred)` pass 1: writes flags[i] = pred(in[i]) ? 1 : 0.
def compile_filter_kernel(fn_node: Func, elem_vk: long, checked: CheckedUnit) -> KernelBlob {
    let st = new_spv_st(64, 1, 1, checked);
    check_callback(st, fn_node, "filter");
    if (st.err != "") { return finish_module(st, 0, 0); };
    let main_id = new_id(st);
    let entry_lbl = new_id(st);
    let _ = declare_buffer(st, "$in", elem_vk, 0);
    let _ = declare_buffer(st, "$flags", VK_I32, 1);
    let pk = if (elem_vk == VK_F32) { PK_F32 } else if (elem_vk == VK_F64) { PK_F64 }
        else if (elem_vk == VK_I64) { PK_I64 } else if (elem_vk == VK_U32) { PK_U32 } else { PK_I32 };
    st.param_kinds = [PK_BUF_BASE + pk, PK_BUF_BASE + PK_I32];
    let gid = load_builtin_comp(st, "gid", 0);
    let n = load_pc_member(st, 0, VK_I32);
    let cond = new_id(st);
    emit_op(st.body_code, OP_S_LESS_THAN, [st.t_bool, cond, gid.id, n.id]);
    let l_then = new_id(st);
    let l_merge = new_id(st);
    emit_op(st.body_code, OP_SELECTION_MERGE, [l_merge, 0]);
    emit_op(st.body_code, OP_BRANCH_COND, [cond, l_then, l_merge]);
    emit_op(st.body_code, OP_LABEL, [l_then]);
    let in_ptr = buf_elem_ptr(st, 0, gid);
    let in_val = new_id(st);
    emit_op(st.body_code, OP_LOAD, [spv_type_id(st, elem_vk), in_val, in_ptr]);
    let p_ptr = ensure_local(st, fn_node.params[0], elem_vk);
    emit_op(st.body_code, OP_STORE, [p_ptr, in_val]);
    emit_callback(st, fn_node.body, gid, VK_BOOL, l_merge);
    emit_op(st.body_code, OP_LABEL, [l_merge]);
    finish_module(st, main_id, entry_lbl)
};

// Built-in wrapper for `buf.reduce(init, op)` (single-step tree reduction pass).
def compile_reduce_kernel(fn_node: Func, elem_vk: long, checked: CheckedUnit) -> KernelBlob {
    let st = new_spv_st(64, 1, 1, checked);
    check_callback(st, fn_node, "reduce");
    if (st.err != "") { return finish_module(st, 0, 0); };
    let main_id = new_id(st);
    let entry_lbl = new_id(st);
    let _ = declare_buffer(st, "$in", elem_vk, 0);
    let _ = declare_buffer(st, "$out", elem_vk, 1);
    let pk = if (elem_vk == VK_F32) { PK_F32 } else if (elem_vk == VK_F64) { PK_F64 }
        else if (elem_vk == VK_I64) { PK_I64 } else if (elem_vk == VK_U32) { PK_U32 } else { PK_I32 };
    st.param_kinds = [PK_BUF_BASE + pk, PK_BUF_BASE + pk];
    let gid = load_builtin_comp(st, "gid", 0);
    let n = load_pc_member(st, 0, VK_I32);
    let two = get_const_i32(st, 2);
    let i0 = new_id(st);
    emit_op(st.body_code, OP_I_MUL, [st.t_i32, i0, gid.id, two]);
    let i1 = new_id(st);
    emit_op(st.body_code, OP_I_ADD, [st.t_i32, i1, i0, get_const_i32(st, 1)]);
    let c0 = new_id(st);
    emit_op(st.body_code, OP_S_LESS_THAN, [st.t_bool, c0, i0, n.id]);
    let l_have0 = new_id(st);
    let l_end = new_id(st);
    emit_op(st.body_code, OP_SELECTION_MERGE, [l_end, 0]);
    emit_op(st.body_code, OP_BRANCH_COND, [c0, l_have0, l_end]);
    emit_op(st.body_code, OP_LABEL, [l_have0]);
    let p0 = buf_elem_ptr(st, 0, { id: i0, vk: VK_I32 });
    let v0 = new_id(st);
    emit_op(st.body_code, OP_LOAD, [spv_type_id(st, elem_vk), v0, p0]);
    let c1 = new_id(st);
    emit_op(st.body_code, OP_S_LESS_THAN, [st.t_bool, c1, i1, n.id]);
    let l_pair = new_id(st);
    let l_single = new_id(st);
    let l_done = new_id(st);
    emit_op(st.body_code, OP_SELECTION_MERGE, [l_done, 0]);
    emit_op(st.body_code, OP_BRANCH_COND, [c1, l_pair, l_single]);
    emit_op(st.body_code, OP_LABEL, [l_pair]);
    let p1 = buf_elem_ptr(st, 0, { id: i1, vk: VK_I32 });
    let v1 = new_id(st);
    emit_op(st.body_code, OP_LOAD, [spv_type_id(st, elem_vk), v1, p1]);
    let a_ptr = ensure_local(st, fn_node.params[0], elem_vk);
    let b_ptr = ensure_local(st, fn_node.params[1], elem_vk);
    emit_op(st.body_code, OP_STORE, [a_ptr, v0]);
    emit_op(st.body_code, OP_STORE, [b_ptr, v1]);
    emit_callback(st, fn_node.body, gid, elem_vk, l_done);
    emit_op(st.body_code, OP_LABEL, [l_single]);
    let op_ptr2 = buf_elem_ptr(st, 1, gid);
    emit_op(st.body_code, OP_STORE, [op_ptr2, v0]);
    emit_op(st.body_code, OP_BRANCH, [l_done]);
    emit_op(st.body_code, OP_LABEL, [l_done]);
    emit_op(st.body_code, OP_BRANCH, [l_end]);
    emit_op(st.body_code, OP_LABEL, [l_end]);
    finish_module(st, main_id, entry_lbl)
};
