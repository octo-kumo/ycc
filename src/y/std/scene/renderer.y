import std.gfx;
import std.img;
import std.color as clr;
import std.spatial as s;
import std.math;
import shadow from "./shadow.y";
import optics from "./optics.y";
import sky from "./sky.y";

embed YSH_VERTEX from "scene.vert";
embed YSH_SURFACES from "scene.frag";
embed YSH_SHADOW from "shadow.frag";
embed YSH_POST from "post.frag";
embed YSH_BLOOM from "bloom.frag";
let VERTEX = stage_text(YSH_VERTEX)
let FRAGMENT = stage_text(YSH_SURFACES).replace("// LATTICE_FUNCTION", LATTICE)
let SHADOW_FRAGMENT = stage_text(YSH_SHADOW)
let POST_FRAGMENT = stage_text(YSH_POST)
let BLOOM_FRAGMENT = stage_text(YSH_BLOOM)

const INSTANCED = 1
const OUTDOOR = 2
const SHADOW_PASS = 4
const REFLECTIVE = 8
const TRANSPARENT = 16
const VERTEX_COLORS = 32
const NORMAL_MAP = 64
const ORM_MAP = 128
const DITHER = 256
const SOLID_COLOR = 512
const PREFILL = 1024
const PREPARED = 2048
const MATCH_COVERAGE = 4096
const CULL_BACK = 8192
const CLOUD_TABLE = 16384

type BatchUpload = { buffer: gfx.Instances, revision: long, seen: long }
// Zero uses an independent buffer, positive is one-based into runs, and
// negative means the instance data already belongs to an earlier draw.
type DrawMask = value { opaque: bool, depth: bool, prefill: bool, eye_run: long, sun_run: long }
type Member = value { id: long, revision: long }
type Run = {
    buffer: gfx.Instances, members: [Member], ready: bool, seen: long,
    bounds: Extents, keep: [s.Vec4], clipped: bool
}
type Layer = value { index: long, depth: float }

type Upload = { buffer: gfx.Mesh, seen: long }
type EmissionEntry = value { name: long, revision: long, used: long }
type EmissionAtlas = {
    target: gfx.Texture, pipeline: gfx.Pipeline, quad: gfx.Mesh, entries: [EmissionEntry], clock: long
}
// Cache the sampler lists along with the targets, not per draw.
type Disks = { pipeline: gfx.Pipeline, target: gfx.Texture, data: [f32], inputs: [gfx.Texture] }
type BloomTargets = { scene: [gfx.Texture], bright: [gfx.Texture], horizontal: [gfx.Texture] }
// Bindings: scene colour, optional bloom, opaque depth and atmospheric
// terms, then exposure. Disabled stages alias scene colour.
type PostInput = { textures: [gfx.Texture], bloom: BloomTargets?, history: ExposureHistory? }
type PostPass = {
    rgb: gfx.Pipeline?, rgba: gfx.Pipeline?, triangle: gfx.Mesh, data: [f32], inputs: { long => PostInput },
    bloom: gfx.Pipeline?, axis: [f32], meter: gfx.Pipeline?
}

// The cloud hook is shared by every outdoor surface variant, reflective
// pass and shaft shader. Select the cache once per frame, not per draw.
type Programs = { clouds: str, variants: { long => gfx.Pipeline }, air: Atmosphere? }

def select_programs(r: Renderer, w: World) -> void {
    let id = w.shadow_map > 0 && w.clouds ? w.clouds!.id : 0
    if let some(p) = r.programs[id] { r.active = p; return }
    let p: Programs = { clouds: w.clouds!.source + CLOUDS, variants: {}, air: none }
    r.programs[id] = p
    r.active = p
}

/** A renderer borrows its device. It owns pipelines, geometry and instance
buffers, live views, sunlight and post-process targets. It does not own
material textures, caller targets or snapshots. */
type Renderer = {
    device: gfx.Device, pipeline: gfx.Pipeline, white: gfx.Texture, samplers: [gfx.Texture], atlas: EmissionAtlas?,
    cache: { long => Upload }, targets: [gfx.Texture], data: [f32], frames: long, uploads: long, closed: bool,
    programs: { long => Programs }, active: Programs,
    batches: { long => BatchUpload }, instance_uploads: long, masks: [DrawMask],
    runs: [Run], used_runs: long, staging: [f32],
    eye_planes: [s.Vec4], sun_planes: [s.Vec4], cuts: [s.Vec4],
    cutouts: [long], layers: [Layer]?,
    shadow: gfx.Texture?, outdoor_data: [f32], depth_data: [f32], flux_data: [f32],
    outdoor_samplers: [gfx.Texture], solid_samplers: [gfx.Texture], flux_samplers: [gfx.Texture], post: PostPass?,
    screen: gfx.Mesh?, sky_data: [f32], disks: Disks?, reflector: DiskPlane, cloud_samplers: [gfx.Texture]
}

/** Prepare one rendering context. Share it between worlds and views. */
def renderer(device: gfx.Device) -> Result<Renderer, Error> {
    let p = try device.pipeline(VERTEX, FRAGMENT, [3, 3, 2])
    if p.vectors != LIGHT_VECTORS || p.samplers != 2 {
        p.close()
        fail err("pipeline", "unexpected scene shader interface")
    }
    let white = try device.render_target(1, 1) catch { Error e => { p.close(); fail e } }
    if let { error: e } = white.clear(0xffffffff) { white.close(); p.close(); fail e }
    let data: [f32] = [0.0f; 896]
    let outdoor_data: [f32] = [0.0f; 176]
    let depth_data: [f32] = [0.0f; 36]
    let flux_data: [f32] = [0.0f; 72]
    let sky_data: [f32] = [0.0f; 24]
    let eye_planes: [s.Vec4] = [s.vec4(0, 0, 0, 0); 6]
    let sun_planes: [s.Vec4] = [s.vec4(0, 0, 0, 0); 6]
    let clouds = "float cloudFront(vec2 p,float t,float x){return x;}\n" + CLOUDS
    let active: Programs = { clouds, variants: {}, air: none }
    let r: Renderer = { device, pipeline: p, white, samplers: [white, white], atlas: none, cache: {}, targets: [], data,
        frames: 0, uploads: 0, closed: false, programs: {}, active, batches: {}, instance_uploads: 0, masks: [], layers: none,
        runs: [], used_runs: 0, staging: [], cutouts: [],
        eye_planes, sun_planes, cuts: [],
        shadow: none, outdoor_data, depth_data, flux_data, outdoor_samplers: [white, white, white],
        solid_samplers: [white, white], flux_samplers: [white], post: none, screen: none, sky_data, disks: none,
        reflector: no_plane(), cloud_samplers: [] }
    r.programs[0] = active
    r
}

/** Drop cached buffers unused for more than `keep` submitted frames. */
def (r: Renderer) trim(keep = 0) -> void {
    if r.closed { return }
    for id in keys(r.cache) {
        let item = r.cache[id]!
        if keep < 0 || r.frames - item.seen > keep {
            item.buffer.close()
            r.cache.remove(id)
        }
    }
    for id in keys(r.batches) {
        let item = r.batches[id]!
        if keep < 0 || r.frames - item.seen > keep {
            item.buffer.close()
            r.batches.remove(id)
        }
    }
    // Run slots are used from the beginning on every submission.
    while r.runs.length && (keep < 0 || r.frames - r.runs[r.runs.length - 1].seen > keep) {
        r.runs.pop()!.buffer.close()
    }
    if !r.runs.length { r.staging = [] }
}

def (r: Renderer) close() -> void {
    if r.closed { return }
    for t in r.targets { t.close() }
    r.targets = []
    r.trim(-1)
    if let some(a) = r.atlas {
        a.target.close()
        a.pipeline.close()
        a.quad.close()
        r.atlas = none
    }
    if let some(t) = r.shadow { t.close(); r.shadow = none }
    if let some(a) = r.disks { a.pipeline.close(); a.target.close(); r.disks = none }
    if len(r.cloud_samplers) { r.cloud_samplers[0].close(); r.cloud_samplers = [] }
    if let some(p) = r.post {
        for slot in keys(p.inputs) { release_post(r, slot) }
        if let some(b) = p.bloom { b.close() }
        if let some(m) = p.meter { m.close() }
        if let some(rgb) = p.rgb { rgb.close() }
        if let some(rgba) = p.rgba { rgba.close() }
        r.post = none
    }
    if let some(t) = r.screen { t.close(); r.screen = none }
    for k in keys(r.programs) {
        let p = r.programs[k]!
        if let some(a) = p.air { a.pipeline.close() }
        for id in keys(p.variants) { p.variants[id]!.close() }
        p.variants = {}
    }
    r.programs = {}
    r.masks = []
    r.layers = none
    r.white.close()
    r.pipeline.close()
    r.samplers = []
    r.outdoor_samplers = []
    r.solid_samplers = []
    r.flux_samplers = []
    r.closed = true
}

def stage_source(shader: str, defines: str) -> str {
    shader.replace("#version 300 es", "#version 300 es\n" + defines)
}

def mesh_variant(m: MeshNode) -> long {
    let kind = m.batch != none ? INSTANCED : 0
    if m.cull_back { kind += CULL_BACK }
    len(m.mesh.geometry.colors) ? kind + VERTEX_COLORS : kind
}

// Map-free materials keep the original sampler count and shader cost.
def map_variant(mat: Material) -> long {
    if mat.unlit { return 0 }
    let kind = mat.normal_map ? NORMAL_MAP : 0
    mat.orm_map ? kind + ORM_MAP : kind
}

// Keep discard out of regular shaders and both light-space passes.
def eye_variant(m: MeshNode) -> long {
    let mat = m.material
    if mat.transparent { return TRANSPARENT }
    // Avoid discard (and late depth tests) until the first actual fade.
    let mode = mat.dither && m.batch && m.batch!.nonopaque != 0 ? DITHER : 0
    if !mat.coverage_pass || mat.texture || mat.normal_map || mat.orm_map { return mode }
    if let some(shader) = mat.shader {
        if shader.writes_depth { return mode }
        if !shader.full_depth { return mode + MATCH_COVERAGE }
    }
    mode ? mode + MATCH_COVERAGE : 0
}

def variant_key(pass: long, shader: Shader?) -> long {
    if let some(s) = shader { return (s.id << 15) | pass }
    pass
}

// Compile each pass/layout once on first use. In particular the outdoor
// programs don't carry the indoor proxy loops or their 224-vector upload.
def scene_pipeline(r: Renderer, variant: long, shader: Shader?) -> Result<gfx.Pipeline, Error> {
    let key = variant_key(variant, shader)
    if !key { return r.pipeline }
    if let some(p) = r.active.variants[key] { return p }
    let defines = ""
    let layout = [3, 3, 2]
    if variant & VERTEX_COLORS {
        defines += "#define VERTEX_COLORS\n"
        layout += 4
    }
    if variant & INSTANCED {
        defines += "#define INSTANCED\n"
        layout += [4, 4, 4, 4]
    }
    let depth = (variant & SHADOW_PASS) != 0
    let outdoor = (variant & OUTDOOR) != 0
    let reflective = (variant & REFLECTIVE) != 0
    if reflective { defines += "#define REFLECTIVE\n" }
    else if depth { defines += "#define DEPTH_ONLY\n" }
    if outdoor { defines += "#define OUTDOOR\n" }
    if variant & PREPARED { defines += "#define PREPARED_DISKS\n" }
    if variant & DITHER { defines += "#define ORDERED_FADE\n" }
    let cover = (variant & MATCH_COVERAGE) != 0
    let equal = cover && !(variant & PREFILL)
    if cover && !equal { defines += "#define COVERAGE\n" }
    // Consecutive sampler slots after the pass-specific inputs. The eye
    // and reflective passes share the same UV frame and map encoding.
    // Keep normals last: shade() may replace the normal, allowing GLES
    // to drop its sampler without leaving a gap in the active bindings.
    let samplers = reflective ? 1 : depth ? 0 : outdoor ? 3 : 2
    if variant & SOLID_COLOR {
        defines += "#define SOLID_COLOR\n"
        if variant & CLOUD_TABLE { defines += "#define CLOUD_TABLE\n" }
        else { samplers-- }
    }
    if variant & ORM_MAP {
        defines += f"#define SCENE_ORM_MAP u_texture{samplers}\n"
        samplers++
    }
    if variant & NORMAL_MAP {
        defines += f"#define SCENE_NORMAL_MAP u_texture{samplers}\n"
        samplers++
    }
    let fragment = reflective ? FRAGMENT.replace("// REFLECTIVE_PASS", SHADOW_FRAGMENT) : FRAGMENT
    if reflective || outdoor { fragment = fragment.replace("// CLOUD_FUNCTION", r.active.clouds) }
    if let some(custom) = shader {
        defines += "#define CUSTOM_SURFACE\n"
        if custom.emission_only {
            if variant & (NORMAL_MAP | ORM_MAP) { fail err("shader", "emission-only shaders cannot use normal or ORM maps") }
            defines += "#define EMISSION_ONLY\n"
        }
        fragment = fragment.replace("// SURFACE_FUNCTION", custom.source)
    }
    let program: gfx.Program = {
        vertex: stage_source(VERTEX, defines), fragment: stage_source(fragment, defines), layout,
        vectors: reflective ? 18 : depth ? 9 : outdoor ? 44 : LIGHT_VECTORS, samplers
    }
    let transparent = (variant & TRANSPARENT) != 0
    // Solid prefill uses a provisional biased depth and ordinary LESS.
    // All cutouts resolve their coverage before shading; only their
    // colour draws use EQUAL, without another depth write.
    let p = try r.device.raster(program, blend: transparent, write_depth: !transparent && !equal,
        depth_bias: depth && (variant & PREFILL) != 0 ? 2.0 : 0.0, depth_equal: equal,
        cull_back: (variant & CULL_BACK) != 0)
    r.active.variants[key] = p
    p
}

// Only allocate the reduction pass when a textured emitter contributes.
// One texel per *possible* patch means a single frame can never thrash the
// LRU, even if every selected face has a different texture.
def emission_atlas(d: gfx.Device) -> Result<EmissionAtlas, Error> {
    let width = (LIGHT_VECTORS - PATCH_START) / 3
    let defines = "#define REDUCE_EMISSION"
    let pipeline = try d.pipeline(stage_source(VERTEX, defines), stage_source(FRAGMENT, defines), [2], depth: false)
    let corners: [f32] = [0, -1, 1, -1, 0, 1, 1, 1]
    let quad = try d.mesh(corners, [0, 1, 2, 2, 1, 3], [2]) catch {
        Error e => { pipeline.close(); fail e }
    }
    let target = try d.render_target(width, 1) catch {
        Error e => { quad.close(); pipeline.close(); fail e }
    }
    let entries: [EmissionEntry] = []
    for i in 0..width { entries += { name: 0, revision: 0, used: 0 } }
    { target, pipeline, quad, entries, clock: 0 }
}

// Reuse reductions across faces, placements and views. Keep no references
// to borrowed sources. Revisions are device-unique even if GL reuses a name.
def emission_slot(r: Renderer, source: gfx.Texture) -> Result<long, Error> {
    if !r.atlas {
        let fresh = try emission_atlas(r.device)
        r.atlas = some(fresh)
    }
    let a = r.atlas!
    let slot = 0
    for i in 0..len(a.entries) {
        if a.entries[i].name == source.name { slot = i; break }
        if a.entries[i].used < a.entries[slot].used { slot = i }
    }
    if a.entries[slot].revision != source.revision {
        let data: [f32] = [slot as f32, 2.0f / a.target.w as f32, 0, 0]
        try a.target.draw(a.pipeline, a.quad, data, [source])
    }
    a.clock++
    a.entries[slot] = { name: source.name, revision: source.revision, used: a.clock }
    slot
}

// Expand packed colors only on cache misses. Keep the existing 8-float
// CPU stride for picking and the original GPU layout for uncolored meshes.
def colored_vertices(g: Geometry) -> [f32] {
    let data: [f32] = []
    for i in 0..len(g.colors) {
        let k = i * VERTEX_STRIDE
        for j in 0..VERTEX_STRIDE { data += g.vertices[k + j] }
        let c = g.colors[i]
        data += clr.red(c) as f32 / 255.0f
        data += clr.green(c) as f32 / 255.0f
        data += clr.blue(c) as f32 / 255.0f
        data += clr.alpha(c) as f32 / 255.0f
    }
    data
}

def upload_geometry(r: Renderer, g: Geometry) -> Result<void, Error> {
    if let some(u) = r.cache[g.id] { u.seen = r.frames + 1; return; }
    let colored = len(g.colors) != 0
    let buffer = try r.device.mesh(colored ? colored_vertices(g) : g.vertices, g.indices,
        colored ? [3, 3, 2, 4] : [3, 3, 2])
    r.cache[g.id] = { buffer, seen: r.frames + 1 }
    r.uploads++;
}

def upload_batch(r: Renderer, b: Batch) -> Result<void, Error> {
    if let some(u) = r.batches[b.id] {
        u.seen = r.frames + 1
        if u.revision == b.revision { return; }
        try u.buffer.update(b.data)
        u.revision = b.revision
    } else {
        let buffer = try r.device.instances([4, 4, 4, 4])
        if let { error: e } = buffer.update(b.data) { buffer.close(); fail e }
        r.batches[b.id] = { buffer, revision: b.revision, seen: r.frames + 1 }
    }
    r.instance_uploads++;
}

def valid_view(r: Renderer, c: CameraNode, target: gfx.Texture, exposure: float) -> Result<void, Error> {
    if r.closed || r.device.closed || target.closed { fail err("closed", "renderer, device or target closed") }
    if target.device != r.device { fail err("device", "target belongs to another device") }
    if target.depth_only { fail err("usage", "a depth view is sampler-only") }
    if !c.node.alive { fail err("removed", "camera was removed") }
    if !(exposure >= 0 && c.camera.exposure >= 0 && math.is_finite(exposure * c.camera.exposure)) {
        fail err("exposure", "expected finite nonnegative exposure")
    }
}

// Sort the transformed bounds center by forward distance (clip W), not
// radial distance. A batch keeps one draw and its original instance order.
def queue_layer(r: Renderer, l: Lens, m: MeshNode, index: long) -> void {
    let g = m.mesh.geometry
    let center = (g.lower + g.upper) * 0.5
    if let some(b) = m.batch { center = (b.lower + b.upper) * 0.5 }
    let v = m.node.matrix().relative(l.eye).point(center)
    let depth = (l.clip * s.vec4(v.x, v.y, v.z, 1)).w
    if !r.layers { r.layers = some([]) }
    let layers = r.layers!
    layers += { index, depth }
}

def farther(a: Layer, b: Layer) -> long {
    a.depth > b.depth ? -1 : a.depth < b.depth ? 1 : a.index - b.index
}

def check_source(t: gfx.Texture, target: gfx.Texture) -> Result<void, Error> {
    if t.closed { fail err("closed", "material texture closed") }
    if t.device != target.device { fail err("device", "material texture belongs to another device") }
    if t.name == target.name || (target.sample_depth && t.name == target.depth) {
        fail err("feedback", "cannot render a view into a texture it samples")
    }
}

// Only consecutive, opaque, same-state draws. Shared material and
// geometry alone aren't sufficient: the draw also carries node overrides,
// wind and world-space transform. Indoor lighting uses the node ID.
def compatible(first: MeshNode, m: MeshNode, depth: bool) -> bool {
    first.mesh.geometry == m.mesh.geometry && first.material == m.material && first.cull_back == m.cull_back &&
        first.tint == m.tint && first.emission == m.emission && first.emission_gain == m.emission_gain &&
        first.batch!.sway == m.batch!.sway && (depth || eye_variant(first) == eye_variant(m)) &&
        first.node.matrix() == m.node.matrix()
}

def support(box: Extents, p: s.Vec4) -> float {
    p.x * (p.x < 0 ? box.lo.x : box.hi.x) + p.y * (p.y < 0 ? box.lo.y : box.hi.y)
    + p.z * (p.z < 0 ? box.lo.z : box.hi.z) + p.w
}

// The whole run shares this transform. As in Batch.in_view, leave room
// for the full wind excursion in local space, not just this frame's pose.
def pull_back(p: s.Vec4, t: s.Mat4, sway: float) -> s.Vec4 {
    let x = p.dot(t.c0)
    let y = p.dot(t.c1)
    let z = p.dot(t.c2)
    s.vec4(x, y, z, p.dot(t.c3) + 2 * sway * (abs(x) + abs(y) + abs(z)) + 1e-5)
}

// A previously rejected cluster had keep[i] < 0 throughout it for
// some i. If each new inequality is <= its old one everywhere in the
// run, every previous rejection is still valid, even after a rotation.
def inside_clip(run: Run, planes: [s.Vec4], b: Batch, eye: s.Vec3) -> bool {
    if !run.clipped { return true }
    if run.keep.length != planes.length { return false }
    let t = b.mesh.node.matrix().relative(eye)
    for i, p in planes {
        let local = pull_back(p, t, b.sway)
        if !(support(run.bounds, local - run.keep[i]) <= 0) { return false }
    }
    true
}

def set_clip(run: Run, planes: [s.Vec4], b: Batch, eye: s.Vec3) -> void {
    let t = b.mesh.node.matrix().relative(eye)
    let span = run.bounds.hi - run.bounds.lo
    while run.keep.length { run.keep.pop() }
    for p in planes {
        let q = pull_back(p, t, b.sway)
        // A small overscan avoids re-uploading on every pan or sun tick.
        q.w += 0.009 * (abs(q.x) * span.x + abs(q.y) * span.y + abs(q.z) * span.z) + 1e-5
        run.keep += q
    }
}

// Test only planes that actually cut this batch. Copy uninterrupted
// stretches in one operation, including the final partial cluster.
def add_clusters(data: [f32], b: Batch, planes: [s.Vec4], cuts: [s.Vec4]) -> void {
    if b.clusters.length < 2 { data += b.data; return }
    while cuts.length { cuts.pop() }
    let bounds: Extents = { lo: b.lower, hi: b.upper }
    for p in planes {
        if support(bounds, -p) > 0 { cuts += p }
    }
    if !cuts.length { data += b.data; return }
    let start = 0
    for i, box in b.clusters {
        for p in cuts {
            if support(box, p) < 0 {
                let stop = i * CLUSTER_STRIDE
                if stop > start { data += b.data[start:stop] }
                start = stop + CLUSTER_STRIDE
                break
            }
        }
    }
    if start < b.data.length { data += b.data[start:] }
}

// The cache stores only numbers and device buffers, never references into
// the world. Compare all member IDs and revisions, including their order.
def prepare_runs(r: Renderer, w: World, depth: bool, eye: s.Vec3) -> Result<void, Error> {
    let planes = depth ? r.sun_planes : r.eye_planes
    let i = 0
    while i < w.meshes.length {
        let first = w.meshes[i]
        let mask = r.masks[i]
        if !(depth ? mask.depth : mask.opaque) || !first.batch || !first.batch!.combine { i++; continue }
        let start = i
        let head = first.batch!
        let slot = r.used_runs++
        if slot == r.runs.length {
            let buffer = try r.device.instances([4, 4, 4, 4])
            r.runs += { buffer, members: [], ready: false, seen: 0,
                bounds: { lo: head.lower, hi: head.upper }, keep: [], clipped: false }
        }
        let run = r.runs[slot]
        run.seen = r.frames + 1
        let count = 0
        let clusters = false
        while i < w.meshes.length {
            let next = r.masks[i]
            if !(depth ? next.depth : next.opaque) { i++; continue }
            let m = w.meshes[i]
            if i != start && (!m.batch || !m.batch!.combine || !compatible(first, m, depth)) { break }
            let b = m.batch!
            if b.clusters.length > 1 { clusters = true }
            let member: Member = { id: b.id, revision: b.revision }
            if count == run.members.length { run.members += member; run.ready = false }
            else if run.members[count] != member { run.members[count] = member; run.ready = false }
            let tag = count == 0 ? slot + 1 : -1
            if depth { next.sun_run = tag } else { next.eye_run = tag }
            r.masks[i] = next
            count++
            i++
        }
        while run.members.length > count { run.members.pop(); run.ready = false }
        if run.ready && inside_clip(run, planes, head, eye) { continue }
        if clusters {
            if !run.ready {
                let bounds: Extents = { lo: head.lower, hi: head.upper }
                for j in start + 1..i {
                    if depth ? r.masks[j].depth : r.masks[j].opaque {
                        let b = w.meshes[j].batch!
                        bounds = enclose(bounds, { lo: b.lower, hi: b.upper })
                    }
                }
                run.bounds = bounds
            }
            set_clip(run, planes, head, eye)
        }
        let data = head.data
        run.ready = false
        run.clipped = false
        if count > 1 || clusters {
            data = r.staging
            while data.length { data.pop() }
            let full = 0
            for j in start..i {
                if depth ? r.masks[j].depth : r.masks[j].opaque {
                    let b = w.meshes[j].batch!
                    full += b.data.length
                    add_clusters(data, b, run.keep, r.cuts)
                }
            }
            run.clipped = data.length < full
        }
        try run.buffer.update(data)
        run.ready = true
        r.instance_uploads++
    }
}

// Cull before either upload. A batch missed by the camera may still cast
// a visible shadow. Retain pass bits and indices, not the world or meshes.
def prepare_draws(r: Renderer, w: World, l: Lens, target: gfx.Texture, sun: SunMap?, eye_pass: long) -> Result<void, Error> {
    if let some(layers) = r.layers { while layers.length { layers.pop() } }
    while r.cutouts.length { r.cutouts.pop() }
    let combine = false
    r.used_runs = 0
    r.reflector = no_plane()
    clip_planes(r.eye_planes, l.clip)
    if let some(map) = sun { caster_planes(r.sun_planes, r.eye_planes, map, w, l.eye) }
    for i in 0..len(w.meshes) {
        let m = w.meshes[i]
        let active = m.node.active()
        let mat = m.material
        let color = active
        let depth = active && sun != none && m.shadows && !mat.transparent
        if let some(b) = m.batch {
            color = color && b.in_view(r.eye_planes, l.eye)
            depth = depth && b.in_view(r.sun_planes, l.eye)
        }
        let mode = color ? eye_variant(m) : 0
        let prefill = w.depth_prefill && color && !mode && (!mat.shader || mat.shader!.full_depth)
        let mask: DrawMask = { opaque: color && !mat.transparent, depth, prefill, eye_run: 0, sun_run: 0 }
        if i == len(r.masks) { r.masks += mask } else { r.masks[i] = mask }
        if !color && !depth { continue }
        let kind = mesh_variant(m)
        let maps = map_variant(mat)
        if w.shadow_map > 0 && !maps && !mat.texture { maps = SOLID_COLOR }
        if !m.batch && eye_pass & PREPARED && !r.reflector.owner && depth && maps == SOLID_COLOR &&
            m.mesh.geometry.shape == "plane" {
            r.reflector = disk_plane(m, l.eye, sun!)
        }
        if color || (depth && w.indirect > 0) {
            if let some(t) = mat.texture { try check_source(t, target) }
            if maps & NORMAL_MAP { try check_source(mat.normal_map!, target) }
            if maps & ORM_MAP { try check_source(mat.orm_map!, target) }
        }
        if color {
            if mat.shader != none && mat.unlit { fail err("shader", "surface shaders require a lit material") }
            let pass = kind + maps + mode + eye_pass
            if mat.transparent { queue_layer(r, l, m, i) }
            let _ = try scene_pipeline(r, pass, mat.shader)
            if pass & MATCH_COVERAGE {
                let _ = try scene_pipeline(r, pass + PREFILL, mat.shader)
                r.cutouts += i
            }
            if prefill { let _ = try scene_pipeline(r, kind + SHADOW_PASS + PREFILL, none) }
        }
        if depth { let _ = try scene_pipeline(r, kind + SHADOW_PASS + (w.indirect > 0 ? REFLECTIVE + maps : 0), none) }
        try upload_geometry(r, m.mesh.geometry)
        if let some(b) = m.batch {
            if b.combine && !mat.transparent && w.shadow_map > 0 { combine = true }
            else { try upload_batch(r, b) }
        }
    }
    if combine {
        try prepare_runs(r, w, false, l.eye)
        if sun { try prepare_runs(r, w, true, l.eye) }
    }
}

let depth_samplers: [gfx.Texture] = []

// One light-space pass: hardware depth for PCF and, only with indirect
// enabled, diffuse outgoing radiance and normals in the color attachment.
def shadow_pass(r: Renderer, w: World, eye: s.Vec3, sun: SunMap) -> Result<void, Error> {
    let size = w.shadow_map
    if !r.shadow { r.shadow = some(try r.device.render_target(size, size, sample_depth: true)) }
    let target = r.shadow!
    try target.resize(size, size)
    try target.clear(0)
    let reflective = w.indirect > 0
    let kind = SHADOW_PASS + (reflective ? REFLECTIVE : 0)
    let data = reflective ? r.flux_data : r.depth_data
    let inputs = reflective ? r.flux_samplers : depth_samplers
    if reflective {
        for i in 44..47 { data[i] = r.outdoor_data[i] }
        data[47] = w.cloud_shadows as f32
        light_vector(data, 16, sun.lattice, 0)
        for i in 0..4 {
            data[40 + i] = r.outdoor_data[152 + i]
            data[48 + i] = r.outdoor_data[156 + i]
            data[68 + i] = r.outdoor_data[160 + i]
        }
    }
    sun.clip.write_f32(data)
    for i in 0..len(w.meshes) {
        let mask = r.masks[i]
        if !mask.depth || mask.sun_run < 0 { continue }
        try draw_surface(r, target, w.meshes[i], eye, data, inputs, kind, mask.sun_run)
    }
    sun.clip.write_f32(r.outdoor_data, 128)
    r.outdoor_data[49] = sun.lattice.x as f32
    r.outdoor_data[50] = sun.lattice.y as f32
    light_vector(r.outdoor_data, 36, s.vec3(w.shadow_span, 1.0 / size as float, size as float), sun.lattice.z)
    r.outdoor_samplers[1] = try target.depth_view()
    r.outdoor_samplers[2] = target;
}

// Share one free base-colour slot between two sets of 256² cells:
// repeating clouds and the centre of the ordinary lattice. Cache only
// the four 24-bit corner values, never interpolation or moving weather.
def prepare_clouds(r: Renderer) -> Result<void, Error> {
    if len(r.cloud_samplers) { return; }
    let triangle = try r.screen_triangle()
    let stage = stage_source(FRAGMENT, "#define PREPARE_CLOUDS\n")
    let p = try r.device.pipeline(POST_VERTEX, stage, [2], depth: false)
    defer p.close()
    let t = try r.device.render_target(512, 256, float_color: true)
    if let { error: e } = t.draw(p, triangle) { t.close(); fail e }
    r.cloud_samplers = [t, r.white, r.white];
}

// Cache the decoded disk coefficients for large maps, never the lighting
// integral or receiver normals. Two empty rows/columns on each side make
// the complete 4x4 neighbourhood addressable without an edge branch.
// Tiny maps don't pay for a separate pass. Bound scratch storage to
// 2048x1024 and use the original packed records for denser lattices.
def disk_count(r: Renderer, w: World, sun: SunMap?) -> long {
    if !sun || w.indirect <= 0 || w.shadow_map < 256 || !r.device.float_color { return 0 }
    let pitch = sun!.lattice.z as long
    let count = (w.shadow_map + pitch - 1) / pitch + 4
    count <= min(1024, r.device.max_size / 2) ? count : 0
}

def prepare_disks(r: Renderer, count: long, lattice: s.Vec3) -> Result<void, Error> {
    if !r.disks {
        let stage = "#define PREPARE_DISKS\n"
        let program = try r.device.pipeline(stage_source(VERTEX, stage), stage_source(FRAGMENT, stage), [2], depth: false)
        let texture = try r.device.render_target(count * 2, count, float_color: true) catch { Error e => { program.close(); fail e } }
        let params: [f32] = [0.0f; 8]
        // The shadow target and its borrowed depth view survive resize.
        r.disks = some({ pipeline: program, target: texture, data: params, inputs: [r.shadow!, r.outdoor_samplers[1]] })
    }
    let a = r.disks!
    // Grow geometrically while zooming. Scale the oversized triangle to
    // cover the active subrectangle, not the whole high-water mark.
    if count > a.target.h {
        let size = min(min(1024, r.device.max_size / 2), max(count, a.target.h * 2))
        try a.target.resize(size * 2, size)
    }
    light_vector(a.data, 0, lattice, (count as float) / (a.target.h as float))
    let plane = r.reflector.equation
    light_vector(a.data, 1, plane.xyz(), plane.w)
    try a.target.draw(a.pipeline, try r.screen_triangle(), a.data, a.inputs)
    r.outdoor_samplers[2] = a.target;
}

// A single oversized triangle covers every pixel without a diagonal seam.
def (r: Renderer) screen_triangle() -> Result<gfx.Mesh, Error> {
    if let some(t) = r.screen { return t }
    let points: [f32] = [-1, -1, 3, -1, -1, 3]
    let triangle = try r.device.mesh(points, [0, 1, 2], [2])
    r.screen = some(triangle)
    triangle
}

def post_pass(r: Renderer) -> Result<PostPass, Error> {
    let triangle = try r.screen_triangle()
    let data: [f32] = [0.0f; 20]
    let axis: [f32] = [0.0f; 4]
    let pass: PostPass = { rgb: none, rgba: none, triangle, data, inputs: {}, bloom: none, axis, meter: none }
    pass
}

def bloom_target(d: gfx.Device, w: long, h: long) -> Result<gfx.Texture, Error> {
    let t = try d.render_target(w, h)
    if let { error: e } = t.linear() { t.close(); fail e }
    t
}

def prepare_bloom(p: PostPass, input: PostInput) -> Result<void, Error> {
    let source = input.textures[0]
    let d = source.device
    if !p.bloom { p.bloom = some(try d.pipeline(POST_VERTEX, BLOOM_FRAGMENT, [2], depth: false)) }
    let w = (source.w + 3) / 4
    let h = (source.h + 3) / 4
    if let some(b) = input.bloom {
        try b.bright[0].resize(w, h)
        try b.horizontal[0].resize(w, h)
    } else {
        let bright = try bloom_target(d, w, h)
        let horizontal = try bloom_target(d, w, h) catch { Error e => { bright.close(); fail e } }
        input.bloom = some({ scene: [source], bright: [bright], horizontal: [horizontal] })
        input.textures[1] = bright
    }
}

def release_bloom(input: PostInput) -> void {
    if let some(b) = input.bloom {
        b.bright[0].close()
        b.horizontal[0].close()
        input.bloom = none
        input.textures[1] = input.textures[0]
    }
}

// Each persistent view keeps its own scratch through size changes. Transient
// renders share slot zero and retain no caller handles.
def post_input(r: Renderer, target: gfx.Texture, slot: long, c: Camera, air: bool) -> Result<PostInput, Error> {
    if !r.post { r.post = some(try post_pass(r)) }
    let p = r.post!
    if c.opaque_output {
        if !p.rgb {
            let source = stage_source(POST_FRAGMENT, "#define OPAQUE_IMAGE\n")
            p.rgb = some(try r.device.pipeline(POST_VERTEX, source, [2], depth: false))
        }
    } else if !p.rgba {
        p.rgba = some(try r.device.pipeline(POST_VERTEX, POST_FRAGMENT, [2], depth: false))
    }
    let depth = air || c.defocus > 0
    if let some(old) = p.inputs[slot] {
        if depth && !old.textures[0].sample_depth { release_post(r, slot) }
    }
    if !p.inputs[slot] {
        let source = try r.device.render_target(target.w, target.h, sample_depth: depth)
        p.inputs[slot] = { textures: [source, source, source, source, source], bloom: none, history: none }
    }
    let input = p.inputs[slot]!
    let source = input.textures[0]
    try source.resize(target.w, target.h)
    if depth { input.textures[2] = try source.depth_view() }
    else { input.textures[2] = source }
    if c.bloom > 0 { try prepare_bloom(p, input) } else { release_bloom(input) }
    if air { try prepare_air(r, input) } else { release_air(input) }
    if c.adaptation > 0 { try prepare_meter(p, input, slot != 0) } else { release_meter(input) }
    input
}

def release_post(r: Renderer, slot: long) -> void {
    if let some(p) = r.post {
        if let some(input) = p.inputs[slot] {
            release_bloom(input)
            release_air(input)
            release_meter(input)
            input.textures[0].close()
            p.inputs.remove(slot)
        }
    }
}

def draw_bloom(p: PostPass, b: BloomTargets) -> Result<void, Error> {
    let pipeline = p.bloom!
    p.axis[0] = 0
    p.axis[1] = 0
    try b.bright[0].draw(pipeline, p.triangle, p.axis, b.scene)
    p.axis[0] = 1
    try b.horizontal[0].draw(pipeline, p.triangle, p.axis, b.bright)
    p.axis[0] = 0
    p.axis[1] = 1
    try b.bright[0].draw(pipeline, p.triangle, p.axis, b.horizontal)
}

def draw_surface(r: Renderer, target: gfx.Texture, m: MeshNode, eye: s.Vec3,
    data: [f32], samplers: [gfx.Texture], pass: long, run = 0) -> Result<void, Error> {
    let stage = pass & REFLECTIVE ? ObjectPass.Reflective : pass & SHADOW_PASS ? ObjectPass.Depth : ObjectPass.Eye
    prepare_object(data, m, eye, stage)
    // The owner lane is otherwise used only for indoor shadow proxies.
    if stage != ObjectPass.Depth && m.node.id == r.reflector.owner { data[55] = -1f }
    let mat = m.material
    let variant = pass + mesh_variant(m)
    if stage == ObjectPass.Eye { variant += eye_variant(m) }
    // Reuse the pass's backing store. Release borrowed handles even when
    // submission fails; a depth-only pass takes no texture arguments.
    if stage != ObjectPass.Depth {
        let maps = map_variant(mat)
        if pass & (OUTDOOR | REFLECTIVE) && !mat.texture && !maps {
            maps = SOLID_COLOR
            samplers = pass & REFLECTIVE ? depth_samplers : (pass & CLOUD_TABLE ? r.cloud_samplers : r.solid_samplers)
        }
        variant += maps
    }
    let count = samplers.length
    if count && !(variant & SOLID_COLOR) {
        samplers[0] = mat.texture ?? r.white
        if variant & ORM_MAP { samplers += mat.orm_map! }
        if variant & NORMAL_MAP { samplers += mat.normal_map! }
    }
    defer {
        while samplers.length > count { samplers.pop() }
        if count && !(variant & SOLID_COLOR) { samplers[0] = r.white }
    }
    let buffer = r.cache[m.mesh.geometry.id]!.buffer
    let key = stage == ObjectPass.Eye ? variant_key(variant, mat.shader) : variant
    let p = key == 0 ? r.pipeline : r.active.variants[key]!
    if let some(b) = m.batch {
        let instances = run ? r.runs[run - 1].buffer : r.batches[b.id]!.buffer
        try target.draw_instanced(p, buffer, instances, data, samplers)
    } else {
        try target.draw(p, buffer, data, samplers)
    }
}

/** Render into caller storage without advancing simulation. A positive
World.shadow_map selects filtered sunlight, hemisphere fill and unshadowed
point lights. With shadows and positive indirect gain, nearby surfaces
receive one diffuse bounce from sun-visible casters, including batches.
This coarse lattice can miss small sources and hidden layers. It samples
base materials, normal maps, mapped metallic and emission, not custom
surface functions. Indoor bounce sources use mesh normals and scalar
metallic; batches receive indoor lighting but do not supply indoor proxies.
Validate sources before clearing the caller's target. */
def (r: Renderer) render_into(camera: CameraNode, target: gfx.Texture, exposure = 1.0) -> Result<void, Error> {
    try render_frame(r, camera, target, exposure, keep_depth: true)
}

def render_frame(r: Renderer, camera: CameraNode, target: gfx.Texture, exposure: float,
    post_slot = 0, keep_depth = false) -> Result<void, Error> {
    try valid_view(r, camera, target, exposure)
    let l = try lens(camera, target.w, target.h)
    let c = camera.camera
    try check_optics(c)
    let gain = exposure * c.exposure
    let w = camera.node.world
    if !(w.sun_softness >= 0 && w.sun_softness <= 1) { fail err("shadow", "expected sun_softness in [0,1]") }
    if w.shadow_map < 0 || w.shadow_map > r.device.max_size { fail err("shadow", "invalid shadow map size") }
    if !(w.cloud_shadows >= 0 && w.cloud_shadows <= 1 && w.cloud_scale > 0 && math.is_finite(w.cloud_scale) && math.is_finite(w.cloud_height)) {
        fail err("shadow", "expected cloud_shadows in [0,1], positive finite cloud_scale and finite cloud_height")
    }
    let sun: SunMap? = none
    let outdoor = w.shadow_map > 0
    if outdoor && w.shadows && (w.sunlight > 0 || w.indirect > 0) { sun = some(try shadow_projection(w, l.eye)) }
    let count = disk_count(r, w, sun)
    let pass = (outdoor ? OUTDOOR : 0) + (count ? PREPARED : 0)
    if w.cloud_shadows > 0 && w.shadow_map >= 256 && r.device.float_color {
        try prepare_clouds(r)
        pass += CLOUD_TABLE
    }
    select_programs(r, w)
    try prepare_draws(r, w, l, target, sun, pass)
    if let some(dome) = w.sky { try prepare_sky(r, dome, FRAGMENT) }
    let data = outdoor ? r.outdoor_data : r.data
    try prepare_lighting(r, data, w, l.eye, l.clip, gain)
    if outdoor {
        data[148] = w.sun_softness as f32
        data[149] = w.cloud_shadows as f32
        if w.cloud_shadows > 0 { cloud_planes(data, 38, w, l.eye, s.identity_quat()) }
        // Lower-left origin and one step per fragment, as in the sky
        // and atmosphere passes. Use the actual target, not the window.
        let a = 1 / l.projection.c0.x
        let b = 1 / l.projection.c1.y
        light_vector(data, 41, l.rotation.rotate(s.vec3(2 * a / (target.w as float), 0, 0)), 0)
        light_vector(data, 42, l.rotation.rotate(s.vec3(0, 2 * b / (target.h as float), 0)), 0)
        light_vector(data, 43, l.rotation.rotate(s.vec3(-a, -b, -1)), 0)
    }
    let samplers = outdoor ? r.outdoor_samplers : r.samplers
    samplers[1] = r.white
    if let some(map) = sun {
        try shadow_pass(r, w, l.eye, map)
        if count { try prepare_disks(r, count, map.lattice) }
    } else if outdoor {
        light_vector(data, 36, s.vec3(0, 0, 0), 0)
        samplers[2] = r.white
    } else if let some(a) = r.atlas {
        samplers[1] = a.target
    }
    if pass & CLOUD_TABLE {
        r.cloud_samplers[1] = samplers[1]
        r.cloud_samplers[2] = samplers[2]
    } else if outdoor {
        r.solid_samplers[0] = samplers[1]
        r.solid_samplers[1] = samplers[2]
    }
    let input: PostInput? = none
    let scene = target
    let air = c.occlusion > 0 || (c.shafts > 0 && sun != none && w.sunlight > 0)
    if c.antialias || c.vignette != 0 || c.saturation != 1 || c.contrast != 1 || c.bloom > 0 || c.defocus > 0 || air || c.adaptation > 0 {
        input = some(try post_input(r, target, post_slot, c, air))
        if !keep_depth { scene = input!.textures[0] }
    } else if post_slot && r.post != none {
        release_post(r, post_slot)
    }
    try scene.clear(w.background)
    // Only solid surfaces can safely occlude. Use the same wind, camera,
    // instance streams and surviving draws as the subsequent colour pass.
    if w.depth_prefill {
        l.clip.write_f32(r.depth_data)
        for i in 0..w.meshes.length {
            let mask = r.masks[i]
            if !mask.prefill || mask.eye_run < 0 { continue }
            try draw_surface(r, scene, w.meshes[i], l.eye, r.depth_data, depth_samplers, SHADOW_PASS + PREFILL, mask.eye_run)
        }
    }
    // Resolve the complete stack first. One cutout can then save the
    // lighting work of *other* batches behind it, not just its own.
    for i in r.cutouts {
        let run = r.masks[i].eye_run
        if run >= 0 { try draw_surface(r, scene, w.meshes[i], l.eye, data, samplers, pass + PREFILL, run) }
    }
    for i in 0..len(w.meshes) {
        let mask = r.masks[i]
        if mask.opaque && mask.eye_run >= 0 { try draw_surface(r, scene, w.meshes[i], l.eye, data, samplers, pass, mask.eye_run) }
    }
    if w.sky { try draw_sky(r, scene, w, l, gain) }
    if let some(layers) = r.layers {
        if layers.length > 1 { layers.sort(farther) }
        for layer in layers {
            try draw_surface(r, scene, w.meshes[layer.index], l.eye, data, samplers, pass)
        }
    }
    if let some(src) = input {
        // Only render_into needs to retain the caller's geometry depth.
        // Views and stills draw straight into scratch, with no color blit.
        if keep_depth { try src.textures[0].copy_from(target, depth: air || c.defocus > 0) }
        try finish_image(r, src, target, camera, l, sun, gain)
    }
    r.frames++
    if r.frames % 60 == 0 { r.trim(120) }
}

/** Owned, stable GPU snapshot. Subsequent frames cannot overwrite it. */
def (r: Renderer) render(camera: CameraNode, width: long, height: long, exposure = 1.0) -> Result<gfx.Texture, Error> {
    if r.closed { fail err("closed", "renderer closed") }
    let target = try r.device.render_target(width, height)
    if let { error: e } = render_frame(r, camera, target, exposure) { target.close(); fail e }
    target
}

def (c: CameraNode) render(renderer: Renderer, width: long, height: long, exposure = 1.0) -> Result<gfx.Texture, Error> {
    renderer.render(c, width, height, exposure)
}

/** Render and read back a new top-first CPU image. */
def (r: Renderer) capture(camera: CameraNode, width: long, height: long, exposure = 1.0) -> Result<img.Image, Error> {
    let t = try r.render(camera, width, height, exposure)
    defer t.close()
    t.capture()
}

// Keep exact comparable inputs, including edits to shared resources. No
// hash collisions, observers dangling from closed views, or cross-world
// invalidation. Only the first frame / growing the world grows these arrays.
type ViewState = value {
    revision: long, target: long, exposure: float, fov: float, near: float, far: float,
    antialias: bool, vignette: float, saturation: float, contrast: float, bloom: float, adaptation: float, opaque_output: bool,
    gain: float, focus: float, focus_range: float, defocus: float, occlusion: float, occlusion_radius: float, shafts: float,
    ambient: float, sky_color: Color, sun: s.Vec3, sun_color: Color, sunlight: float, indirect: float, shadows: bool, sun_softness: float,
    background: Color, sky: long, sky_parameters: s.Vec3, fog_color: Color, fog_start: float, fog_density: float,
    shadow_map: long, shadow_center: s.Vec3, shadow_span: float, time: float, depth_prefill: bool,
    bounded: bool, receiver_floor: float,
    cloud_shadows: float, cloud_scale: float, cloud_height: float, clouds: long
}
type SurfaceState = value {
    geometry: long, tint: Color, color: Color, roughness: float, metallic: float,
    emission: float, emission_gain: float, texture: long, normal_map: long, orm_map: long,
    shadows: bool, cull_back: bool, unlit: bool, transparent: bool, dither: bool, coverage_pass: bool, shader: long
}
type LightState = value { intensity: float, color: Color, radius: float, enabled: bool }

/** Persistent consumer. A view owns one live texture and its own exposure
and invalidation state. Its camera and world are shared, not ticked. */
type View = {
    renderer: Renderer, camera: CameraNode, texture: gfx.Texture, exposure: float, frames: long,
    state: ViewState, surfaces: [SurfaceState], lights: [LightState], closed: bool, post_slot: long
}

def view_state(c: CameraNode, t: gfx.Texture, exposure: float) -> ViewState {
    let w = c.node.world;
    { revision: w.revision, target: t.revision, exposure, fov: c.fov, near: c.camera.near, far: c.camera.far,
        antialias: c.camera.antialias, vignette: c.camera.vignette, saturation: c.camera.saturation, contrast: c.camera.contrast,
        bloom: c.camera.bloom, gain: c.camera.exposure, focus: c.camera.focus, focus_range: c.camera.focus_range,
        defocus: c.camera.defocus, occlusion: c.camera.occlusion, occlusion_radius: c.camera.occlusion_radius,
        shafts: c.camera.shafts, adaptation: c.camera.adaptation, opaque_output: c.camera.opaque_output, sun_softness: w.sun_softness,
        ambient: w.ambient, sky_color: w.sky_color, sun: w.sun, sun_color: w.sun_color, sunlight: w.sunlight, indirect: w.indirect,
        fog_color: w.fog_color, fog_start: w.fog_start, fog_density: w.fog_density,
        shadows: w.shadows, background: w.background, sky: w.sky ? w.sky!.id : 0, sky_parameters: w.sky_parameters,
        shadow_map: w.shadow_map, shadow_center: w.shadow_center,
        bounded: w.receiver_floor != none, receiver_floor: w.receiver_floor ?? 0.0,
        shadow_span: w.shadow_span, time: w.time, depth_prefill: w.depth_prefill, cloud_shadows: w.cloud_shadows,
        cloud_scale: w.cloud_scale, cloud_height: w.cloud_height, clouds: w.clouds ? w.clouds!.id : 0 }
}
def source_revision(t: gfx.Texture, d: gfx.Device) -> long {
    t.closed || t.device != d ? -1 : t.revision
}
def surface_state(m: MeshNode, d: gfx.Device) -> SurfaceState {
    let mat = m.material;
    { geometry: m.mesh.geometry.id, tint: m.tint, color: mat.color, roughness: mat.roughness, metallic: mat.metallic,
        emission: m.emission, emission_gain: m.emission_gain, texture: mat.texture ? source_revision(mat.texture!, d) : 0,
        normal_map: !mat.unlit && mat.normal_map ? source_revision(mat.normal_map!, d) : 0,
        orm_map: !mat.unlit && mat.orm_map ? source_revision(mat.orm_map!, d) : 0,
        shadows: m.shadows, cull_back: m.cull_back, unlit: mat.unlit, transparent: mat.transparent, dither: mat.dither,
        coverage_pass: mat.coverage_pass, shader: variant_key(0, mat.shader) }
}
def light_state(l: LightNode) -> LightState {
    { intensity: l.intensity, color: l.color, radius: l.radius, enabled: l.enabled }
}

def (r: Renderer) view(camera: CameraNode, width: long, height: long, exposure = 1.0) -> Result<View, Error> {
    if r.closed { fail err("closed", "renderer closed") }
    if !camera.node.alive { fail err("removed", "camera was removed") }
    let t = try r.device.render_target(width, height)
    if let { error: e } = t.linear() { t.close(); fail e }
    r.targets += t
    // The initial revision is device-unique, even across GL name reuse.
    let v: View = { renderer: r, camera, texture: t, exposure, frames: 0, state: view_state(camera, t, exposure),
        surfaces: [], lights: [], closed: false, post_slot: t.revision }
    v
}

def (v: View) close() -> void {
    if v.closed { return }
    v.closed = true
    release_post(v.renderer, v.post_slot)
    v.texture.close()
    let targets = v.renderer.targets
    for i in 0..targets.length { if targets[i] == v.texture { targets.remove(i); break } }
    v.surfaces = []
    v.lights = []
}
def (v: View) resize(width: long, height: long) -> Result<void, Error> {
    try valid_view(v.renderer, v.camera, v.texture, v.exposure)
    try v.texture.resize(width, height)
}

def (v: View) dirty() -> bool {
    if v.closed || v.renderer.closed || v.texture.closed || v.texture.device.closed || !v.camera.node.alive { return false }
    if !v.frames || v.state != view_state(v.camera, v.texture, v.exposure) { return true }
    let w = v.camera.node.world
    if v.surfaces.length != w.meshes.length || v.lights.length != w.lights.length { return true }
    for i in 0..w.meshes.length {
        if v.surfaces[i] != surface_state(w.meshes[i], v.renderer.device) { return true }
    }
    for i in 0..w.lights.length { if v.lights[i] != light_state(w.lights[i]) { return true } }
    false
}

/** True only if this consumer submitted a frame. */
def (v: View) update() -> Result<bool, Error> {
    try valid_view(v.renderer, v.camera, v.texture, v.exposure)
    if !v.dirty() { return false }
    try render_frame(v.renderer, v.camera, v.texture, v.exposure, post_slot: v.post_slot)
    v.state = view_state(v.camera, v.texture, v.exposure)
    let w = v.camera.node.world
    for i in 0..w.meshes.length {
        let state = surface_state(w.meshes[i], v.renderer.device)
        if i == v.surfaces.length { v.surfaces += state } else { v.surfaces[i] = state }
    }
    while v.surfaces.length > w.meshes.length { v.surfaces.pop() }
    for i in 0..w.lights.length {
        let state = light_state(w.lights[i])
        if i == v.lights.length { v.lights += state } else { v.lights[i] = state }
    }
    while v.lights.length > w.lights.length { v.lights.pop() }
    v.frames++
    true
}

/** Commit a feedback edge after its producer finishes. This view sampled the
previous frame of `input`; its later write alone must not wake the view.
Other changes (including subsequent writes to the same texture) still do. */
def (v: View) accept_feedback(input: gfx.Texture) -> void {
    if v.closed || input.closed || input.device != v.renderer.device { return }
    let w = v.camera.node.world
    if w.revision != v.state.revision || w.meshes.length != v.surfaces.length { return }
    for i in 0..w.meshes.length {
        let mat = w.meshes[i].material
        if mat.texture && mat.texture! == input { v.surfaces[i].texture = input.revision }
        if mat.unlit { continue }
        if mat.normal_map && mat.normal_map! == input { v.surfaces[i].normal_map = input.revision }
        if mat.orm_map && mat.orm_map! == input { v.surfaces[i].orm_map = input.revision }
    }
}

/** Refresh on demand and borrow this view's changing texture. */
def (v: View) live() -> Result<gfx.Texture, Error> {
    let _ = try v.update()
    v.texture
}
/** Own a stable copy of this view without another scene draw or CPU read. */
def (v: View) snapshot() -> Result<gfx.Texture, Error> {
    let src = try v.live()
    let t = try src.device.render_target(src.w, src.h)
    if let { error: e } = t.copy_from(src) { t.close(); fail e }
    t
}
def (v: View) capture() -> Result<img.Image, Error> {
    let t = try v.live()
    t.capture()
}
