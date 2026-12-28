// std/gpu/gpu_types.y -- Shared records, KernelDesc decoder, and constants.
import std.struct;

export {
    Error, DeviceInfo, Kernel, Program, GroupEntry, HostArg,
    PK_I64, PK_I32, PK_U32, PK_F32, PK_F64, PK_BOOL, PK_BUF_BASE,
    DEV_OTHER, DEV_INTEGRATED, DEV_DISCRETE, DEV_VIRTUAL, DEV_CPU,
    parse_kernel, err,
};

const PK_I64 = 0;
const PK_I32 = 1;
const PK_U32 = 2;
const PK_F32 = 3;
const PK_F64 = 4;
const PK_BOOL = 5;
const PK_BUF_BASE = 16;

const DEV_OTHER = 0;
const DEV_INTEGRATED = 1;
const DEV_DISCRETE = 2;
const DEV_VIRTUAL = 3;
const DEV_CPU = 4;

type Error = {
    code: long,
    msg: str,
};

def err(code: long, msg: str) -> Error { { code: code, msg: msg } }

type DeviceInfo = {
    index: long,
    name: str,
    kind: long,
    vram_mb: long,
    max_group: long,
    max_group_x: long,
    max_group_y: long,
    max_group_z: long,
};

// In-memory only. See gpu_host.y: the first three arguments are group
// coordinates; one array in each HostArg holds its buffer or scalar.
type HostArg = {
    floats: [f32], signed: [i32], unsigned: [u32],
    wide: [long], doubles: [float], flags: [bool]
}
type GroupEntry = (long, long, long, [HostArg]) -> void
type Program = { raw: str, group: GroupEntry }

type Kernel = {
    group?: GroupEntry,
    raw: str,
    spirv: [byte],
    wgsl: str,
    n_params: long,
    n_bufs: long,
    pc_bytes: long,
    local_x: long,
    local_y: long,
    local_z: long,
    flags: long,
    param_kinds: [long],
};

def parse_kernel(raw: str) -> Result<Kernel, Error> {
    let b = bytes(raw);
    if len(b) < 44 { return { error: err(-1, "invalid GPU kernel descriptor (too short)") }; };
    if raw[:8] != "YGPK0001" { return { error: err(-2, "invalid GPU kernel descriptor magic") }; };
    let spv_len = struct.get_u32le(b, 8);
    let wgsl_len = struct.get_u32le(b, 12);
    let n_params = struct.get_u32le(b, 16);
    let n_bufs = struct.get_u32le(b, 20);
    let pc_bytes = struct.get_u32le(b, 24);
    let lx = struct.get_u32le(b, 28);
    let ly = struct.get_u32le(b, 32);
    let lz = struct.get_u32le(b, 36);
    let flags = struct.get_u32le(b, 40);
    let pk_off = 44;
    let spv_off = pk_off + n_params * 4;
    let wgsl_off = spv_off + spv_len;
    if len(b) < wgsl_off + wgsl_len { return { error: err(-3, "truncated GPU kernel descriptor") }; };
    if lx == 0 || ly == 0 || lz == 0 || (spv_len == 0 && wgsl_len == 0) {
        return { error: err(-4, "invalid GPU kernel dimensions or missing shader") };
    };
    if spv_len != 0 && (spv_len < 20 || spv_len % 4 != 0 || struct.get_u32le(b, spv_off) != 0x07230203) {
        return { error: err(-4, "invalid GPU SPIR-V header") };
    };
    let pks: [long] = [];
    let buffers = 0;
    let size = 0;
    for i in 0..n_params {
        let pk = struct.get_u32le(b, pk_off + i * 4);
        if pk >= PK_BUF_BASE && pk <= PK_BUF_BASE + PK_BOOL {
            buffers++;
        } else if pk > PK_BOOL {
            return { error: err(-4, "invalid GPU kernel parameter kind") };
        };
        size = if pk == PK_I64 || pk == PK_F64 { ((size + 7) & -8) + 8 } else { size + 4 };
        pks += pk;
    };
    if buffers != n_bufs || size != pc_bytes {
        return { error: err(-4, "inconsistent GPU kernel parameter layout") };
    };
    let spv: [byte] = b[spv_off:wgsl_off];
    let wgsl = if wgsl_len > 0 { from_bytes(b[wgsl_off:wgsl_off + wgsl_len]) } else { "" };
    { value: {
        raw: raw, spirv: spv, wgsl: wgsl,
        n_params: n_params, n_bufs: n_bufs, pc_bytes: pc_bytes,
        local_x: lx, local_y: ly, local_z: lz, flags: flags, param_kinds: pks,
    } }
}
