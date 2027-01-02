// Checked Y raster functions -> GLSL ES 3.00. A stage pair has its own
// host layout; scene functions plug into the renderer's fixed interface.
import facts from "./checked.y";
import lexer from "./lexer.y";
import parser from "./parser.y";
import shader from "./shader_data.y";

export { Program, Error, compile_raster, compile_scene }

type Program = { vertex: str, fragment: str, layout: [long], vectors: long, samplers: long }
type Error = { line: long, col: long, message: str }

// One location per field. Unlike the tightly interleaved vertex stream,
// every uniform field gets its own four-float slot (including scalars).
const RASTER_TYPES = ["", "float", "vec2", "vec3", "vec4"]
const RASTER_LANES = ["x", "y", "z", "w"]
const RASTER_SUFFIX = ["", ".x", ".xy", ".xyz", ""]
const POSTFIX = 8

def raster_error(n: Node, message: str) -> Error { { line: n.line, col: n.col, message } }

def raster_param(f: Func, i: long, message: str) -> Error {
    if i >= len(f.ppos) || !f.ppos[i] { return raster_error(f, message) }
    { line: f.ppos[i] / 65536, col: f.ppos[i] % 65536, message }
}

def raster_fields(t: Type) -> [Field] {
    if t.k == K.tpack && (t as TPack).bk < 0 { return (t as TPack).fields };
    []
}

def raster_width(t: Type) -> long {
    if t.k == K.tf32 { return 1 }
    let fields = raster_fields(t)
    if len(fields) < 2 || len(fields) > 4 { return 0 }
    for i, field in fields {
        if field.name != RASTER_LANES[i] || field.typ.k != K.tf32 { return 0 }
    }
    len(fields)
}

def raster_interface(f: Func, param: long, role: str, limit: long) -> Result<[Field], Error> {
    let fields = raster_fields(param < 0 ? f.ret : f.ptypes[param])
    let reason = ""
    if !len(fields) { reason = role + " must be a nonempty value record" }
    else if len(fields) > limit { reason = f"too many {role} fields (maximum {limit})" }
    for field in fields {
        if !raster_width(field.typ) {
            reason = f"{role} field '{field.name}' must be f32 or a value vector of 2-4 f32 components (x, y, z, w)"
            break
        }
    }
    if reason == "" { return fields }
    if param < 0 { fail raster_error(f, reason) }
    fail raster_param(f, param, reason)
}

// Only use on validated interfaces. Y values, unlike ordinary records,
// have declaration order and it determines locations and uniform slots.
def raster_mismatch(a: [Field], b: [Field]) -> long {
    if len(a) != len(b) { return 0 }
    for i, f in a {
        if f.name != b[i].name || raster_width(f.typ) != raster_width(b[i].typ) { return i }
    }
    return -1
}

def raster_link(f: Func, param: long, a: [Field], b: [Field], message: str) -> Result<void, Error> {
    let i = raster_mismatch(a, b)
    if i < 0 { return; }
    if len(a) != len(b) { fail raster_param(f, param, message + f": expected {len(a)} fields, got {len(b)}") }
    let types = ["", "f32", "vec2", "vec3", "vec4"]
    let want = types[raster_width(a[i].typ)]
    let got = types[raster_width(b[i].typ)]
    fail raster_param(f, param, message + f": field {i + 1} expects '{a[i].name}' ({want}), got '{b[i].name}' ({got})")
}

type SceneCode = { head: str, body: str }
type SceneProgram = {
    mode: str, functions: { str => Func }, emitted: { str => str }, bodies: [SceneCode],
    operands: { str => Node }, locals: long
}

type RasterStage = {
    cu: CheckedUnit, names: { str => str }, shapes: [[Field]], structs: str,
    sampler: str, slots: { long => Node }, scene: SceneProgram?
}

// Reserve the last capital letters for token aliases. This partition
// applies to both local variables and generated struct members.
const SCENE_ALIASES = ["float", "vec2", "vec3", "smoothstep", "return", "mix", "fract"]
def scene_identifier(i: long) -> str {
    let limit = 52 - len(SCENE_ALIASES)
    i < 26 ? chr(97 + i) : i < limit ? chr(65 + i - 26) : f"v{i - limit}"
}

def raster_field(s: RasterStage, i: long) -> str {
    s.scene ? scene_identifier(i) : f"f{i}"
}

// Emit only generated names: no Y identifier can collide with a GLSL
// keyword, a resource, or a shadowed name. Reuse equal value shapes.
def raster_type_name(s: RasterStage, t: Type, at: Node) -> Result<str, Error> {
    if t.k == K.tbool { return "bool" }
    let width = raster_width(t)
    if width { return RASTER_TYPES[width] }
    let fields = raster_fields(t)
    if !len(fields) || fields.some(f => !raster_width(f.typ)) {
        fail raster_error(at, "unsupported raster value; expected f32, bool, a vector or a flat value record")
    }
    // Cloud and material hooks can share one driver program. Their
    // private types and helpers must not collide, even for disjoint units.
    let prefix = s.scene && s.scene!.mode == "gpu_cloud" ? "CS" : "S"
    for i, shape in s.shapes {
        if raster_mismatch(fields, shape) < 0 { return f"{prefix}{i}" }
    }
    let name = f"{prefix}{len(s.shapes)}"
    s.shapes += [fields]
    let sep = s.scene ? "" : "\n    "
    let members: [str] = []
    for i, field in fields {
        members += f"{RASTER_TYPES[raster_width(field.typ)]} {raster_field(s, i)};"
    }
    let open = s.scene ? "{" : " {\n    "
    let close = s.scene ? "};" : "\n};\n"
    s.structs += "struct " + name + open + join(members, sep) + close
    name
}

def raster_access(s: RasterStage, obj: Node, key: str, at: Node) -> Result<str, Error> {
    let base = try raster_expr(s, obj, POSTFIX)
    let t = facts.checked_type(s.cu, obj)
    if raster_width(t) >= 2 { return base + "." + key }
    for i, f in raster_fields(t) {
        if f.name != key { continue }
        // A split surface maps its four fields to shade's inout parameters.
        if base == "" { return scene_identifier(3 + i) }
        return base + "." + raster_field(s, i)
    }
    if at.k == K.dotassign { fail raster_error(at, "unsupported scene shader field assignment") }
    fail raster_error(at, "unsupported raster field '" + key + "'")
}

def raster_number(n: Leaf) -> str {
    let text = n.v
    let radix = lexer.radix_of(text)
    if radix { text = lexer.lex_int_value(text, radix) as str }
    else if text.ends_with("f") { text = text[:len(text) - 1] }
    if !text.contains(".") && !text.contains("e") && !text.contains("E") { text += ".0" }
    text
}

def raster_call(s: RasterStage, c: Call, need: long) -> Result<str, Error> {
    let name = c.callee.k == K.id ? (c.callee as Leaf).v : ""
    if name != "" && name == s.sampler && len(c.args) == 3 {
        let slot = c.args[0]
        if slot.k != K.num || facts.checked_type(s.cu, slot).k != K.tlong {
            fail raster_error(slot, "raster texture slot must be a literal integer from 0 to 15")
        }
        let raw = (slot as Leaf).v
        let i = lexer.lex_int_value(raw, lexer.radix_of(raw))
        if i < 0 || i >= 16 { fail raster_error(slot, "raster texture slot must be a literal integer from 0 to 15") }
        s.slots[i] = slot
        let x = try raster_expr(s, c.args[1])
        let y = try raster_expr(s, c.args[2])
        return f"texture(u_texture{i}, vec2({x}, {y}))"
    }
    // Match resolved compiler intrinsics, never a user function with the
    // same unqualified spelling, even if the call is in dead code.
    let op = ""
    if name == "sqrtf" { op = "sqrt" }
    for fn in ["abs", "min", "max", "clamp"] {
        if name == "$numeric_y_num_e" + fn { op = fn }
    }
    if s.scene { return scene_call(s, c, name, op, need) }
    if op == "" { fail raster_error(c, "unsupported call in raster stage; only f32 intrinsics and fragment sampling are allowed") }
    let args: [str] = []
    for arg in c.args { args += try raster_expr(s, arg) }
    op + "(" + join(args, ", ") + ")"
}

def raster_expr(s: RasterStage, n: Node, need: long = 0) -> Result<str, Error> {
    let t = facts.checked_type(s.cu, n)
    if n.k in [K.array, K.arrrep, K.str, K.map] || n.k == K.rec && t.k == K.trec {
        fail raster_error(n, "raster stages cannot allocate; use f32, bool or plain values")
    }
    if n.k == K.num {
        let text = raster_number(n as Leaf)
        return s.scene ? shader.shader_float(text) : text
    }
    if n.k == K.bool { return (n as Leaf).v }
    if n.k == K.id {
        let name = (n as Leaf).v
        if let some(local) = s.names[name] { return local }
        if s.scene && name.starts_with("$operand") {
            if let some(e) = s.scene!.operands[name] { return self(s, e, need) }
        }
        let end = index_of(name, "$")
        let shown = end < 0 ? name : name[:end]
        if s.scene { fail raster_error(n, f"scene shader cannot capture '{shown}'; pass values as arguments") }
        fail raster_error(n, f"raster stage cannot capture '{shown}'; pass it as a uniform")
    }
    if n.k == K.dot {
        let d = n as Dot
        return raster_access(s, d.obj, d.key, n)
    }
    if n.k == K.rec {
        let lit = n as RecLit
        let name = try raster_type_name(s, t, n)
        let args: [str] = []
        for field in raster_fields(t) {
            for i, key in lit.keys {
                if key == field.name { args += try self(s, lit.vals[i], 0); break }
            }
        }
        return name + "(" + join(args, s.scene ? "," : ", ") + ")"
    }
    if n.k == K.call { return raster_call(s, n as Call, need) }
    if n.k == K.un {
        let u = n as Un
        if u.op == "-" && (t.k == K.tf32 || u.e.k == K.num) || u.op == "!" && facts.checked_type(s.cu, u.e).k == K.tbool {
            let value = u.op + (try self(s, u.e, POSTFIX))
            if s.scene && need < POSTFIX { return value }
            return "(" + value + ")"
        }
    }
    if n.k == K.cast && t.k == K.tf32 {
        let e = (n as Narrow).e
        if e.k == K.num || facts.checked_type(s.cu, e).k == K.tf32 { return self(s, e, need) }
    }
    if n.k == K.bin {
        let b = n as Bin
        let l = facts.checked_type(s.cu, b.l).k
        let r = facts.checked_type(s.cu, b.r).k
        let numeric = t.k == K.tf32 && b.op in ["+", "-", "*", "/"]
        let compare = t.k == K.tbool && b.op in ["<", ">", "<=", ">=", "==", "!="] && (l == K.tf32 || r == K.tf32)
        let logical = l == K.tbool && r == K.tbool && b.op in ["&&", "||", "==", "!="]
        if numeric || compare || logical {
            if s.scene { return scene_infix(s, b.op, b.l, b.r, need) }
            let left = try self(s, b.l, 0)
            let right = try self(s, b.r, 0)
            return f"({left} {b.op} {right})"
        }
        fail raster_error(n, f"unsupported raster operator '{b.op}' or operand types; use f32 arithmetic or bool logic")
    }
    if n.k == K.block {
        let stmts = (n as Block).stmts
        if len(stmts) == 1 { return self(s, stmts[0], need) }
        if s.scene && len(stmts) {
            // The type checker lowers overloaded operators into a block
            // binding each complex operand once, then passing it once to
            // the operator. Inline just these single-use temporaries.
            for i in 0..len(stmts) - 1 {
                let d = stmts[i]
                if d.k != K.decl || !(d as Decl).name.starts_with("$operand") {
                    fail raster_error(d, "scene shader expressions cannot contain statements")
                }
                let binding = d as Decl
                s.scene!.operands[binding.name] = binding.v
            }
            return self(s, stmts[len(stmts) - 1], need)
        }
    }
    if n.k == K.kw_if {
        let branch = n as If
        if branch.has_else && facts.checked_type(s.cu, branch.cond).k == K.tbool {
            let cond = try self(s, branch.cond, 1)
            let yes = try self(s, branch.then, 0)
            let no = try self(s, branch.els, 0)
            if s.scene {
                let text = f"{cond}?{yes}:{no}"
                return need ? "(" + text + ")" : text
            }
            return f"({cond} ? {yes} : {no})"
        }
    }
    fail raster_error(n, "unsupported raster expression; stages must be side-effect free")
}

def raster_body(s: RasterStage, f: Func) -> Result<str, Error> {
    if f.body.k != K.block { fail raster_error(f, "raster stage requires a function body") }
    let statements = (f.body as Block).stmts
    let end = len(statements)
    while end && statements[end - 1].k == K.void { end-- }
    if !end { fail raster_error(f, "raster stage requires a return value") }
    let out = ""
    for i in 0..end - 1 {
        let n = statements[i]
        if n.k != K.decl || ((n as Decl).kind != "let" && (n as Decl).kind != "const") {
            fail raster_error(n, "raster stages allow only local bindings and a final result; side effects are not supported")
        }
        let d = n as Decl
        let rhs = try raster_expr(s, d.v)
        let t = d.typ.k == K.tnone ? facts.checked_type(s.cu, d.v) : d.typ
        let typ = try raster_type_name(s, t, d)
        let name = f"local{i}"
        out += f"    {typ} {name} = {rhs};\n"
        s.names[d.name] = name
    }
    let last = statements[end - 1]
    let value = try raster_expr(s, last.k == K.ret ? (last as Wrap).e : last)
    let typ = try raster_type_name(s, f.ret, f)
    out + f"    {typ} result = {value};\n"
}

def raster_stage(cu: CheckedUnit, f: Func, fragment: bool, links: [Field], slots: { long => Node }) -> Result<str, Error> {
    let s: RasterStage = { cu, names: {}, shapes: [], structs: "", sampler: "", slots, scene: none }
    let head = "#version 300 es\nprecision highp float;\n"
    let body = "void main() {\n"
    let tail = ""
    for i, field in links {
        let position = field.name == "position"
        let name = position ? "gl_Position" : f"v{i}"
        if !position {
            let direction = fragment ? "in" : "out"
            head += f"{direction} {RASTER_TYPES[raster_width(field.typ)]} {name};\n"
        }
        if !fragment { tail += f"    {name} = result.f{i};\n" }
    }
    if fragment {
        head += "layout(location = 0) out vec4 color;\n"
        tail = "    color = result;\n"
    }
    for i, t in f.ptypes {
        if t.k == K.tfunc { s.sampler = f.params[i]; continue }
        let fields = raster_fields(t)
        let parts: [str] = []
        if i { head += f"uniform vec4 u_data[{len(fields)}];\n" }
        for j, field in fields {
            let width = raster_width(field.typ)
            if i {
                parts += f"u_data[{j}]{RASTER_SUFFIX[width]}"
            } else if fragment {
                parts += field.name == "position" ? "gl_FragCoord" : f"v{j}"
            } else {
                head += f"layout(location = {j}) in {RASTER_TYPES[width]} a{j};\n"
                parts += f"a{j}"
            }
        }
        let name = f"arg{i}"
        s.names[f.params[i]] = name
        let typ = try raster_type_name(s, t, f)
        body += f"    {typ} {name} = {typ}(" + join(parts, ", ") + ");\n"
    }
    body += try raster_body(s, f)
    if fragment {
        for i in 0..16 {
            if !(i in slots) { continue }
            if i && !(i - 1 in slots) { fail raster_error(slots[i]!, "raster texture slots must start at 0 without gaps") }
            head += f"uniform highp sampler2D u_texture{i};\n"
        }
    }
    head + s.structs + body + tail + "}\n"
}

def compile_raster(cu: CheckedUnit, vertex: Func, fragment: Func) -> Result<Program, Error> {
    let vn = len(vertex.ptypes)
    let fn = len(fragment.ptypes)
    if vertex.ret.k == K.tnone { fail raster_error(vertex, "vertex stage requires an explicit return type") }
    if fragment.ret.k == K.tnone { fail raster_error(fragment, "fragment stage requires an explicit return type") }
    if vn == 2 && vertex.ptypes[1].k == K.tfunc {
        fail raster_param(vertex, 1, "raster texture sampling is only available in the fragment stage")
    }
    if vn < 1 || vn > 2 { fail raster_error(vertex, "vertex stage expects attributes and optional uniforms") }
    if fn < 1 || fn > 3 { fail raster_error(fragment, "fragment stage expects varyings, optional uniforms and optional sampler") }
    let attrs = try raster_interface(vertex, 0, "vertex attribute", 16)
    let links = try raster_interface(vertex, -1, "vertex output", 16)
    if !links.some(f => f.name == "position" && raster_width(f.typ) == 4) {
        fail raster_error(vertex, "vertex output requires a 'position' field with four f32 components (x, y, z, w)")
    }
    let inputs = try raster_interface(fragment, 0, "fragment input", 16)
    try raster_link(fragment, 0, links, inputs, "fragment input must match vertex output field names, order and widths")
    if raster_width(fragment.ret) != 4 {
        fail raster_error(fragment, "fragment stage must return a value vector of four f32 components (x, y, z, w)")
    }
    if fn == 3 || fn == 2 && fragment.ptypes[1].k == K.tfunc {
        let t = fragment.ptypes[fn - 1]
        let valid = false
        if t.k == K.tfunc {
            let sampler = t as TFunc
            let args = sampler.args
            valid = len(args) == 3 && args[0].k == K.tlong && args[1].k == K.tf32 && args[2].k == K.tf32 && raster_width(sampler.ret) == 4
        }
        if !valid { fail raster_param(fragment, fn - 1, "fragment sampler requires (long, f32, f32) -> Vec4 (texture slot, u, v)") }
        fn--
    }
    let uniforms: [Field] = []
    if vn == 2 { uniforms = try raster_interface(vertex, 1, "vertex uniform", 224) }
    if fn == 2 {
        let fs = try raster_interface(fragment, 1, "fragment uniform", 224)
        if vn == 2 {
            try raster_link(fragment, 1, uniforms, fs, "fragment uniforms must match vertex uniform field names, order and widths")
        }
        uniforms = fs
    }
    let slots: { long => Node } = {}
    let vs = try raster_stage(cu, vertex, false, links, slots)
    let fs = try raster_stage(cu, fragment, true, links, slots)
    { vertex: vs, fragment: fs, layout: attrs.map(f => raster_width(f.typ)), vectors: len(uniforms), samplers: len(slots) }
}

// Scene hooks use ordinary Y functions over copied values. Traverse only
// reachable bodies and give each helper one definition before its callers.
// The only external operations are resolved std.shader symbols and the
// scalar intrinsics above. Never emit a user-supplied identifier.
const SCENE_MATH = [
    "vec2", "vec3", "vec4", "dot", "length", "normalize", "reflect",
    "abs", "sign", "min", "max", "clamp", "sin", "cos", "exp", "pow",
    "floor", "fract", "mod", "mix", "step", "smoothstep", "fwidth"
]
const SCENE_SWIZZLES = ["xy", "yx", "xz", "zx", "yz", "zy", "xyz", "xyx", "yzx", "zxy", "xxy", "yzz", "zyx"]
const SCENE_INPUTS: { str => str } = {
    "view": "sceneView", "eye": "sceneEye", "sun": "sceneSun", "sky": "sceneSky",
    "opacity": "sceneOpacity", "cloud_cover": "sceneCloudCover", "coverage_only": "sceneCoverageOnly",
    "sunlight": "sceneSunlight", "sun_visibility": "sceneSunVisibility"
}

// Keep the exact grouping of floating-point operations. The right operand
// of a left-associative operator needs parentheses at equal precedence.
const SCENE_PRECEDENCE: { str => long } = {
    "||": 1, "&&": 2, "==": 3, "!=": 3, "<": 4, "<=": 4, ">": 4, ">=": 4,
    "+": 5, "-": 5, "*": 6, "/": 6
}

def scene_infix(s: RasterStage, op: str, l: Node, r: Node, need: long) -> Result<str, Error> {
    let rank = SCENE_PRECEDENCE[op]!
    let left = try raster_expr(s, l, rank)
    let right = try raster_expr(s, r, rank + 1)
    if op == "-" && right.starts_with("-") { op = "- " }
    let text = left + op + right
    rank < need ? "(" + text + ")" : text
}

def scene_call(s: RasterStage, c: Call, name: str, op: str, need: long) -> Result<str, Error> {
    let scene = s.scene!
    if name == "self" { fail raster_error(c, "scene shaders cannot recurse") }
    if name in scene.functions {
        op = try scene_function(s, name, c)
    } else if name.starts_with("shader.") {
        let key = parser.method_key(name)
        if key == "" {
            let end = index_of(name, "$over")
            key = end < 0 ? name[7:] : name[7:end]
        }
        if key == "-" && len(c.args) == 1 {
            let value = "-" + (try raster_expr(s, c.args[0], POSTFIX))
            return need < POSTFIX ? value : "(" + value + ")"
        }
        if key in ["+", "-", "*", "/"] && len(c.args) == 2 {
            return scene_infix(s, key, c.args[0], c.args[1], need)
        }
        if key in SCENE_SWIZZLES && len(c.args) == 1 {
            return (try raster_expr(s, c.args[0], POSTFIX)) + "." + key
        }
        if scene.mode == "gpu_cloud" && key in ["dx", "dy", "fwidth"] {
            fail raster_error(c, "cloud fields cannot depend on screen derivatives")
        }
        if key in SCENE_MATH { op = key }
        else if key == "lattice" { op = "sceneLattice" }
        else if key == "dx" { op = "dFdx" }
        else if key == "dy" { op = "dFdy" }
        else if key == "sky_parameters" {
            if scene.mode != "gpu_sky" { fail raster_error(c, "shader.sky_parameters requires a sky shader") }
            op = "sceneSkyParameters"
        }
        else if key in SCENE_INPUTS || key == "discard" {
            if scene.mode != "gpu_surface" { fail raster_error(c, "shader." + key + " requires a surface shader") }
            if key == "discard" { return "discard" }
            op = SCENE_INPUTS[key]!
        }
    }
    if op == "" { fail raster_error(c, "unsupported scene shader call; use std.shader or a top-level Y helper in this compilation unit") }
    let args: [str] = []
    for a in c.args { args += try raster_expr(s, a) }
    op + "(" + join(args, ",") + ")"
}

def scene_local(s: RasterStage, key: str) -> str {
    let scene = s.scene!
    let name = scene_identifier(scene.locals++)
    s.names[key] = name
    name
}

def scene_stmt(s: RasterStage, n: Node, tail: bool) -> Result<str, Error> {
    if n.k == K.void { return "" }
    if n.k == K.block || n.k == K.decl {
        let stmts = n.k == K.block ? (n as Block).stmts : [n]
        if n.k == K.block && len(stmts) && stmts[0].k == K.decl && (stmts[0] as Decl).name.starts_with("$operand") {
            return (tail ? "return " : "") + (try raster_expr(s, n)) + ";"
        }
        let end = len(stmts)
        while end && stmts[end - 1].k == K.void { end-- }
        let parts: [str] = []
        // Consecutive declarators share a type, without moving an
        // initializer across any other statement or scope boundary.
        let pending = ""
        for i in 0..end {
            let item = stmts[i]
            if item.k == K.decl {
                let d = item as Decl
                if d.kind != "let" && d.kind != "const" {
                    fail raster_error(d, "unsupported scene shader statement; use local values, if and return")
                }
                let rhs = try raster_expr(s, d.v)
                let t = d.typ.k == K.tnone ? facts.checked_type(s.cu, d.v) : d.typ
                let typ = try raster_type_name(s, t, d)
                if pending != "" { parts += pending == typ ? "," : ";" }
                if pending != typ { parts += typ + " " }
                parts += scene_local(s, d.name) + "=" + rhs
                pending = typ
            } else {
                if pending != "" { parts += ";"; pending = "" }
                parts += try self(s, item, tail && i + 1 == end)
            }
        }
        if pending != "" { parts += ";" }
        return join(parts, "")
    }
    if n.k == K.ret { return self(s, (n as Wrap).e, true) }
    if n.k == K.kw_if {
        let branch = n as If
        let cond = try raster_expr(s, branch.cond)
        let yes = try self(s, branch.then, tail)
        let out = "if(" + cond + "){" + yes + "}"
        if branch.has_else { out += "else{" + (try self(s, branch.els, tail)) + "}" }
        return out
    }
    if tail && n.k == K.id && s.names[(n as Leaf).v] == some("") { return "return;" }
    let prefix = tail ? "return " : ""
    if n.k == K.assign {
        let a = n as Assign
        if !(a.name in s.names) { fail raster_error(n, "scene shaders can only assign to local values") }
        let target = s.names[a.name]!
        return prefix + target + "=" + (try raster_expr(s, a.v)) + ";"
    }
    if n.k == K.dotassign {
        let a = n as DotAssign
        let target = try raster_access(s, a.obj, a.key, n)
        return prefix + target + "=" + (try raster_expr(s, a.v)) + ";"
    }
    if n.k == K.opassign {
        let a = n as OpAssign
        if !(a.op in ["+", "-", "*", "/"]) { fail raster_error(n, "unsupported scene shader update") }
        let target = try raster_expr(s, a.tgt)
        return prefix + target + a.op + "=" + (try raster_expr(s, a.v)) + ";"
    }
    if !tail && n.k != K.call { fail raster_error(n, "unsupported scene shader statement; use local values, if and return") }
    prefix + (try raster_expr(s, n)) + ";"
}

const SHADE_HEAD = "void shade(vec3 a,vec2 b,float c,inout vec3 d,inout vec3 e,inout vec3 f,inout float g){"

def scene_param(n: Node, key: str) -> bool { n.k == K.id && (n as Leaf).v == key }

// GLSL inout parameters are copied in and out, just like Y values. If
// the entry only uses individual fields and always returns the input,
// those copies can stand in for the entire Surface, even at early exits.
def scene_split(n: Node, key: str, tail: bool = false) -> bool {
    if n.k == K.ret { return self((n as Wrap).e, key, true) }
    if tail {
        if n.k == K.block {
            let stmts = (n as Block).stmts
            let end = len(stmts)
            while end && stmts[end - 1].k == K.void { end-- }
            for i in 0..end {
                if !self(stmts[i], key, i + 1 == end) { return false }
            }
            return end > 0
        }
        if n.k == K.kw_if {
            let b = n as If
            return b.has_else && self(b.cond, key) && self(b.then, key, true) && self(b.els, key, true)
        }
        return scene_param(n, key)
    }
    if n.k == K.dot && scene_param((n as Dot).obj, key) { return true }
    if n.k == K.dotassign && scene_param((n as DotAssign).obj, key) { return self((n as DotAssign).v, key) }
    if n.k == K.assign && (n as Assign).name == key || n.k == K.decl && (n as Decl).name == key { return false }
    return !scene_param(n, key) && !node_any_child(n, child => !scene_split(child, key))
}

def scene_function(s: RasterStage, key: str, at: Node) -> Result<str, Error> {
    let scene = s.scene!
    if let some(done) = scene.emitted[key] {
        if done == "" { fail raster_error(at, "scene shaders cannot recurse") }
        return done
    }
    let f = scene.functions[key]!
    if f.ret.k == K.tnone { fail raster_error(f, "scene shader helpers require an explicit return type") }
    if f.label != "" { fail raster_error(at, "scene shaders cannot call native functions") }
    facts.pin_body(s.cu, f)
    let index = len(scene.emitted)
    let name = f"F{index}"
    if scene.mode == "gpu_cloud" { name = index ? f"C{index}" : "cloudFront" }
    else if !index && scene.mode == "gpu_sky" { name = "sky" }
    scene.emitted[key] = ""
    let names = s.names
    let locals = scene.locals
    s.names = {}
    scene.locals = 0
    let head = ""
    if !index && scene.mode == "gpu_surface" && scene_split(f.body, f.params[3], true) {
        name = "shade"
        head = SHADE_HEAD
        for i in 0..3 { s.names[f.params[i]] = scene_identifier(i) }
        // The empty base denotes the four split fields, never a GLSL identifier.
        s.names[f.params[3]] = ""
        scene.locals = 7
    } else {
        let ret = try raster_type_name(s, f.ret, f)
        let args: [str] = []
        for i, t in f.ptypes {
            let typ = try raster_type_name(s, t, f)
            args += typ + " " + scene_local(s, f.params[i])
        }
        head = ret + " " + name + "(" + join(args, ",") + "){"
    }
    let body = try scene_stmt(s, f.body, true)
    scene.bodies += { head, body: body + "}\n" }
    scene.emitted[key] = name
    s.names = names
    scene.locals = locals
    name
}

def scene_surface(t: Type) -> bool {
    let fields = raster_fields(t)
    let names = ["albedo", "normal", "glow", "roughness"]
    len(fields) == 4 && fields.all((f, i) => f.name == names[i] && raster_width(f.typ) == (i == 3 ? 1 : 3))
}

// Only the generated, directive-free GLSL goes through this pass. Match
// whole tokens: e.g. replacing vec3 must not alter a future ivec3.
def scene_alias(text: str, word: str, alias: str) -> str {
    let start = 0
    let i = 0
    let out = ""
    while i < len(text) {
        let at = text.index_of(word, i)
        if at < 0 { break }
        i = at + len(word)
        if at && lexer.is_ident_continue(text[at - 1]) || i < len(text) && lexer.is_ident_continue(text[i]) { continue }
        out += text[start:at]
        out += alias
        start = i
    }
    start ? out + text[start:] : text
}

// Scope aliases to a single hook; leave the public signature in plain
// GLSL. Only pay for a define/undef pair if it shrinks the source.
def scene_source(helpers: str, hook: SceneCode) -> str {
    let before = ""
    let after = ""
    let body = hook.body
    for i, word in SCENE_ALIASES {
        let alias = chr(90 - i)
        let define = "#define " + alias + " " + word + "\n"
        let undef = "#undef " + alias + "\n"
        if (helpers.count(word) + body.count(word)) * (len(word) - 1) <= len(define) + len(undef) { continue }
        let small = scene_alias(helpers, word, alias)
        let tail = scene_alias(body, word, alias)
        if len(small) + len(tail) + len(define) + len(undef) < len(helpers) + len(body) {
            before += define
            after += undef
            helpers = small
            body = tail
        }
    }
    before + helpers + hook.head + body + after
}

def compile_scene(cu: CheckedUnit, functions: { str => Func }, entry: str, mode: str, compact: bool) -> Result<str, Error> {
    let f = functions[entry]!
    let args = f.ptypes
    if mode == "gpu_cloud" {
        if len(args) != 3 || raster_width(args[0]) != 2 || args[1].k != K.tf32 || args[2].k != K.tf32 || f.ret.k != K.tf32 {
            fail raster_error(f, "gpu_cloud expects (Vec2, f32, f32) -> f32 using std.shader values")
        }
    } else if mode == "gpu_sky" {
        if len(args) != 5 || !args.all((t, i) => raster_width(t) == (i == 4 ? 1 : 3)) || raster_width(f.ret) != 3 {
            fail raster_error(f, "gpu_sky expects (Vec3, Vec3, Vec3, Vec3, f32) -> Vec3 using std.shader values")
        }
    } else {
        let layout = len(args) == 4 && raster_width(args[0]) == 3 && raster_width(args[1]) == 2
        if !layout || args[2].k != K.tf32 || !scene_surface(args[3]) || !scene_surface(f.ret) {
            fail raster_error(f, "gpu_surface expects (Vec3, Vec2, f32, Surface) -> Surface using std.shader values")
        }
    }
    let scene: SceneProgram = { mode, functions, emitted: {}, bodies: [], operands: {}, locals: 0 }
    let s: RasterStage = { cu, names: {}, shapes: [], structs: "", sampler: "", slots: {}, scene: some(scene) }
    let name = try scene_function(s, entry, f)
    if mode == "gpu_surface" && name != "shade" {
        // The Surface escapes as a value. Write its result back once,
        // including when a helper or an early return replaced it.
        let typ = try raster_type_name(s, f.ret, f)
        let body = typ + " h=" + name + "(a,b,c," + typ + "(d,e,f,g));d=h.a;e=h.b;f=h.c;g=h.d;}\n"
        scene.bodies += { head: SHADE_HEAD, body }
    }
    let hook = scene.bodies.pop()!
    let source = scene_source(s.structs + join(scene.bodies.map(f => f.head + f.body), ""), hook)
    compact ? shader.shader_resource(source) : source
}
