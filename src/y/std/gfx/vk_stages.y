// Compile gfx's GLSL ES stages directly for Vulkan 1.1. Let shaderc handle
// preprocessing, types, and lowering ES uniforms to a default uniform block.
// Link the resulting SPIR-V interfaces, not the text of declarations: inactive
// #ifdefs, declaration order and unused vertex outputs must not change a link.
import std.syslib as dl;
import std.struct as bin;
import vk_api;

export { Error, Stages, load, compile };

type Error = vk_api.Error;
type Stages = { vertex: [byte], fragment: [byte], vectors: long, samplers: long };

def err(code: str, message: str) -> Error { { code, message } }

const LIB = "libshaderc_shared.so.1";
enum C {
    compiler_initialize, compiler_release, compile_into_spv,
    compile_options_initialize, compile_options_release, compile_options_set_target_env,
    compile_options_set_forced_version_profile, compile_options_set_vulkan_rules_relaxed,
    compile_options_set_auto_bind_uniforms, compile_options_set_auto_map_locations,
    compile_options_set_suppress_warnings, compile_options_add_macro_definition,
    result_get_compilation_status, result_get_error_message, result_get_bytes, result_get_length, result_release
}
let api: { C => long } = {};

def load() -> Result<void, Error> {
    if len(api) == len(C.cases) { return; }
    if target.os != "linux" || target.arch != "x64" || !dl.ready() {
        fail err("unsupported", "Vulkan shader compilation requires the Linux x64 shared library loader")
    }
    for entry in C.cases {
        let name = "shaderc_" + entry.name();
        let p = dl.sym(LIB, name);
        if !p { fail err("unsupported", f"Vulkan requires {LIB} with {name}") }
        api[entry] = p;
    }
}

def diagnostic(result: long) -> str {
    let address = dl.call1(api[C.result_get_error_message]!, result);
    if !address { return "shaderc compilation failed" }
    let p: *byte = ptr_from(address);
    let message = "";
    for i in 0..8192 {
        let c = *(p + i);
        if !c { break }
        message += c;
    }
    message.trim() || "shaderc compilation failed"
}

def stage(compiler: long, source: str, vertex: bool) -> Result<[byte], Error> {
    let label = vertex ? "vertex" : "fragment";
    if !len(source) || len(source) > 0x7ffff000 || "\x00" in source {
        fail err("shader", label + ": empty, oversized or NUL-containing shader")
    }
    let options = dl.call0(api[C.compile_options_initialize]!);
    if !options { fail err("shader", label + ": cannot allocate shaderc options") }
    defer dl.call1(api[C.compile_options_release]!, options);
    dl.call3(api[C.compile_options_set_target_env]!, options, 0, 0x00401000); // Vulkan 1.1
    // SPIR-V requires at least ES 3.10. Retain ES precision and GL_ES, but
    // suppress the warning about overriding the source's #version 300 es.
    dl.call3(api[C.compile_options_set_forced_version_profile]!, options, 310, 3);
    dl.call1(api[C.compile_options_set_suppress_warnings]!, options);
    dl.call2(api[C.compile_options_set_vulkan_rules_relaxed]!, options, 1);
    dl.call2(api[C.compile_options_set_auto_bind_uniforms]!, options, 1);
    dl.call2(api[C.compile_options_set_auto_map_locations]!, options, 1);
    if vertex {
        // Wrapping the entry point handles early returns too. The positive
        // viewport keeps texture row zero at GLES y=0; only clip Z changes.
        let entry = "gfxVertexMain";
        let suffix = 0;
        while entry in source { suffix++; entry = f"gfxVertexMain{suffix}"; }
        let macro: [long; 6] = [options, dl.cstr("main"), 4, dl.cstr(entry), len(entry), 0];
        dl.call(api[C.compile_options_add_macro_definition]!, &macro[0], 5);
        source += "\n#undef main\nvoid main() { " + entry + "(); gl_Position.z = 0.5 * (gl_Position.z + gl_Position.w); }\n";
    }
    // Shader sources can be much larger than the loader's C string ring.
    let code = bytes(source);
    let args: [long; 7] = [compiler, ptr_addr(&code[0]), len(code), vertex ? 0 : 1, dl.cstr("source"), dl.cstr("main"), options];
    let result = dl.call(api[C.compile_into_spv]!, &args[0], 7);
    if !result { fail err("shader", label + ": cannot allocate shaderc result") }
    defer dl.call1(api[C.result_release]!, result);
    if dl.call1(api[C.result_get_compilation_status]!, result) & 0xffffffff {
        fail err("shader", label + ": " + diagnostic(result))
    }
    let n = dl.call1(api[C.result_get_length]!, result);
    let address = dl.call1(api[C.result_get_bytes]!, result);
    if !address || n < 20 || n % 4 { fail err("shader", label + ": invalid shaderc output") }
    let out = bin.zeros(n);
    vk_api.copy_bytes(ptr_addr(&out[0]), address, n);
    out
}

// We consume only shaderc's own modules, without optimizations that strip
// OpName. Index byte offsets of declarations/decorations as we reach them;
// SPIR-V defines types before their uses. Only existing literal operands of
// OpDecorate are changed, never code, IDs, or the length of a module.
const OP_NAME = 5;
const OP_MEMBER_NAME = 6;
const OP_TYPE_INT = 21;
const OP_TYPE_FLOAT = 22;
const OP_TYPE_VECTOR = 23;
const OP_TYPE_MATRIX = 24;
const OP_TYPE_IMAGE = 25;
const OP_TYPE_SAMPLED_IMAGE = 27;
const OP_TYPE_ARRAY = 28;
const OP_TYPE_STRUCT = 30;
const OP_TYPE_POINTER = 32;
const OP_CONSTANT = 43;
const OP_FUNCTION = 54;
const OP_VARIABLE = 59;
const OP_DECORATE = 71;

const DEC_NO_PERSPECTIVE = 13;
const DEC_SAMPLE = 17;
const DEC_LOCATION = 30;
const DEC_BINDING = 33;
const DEC_SET = 34;

const UNIFORM_CONSTANT = 0;
const INPUT = 1;
const UNIFORM = 2;
const OUTPUT = 3;
const PRIVATE = 6;

type Module = {
    code: [byte], vertex: bool, types: { long => long }, constants: { long => long },
    names: { long => str }, members: { long => str }, locations: { long => long },
    bindings: { long => long }, interpolation: { long => long }
};
type Varying = { kind: str, location: long, interpolation: long };
type Link = {
    layout: [long], max_textures: long, outputs: { str => Varying },
    slots: { long }, vectors: long, data_type: str
};

def literal(code: [byte], start: long, end: long) -> str {
    while end > start && !code[end - 1] { end--; }
    from_bytes(code[start:end])
}

def array_size(m: Module, at: long) -> long {
    m.constants[bin.le32(m.code, at + 12)] ?? 0
}

// A canonical signature independent of the compiler's per-module type IDs.
def signature(m: Module, id: long) -> str {
    let at = m.types[id] ?? 0;
    if !at { return "" }
    let op = bin.le16(m.code, at);
    let arg = bin.le32(m.code, at + 8);
    if op == OP_TYPE_FLOAT && arg == 32 { return "float" }
    if op == OP_TYPE_INT && arg == 32 { return bin.le32(m.code, at + 12) ? "int" : "uint" }
    if op == OP_TYPE_VECTOR {
        let scalar = self(m, arg);
        let n = bin.le32(m.code, at + 12);
        if scalar == "float" { return f"vec{n}" }
        if scalar == "int" { return f"ivec{n}" }
        if scalar == "uint" { return f"uvec{n}" }
    }
    if op == OP_TYPE_MATRIX || op == OP_TYPE_ARRAY {
        let element = self(m, arg);
        if !element { return "" }
        if op == OP_TYPE_MATRIX {
            let columns = bin.le32(m.code, at + 12);
            return f"mat{columns}x{element[3:]}"
        }
        let n = array_size(m, at);
        if n { return f"{element}[{n}]" }
    }
    if op == OP_TYPE_SAMPLED_IMAGE {
        let image = m.types[arg] ?? 0;
        // OpTypeImage: sampled scalar, Dim=2D, no depth comparison, array or MSAA.
        if !image || bin.le16(m.code, image) != OP_TYPE_IMAGE { return "" }
        if self(m, bin.le32(m.code, image + 8)) != "float" || bin.le32(m.code, image + 12) != 1 { return "" }
        if !bin.le32(m.code, image + 16) && !bin.le32(m.code, image + 20) && !bin.le32(m.code, image + 24) {
            return "sampler2D"
        }
    }
    ""
}

def uniform_block(link: Link, m: Module, id: long) -> Result<void, Error> {
    let at = m.types[id] ?? 0;
    let name = m.members[id] ?? "";
    let one_field = at && bin.le16(m.code, at) == OP_TYPE_STRUCT && bin.le16(m.code, at + 2) == 3;
    if !one_field || (m.names[id] ?? "") != "gl_DefaultUniformBlock" || name != "u_data" {
        fail err("uniform", f"unsupported uniform block or field {name}; expected only vec4 u_data[N]")
    }
    let field = bin.le32(m.code, at + 8);
    let kind = signature(m, field);
    let count = 1;
    if kind != "vec4" {
        let member = m.types[field] ?? 0;
        if !member || bin.le16(m.code, member) != OP_TYPE_ARRAY { fail err("uniform", "expected vec4 u_data[N]") }
        count = array_size(m, member);
        // Vulkan 1.1 guarantees at least 16 KiB for one uniform buffer.
        if kind != f"vec4[{count}]" || count < 1 || count > 1024 {
            fail err("uniform", "expected vec4 u_data[N] with 1 to 1024 elements")
        }
    }
    if link.data_type && link.data_type != kind { fail err("link", "link: u_data declarations differ between stages") }
    link.data_type = kind;
    link.vectors = count;
}

def variable(link: Link, m: Module, at: long) -> Result<void, Error> {
    let storage = bin.le32(m.code, at + 12);
    if storage == PRIVATE { return; }
    let id = bin.le32(m.code, at + 8);
    let name = m.names[id] ?? "";
    let pointer = m.types[bin.le32(m.code, at + 4)]!;
    let value = bin.le32(m.code, pointer + 12);
    if storage == UNIFORM || storage == UNIFORM_CONSTANT {
        let binding = m.bindings[id] ?? 0;
        if !binding { fail err("uniform", "missing descriptor binding: " + name) }
        let number = 0;
        if storage == UNIFORM {
            try uniform_block(link, m, value);
        } else {
            let slot = (name[9:] to long) ?? -1;
            if slot < 0 || slot >= link.max_textures || name != f"u_texture{slot}" || signature(m, value) != "sampler2D" {
                fail err("uniform", f"unsupported sampler {name}; expected sampler2D u_texture0, u_texture1, ...")
            }
            link.slots.add(slot);
            number = slot + 1;
        }
        m.code[binding:binding + 4] = bin.u32le(number);
        return;
    }
    if storage != INPUT && storage != OUTPUT { fail err("uniform", "unsupported storage for " + name) }
    let location = m.locations[id] ?? 0;
    if !location { return; } // built-ins such as gl_Position and gl_FragCoord
    let index = bin.le32(m.code, location);
    let kind = signature(m, value);
    if m.vertex && storage == INPUT {
        let width = ["", "float", "vec2", "vec3", "vec4"].index(kind);
        if width <= 0 { fail err("layout", f"unsupported vertex input {name}; use float or vec2/3/4") }
        if index >= len(link.layout) || link.layout[index] != width {
            fail err("layout", f"incompatible vertex input {name} at location {index}; expected {kind}")
        }
    } else if !m.vertex && storage == OUTPUT {
        if index != 0 || !(kind in ["float", "vec2", "vec3", "vec4"]) {
            fail err("layout", f"unsupported fragment output {name}; expected one floating-point color at location 0")
        }
    } else {
        let interpolation = m.interpolation[id] ?? 0;
        if !kind { fail err("link", "link: unsupported varying " + name) }
        if m.vertex {
            link.outputs[name] = { kind, location: index, interpolation };
        } else {
            if !(name in link.outputs) { fail err("link", "link: missing vertex output for " + name) }
            let out = link.outputs[name]!;
            if out.kind != kind { fail err("link", f"link: varying {name} is {out.kind} in vertex, {kind} in fragment") }
            if out.interpolation != interpolation { fail err("link", "link: interpolation differs for " + name) }
            m.code[location:location + 4] = bin.u32le(out.location);
        }
    }
}

def reflect(link: Link, code: [byte], vertex: bool) -> Result<void, Error> {
    let m: Module = {
        code, vertex, types: {}, constants: {}, names: {}, members: {}, locations: {}, bindings: {}, interpolation: {}
    };
    let at = 20; // five-word SPIR-V header
    while at < len(code) {
        let op = bin.le16(code, at);
        if op == OP_FUNCTION { break }
        let end = at + 4 * bin.le16(code, at + 2);
        if end <= at || end > len(code) { fail err("shader", "invalid shaderc instruction length") }
        let id = bin.le32(code, at + 4);
        if op == OP_NAME { m.names[id] = literal(code, at + 8, end); }
        else if op == OP_MEMBER_NAME && !bin.le32(code, at + 8) { m.members[id] = literal(code, at + 12, end); }
        else if op == OP_DECORATE {
            let key = bin.le32(code, at + 8);
            if key == DEC_LOCATION { m.locations[id] = at + 12; }
            else if key == DEC_BINDING { m.bindings[id] = at + 12; }
            else if key == DEC_SET && bin.le32(code, at + 12) { fail err("uniform", "only descriptor set 0 is supported") }
            else if key >= DEC_NO_PERSPECTIVE && key <= DEC_SAMPLE {
                m.interpolation[id] = (m.interpolation[id] ?? 0) | (1 << key);
            }
        } else if op >= OP_TYPE_INT && op <= OP_TYPE_POINTER { m.types[id] = at; }
        else if op == OP_CONSTANT { m.constants[bin.le32(code, at + 8)] = bin.le32(code, at + 12); }
        else if op == OP_VARIABLE { try variable(link, m, at); }
        at = end;
    }
}

def compile(vertex: str, fragment: str, layout: [long], max_textures: long) -> Result<Stages, Error> {
    try load();
    let compiler = dl.call0(api[C.compiler_initialize]!);
    if !compiler { fail err("shader", "cannot initialize shaderc") }
    defer dl.call1(api[C.compiler_release]!, compiler);
    let vs = try stage(compiler, vertex, true);
    let fs = try stage(compiler, fragment, false);
    let link: Link = { layout, max_textures, outputs: {}, slots: set{}, vectors: 0, data_type: "" };
    try reflect(link, vs, true);
    try reflect(link, fs, false);
    let samplers = len(link.slots);
    for i in 0..samplers {
        if !(i in link.slots) { fail err("uniform", f"missing u_texture{i}; samplers must start at 0 without gaps") }
    }
    { vertex: vs, fragment: fs, vectors: link.vectors, samplers }
}
