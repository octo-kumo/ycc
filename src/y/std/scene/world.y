import std.spatial as s;
import std.gfx;
import std.color as clr;
import std.zlib;

type Error = gfx.Error
type Color = clr.Color
def err(code: str, message: str) -> Error { { code, message } }

// YCC stores the renderer's private YSH_ embeds and optional "compact"
// scene hooks as either plain source or bounded raw DEFLATE. Expand once,
// before inspecting discard/depth semantics or splicing into a variant.
def stage_text(data: str) -> str {
    if !data.starts_with("\x00YSH1") { return data }
    match zlib.inflate(bytes(data[5:]), 1048576) {
        { value: source } => from_bytes(source),
        { error: _ } => "#error Invalid Y shader resource\n"
    }
}

let next_shader = 1
/** Shared, read-only surface function for lit materials. Supply trusted
GLSL ES 3 code defining `void shade(vec3 offset, vec2 uv, float seconds,
inout vec3 albedo, inout vec3 normal, inout vec3 glow, inout float roughness)`.
Offset is from this node's origin in world axes, normal is world-space,
colors are linear. sceneView() and sceneSun() return world directions;
sceneSky(), sceneSunlight() and sceneSunVisibility(unitNormal) expose
incident light. Source lighting estimates use the underlying material.
For self-lit media without surface maps, `emission_only` uses glow as
the final radiance, still applying exposure, fog and the camera lens. */
type Shader = { id: long, source: str, emission_only: bool, full_depth: bool, writes_depth: bool }
def new Shader(source: str, emission_only = false) {
    // Exclude cutouts and depth-writing code even if the material is
    // marked opaque. Test once; shader resources are immutable.
    source = stage_text(source)
    let writes_depth = source.contains("gl_FragDepth")
    let full_depth = !writes_depth && !source.contains("discard")
    { id: next_shader++, source, emission_only, full_depth, writes_depth }
}

/** Shared read-only modifier of outdoor cloud cover. Supply gpu_cloud(fn)
where fn takes projected world XZ, seconds and the built-in cover. Return
the new cover in [0,1]. The same field attenuates sunlight, shafts and bounce. */
type Clouds = { id: long, source: str }
def new Clouds(source: str) { { id: next_shader++, source: stage_text(source) } }

/** Colors and the base texture are display RGB. Emission is a linear
multiplier of the base color. All textures are borrowed. Lit surfaces
also accept linear data maps using the same UVs: tangent-space RGB
normals (+X along U, +Y along V, +Z out) and packed ORM. Red attenuates
ambient and indirect light; green and blue multiply roughness and
metallic (set both factors to 1 to use map values directly). Maps apply
before a custom shader. Degenerate UVs keep the mesh normal.
Transparent surfaces blend after opaque draws, testing but not writing
depth. They receive lighting but do not cast shadows or supply bounce.
On opaque batches, dither uses instance alpha as ordered screen coverage,
not opacity. Surviving samples write depth; shadow casters stay whole.
Set coverage_pass on overlapping, non-coplanar, map-free cutouts or
dithered batches to find the visible depth before shading. Avoid coincident
surfaces: ties at identical depth can be shaded more than once. */
type Material = {
    color: Color, roughness: float, metallic: float, emission: float, unlit: bool,
    texture: gfx.Texture?, shader: Shader?, transparent: bool, normal_map: gfx.Texture?, orm_map: gfx.Texture?,
    dither: bool, coverage_pass: bool
}
def new Material(color: Color = 0xffffffff, roughness = 0.7, metallic = 0.0, emission = 0.0, unlit = false,
    texture?: gfx.Texture, shader?: Shader, transparent = false, normal_map?: gfx.Texture, orm_map?: gfx.Texture,
    dither = false, coverage_pass = false) {
    { color, roughness, metallic, emission, unlit, texture, shader, transparent, normal_map, orm_map, dither, coverage_pass }
}

/** Reusable geometry and default material. Overrides live on a placement. */
type Mesh = { geometry: Geometry, material: Material, tint: Color }
def new Mesh(geometry: Geometry, material?: Material, tint: Color = 0xffffffff) {
    { geometry, material: material ?? new Material(), tint }
}

/** Relative radiance at one meter. Radius softens the near-field falloff. */
type PointLight = { intensity: float, color: Color, radius: float, enabled: bool }
def new PointLight(intensity = 10.0, color: Color = 0xffffffff, radius = 0.1, enabled = true) {
    { intensity, color, radius, enabled }
}

/** Vertical field of view (radians), positive distances along local -Z.
Exposure multiplies the view's gain before tone mapping. Saturation and
contrast are display gains (0..2, neutral 1). Other effects have strength
0..1, default off. Focus is the distance to the sharp plane; focus_range
extends the sharp zone on each side. Occlusion radius is in world units.
Shafts use the outdoor sun map. Adaptation meters scene luminance before
UI and adjusts midtones. Live views ease at different rates into light
and dark using world.time; stills and stopped clocks meter immediately.
Set opaque_output only if the image going into post has alpha one throughout.
This allows RGB-only lens filtering, not a change to material blending. */
type Camera = {
    fov: float, near: float, far: float, antialias: bool, vignette: float, saturation: float, contrast: float, bloom: float,
    exposure: float, focus: float, focus_range: float, defocus: float, occlusion: float, occlusion_radius: float, shafts: float,
    adaptation: float, opaque_output: bool
}
def new Camera(fov = 1.0471975511965976, near = 0.05, far = 1000.0, antialias = false,
    vignette = 0.0, saturation = 1.0, contrast = 1.0, bloom = 0.0, exposure = 1.0,
    focus = 5.0, focus_range = 0.0, defocus = 0.0, occlusion = 0.0, occlusion_radius = 0.5, shafts = 0.0,
    adaptation = 0.0, opaque_output = false) {
    { fov, near, far, antialias, vignette, saturation, contrast, bloom, exposure,
      focus, focus_range, defocus, occlusion, occlusion_radius, shafts, adaptation, opaque_output }
}

/** Update only supplied controls of this shared camera resource. */
def (c: Camera) post(antialias?: bool, vignette?: float, saturation?: float, contrast?: float, bloom?: float,
    exposure?: float, focus?: float, focus_range?: float, defocus?: float, occlusion?: float,
    occlusion_radius?: float, shafts?: float, adaptation?: float, opaque_output?: bool) -> Camera {
    c.antialias = antialias ?? c.antialias
    c.vignette = vignette ?? c.vignette
    c.saturation = saturation ?? c.saturation
    c.contrast = contrast ?? c.contrast
    c.bloom = bloom ?? c.bloom
    c.exposure = exposure ?? c.exposure
    c.focus = focus ?? c.focus
    c.focus_range = focus_range ?? c.focus_range
    c.defocus = defocus ?? c.defocus
    c.occlusion = occlusion ?? c.occlusion
    c.occlusion_radius = occlusion_radius ?? c.occlusion_radius
    c.shafts = shafts ?? c.shafts
    c.adaptation = adaptation ?? c.adaptation
    c.opaque_output = opaque_output ?? c.opaque_output
    c
}

/** A world owns placements, not their shared resources. Emission gain
scales the light sent to other surfaces, not visible glow. The sun vector
points toward the sun. Sky color tints linear ambient light. Positive fog
density fades lit surfaces toward fog_color in display RGB past fog_start
world units from the camera. Unlit surfaces bypass both effects.
An optional sky replaces the solid background, not the ambient light. */
type World = {
    roots: [Node], meshes: [MeshNode], lights: [LightNode], cameras: [CameraNode],
    ambient: float, sky_color: Color, sun: s.Vec3, sun_color: Color, sunlight: float, indirect: float, emission_gain: float, shadows: bool,
    fog_color: Color, fog_start: float, fog_density: float,
    // Optional outdoor path: a texel-snapped square sun map replaces the
    // short-range shadow proxies and bounce patches. Span is the full side.
    shadow_map: long, shadow_center: s.Vec3, shadow_span: float, sun_softness: float, time: float,
    // Optional lower limit on visible receivers, including shafts of
    // light. A continuous opaque floor can bound the caster search.
    receiver_floor: float?, depth_prefill: bool,
    // Outdoor sun attenuation (0..1) by moving clouds. Scale is the
    // width of a cloud cell in world units. Height fixes the field's
    // world-space altitude as the sun turns. Advance time in seconds.
    cloud_shadows: float, cloud_scale: float, cloud_height: float, clouds: Clouds?,
    background: Color, sky: Sky?, sky_parameters: s.Vec3, serial: long, revision: long
}
def new World(daylight = true, sky?: Sky) {
    let background = daylight ? 0xffbed9ed : 0xff000000;
    { roots: [], meshes: [], lights: [], cameras: [], ambient: daylight ? 0.32 : 0.0, sky_color: 0xffffffff,
      fog_color: background, fog_start: 0.0, fog_density: 0.0,
      sun: s.vec3(-0.45, 0.85, 0.35).unit(), sun_color: 0xfffff3dc, sunlight: daylight ? 2.3 : 0.0,
      shadow_map: 0, shadow_center: s.vec3(0, 0, 0), shadow_span: 32.0, sun_softness: 0.0, time: 0.0,
      receiver_floor: none, depth_prefill: false,
      cloud_shadows: 0.0, cloud_scale: 12.0, cloud_height: 0.0, clouds: none,
      indirect: 1.0, emission_gain: 1.0, shadows: true, background, sky, sky_parameters: s.vec3(0, 0, 0), serial: 0, revision: 1 }
}

/** Spatial identity shared by all placements. Parent, children, local,
cached and lifecycle fields are read-only to clients. Use the properties
and reparent so descendant matrices cannot go stale. */
type Node = {
    world: World, id: long, parent: Node?, children: [Node], alive: bool, shown: bool,
    local: s.TRS, cached: s.Mat4, dirty: bool
}
type MeshNode = {
    node: Node, mesh: Mesh, shadows: bool, blocks: bool, cull_back: bool, batch: Batch?,
    own_material: Material?, own_tint: Color?, own_emission: float?, own_emission_gain: float?
}
type CameraNode = { node: Node, camera: Camera, own_fov: float? }
type LightNode = {
    node: Node, light: PointLight, own_intensity: float?, own_enabled: bool?, own_color: Color?, own_radius: float?
}

def (w: World) group() -> Node {
    let local: s.TRS = { position: s.vec3(0, 0, 0), orientation: s.identity_quat(), scale: s.vec3(1, 1, 1) }
    let n: Node = { world: w, id: ++w.serial, parent: none, children: [], alive: true,
        shown: true, local, cached: s.identity(), dirty: false }
    w.roots += n
    w.revision++
    n
}
def (w: World) add(mesh: Mesh) -> MeshNode {
    let m: MeshNode = { node: w.group(), mesh, shadows: true, blocks: true, cull_back: false, batch: none,
        own_material: none, own_tint: none, own_emission: none, own_emission_gain: none }
    w.meshes += m
    m
}
def (w: World) add(camera: Camera) -> CameraNode {
    let c: CameraNode = { node: w.group(), camera, own_fov: none }
    w.cameras += c
    c
}
def (w: World) add(light: PointLight) -> LightNode {
    let l: LightNode = { node: w.group(), light,
        own_intensity: none, own_enabled: none, own_color: none, own_radius: none }
    w.lights += l
    l
}
def (w: World) mesh(geometry: Geometry, material?: Material) -> MeshNode {
    w.add(new Mesh(geometry, material ?? new Material()))
}

// A dirty node always has a dirty subtree. Reading any leaf materializes
// its ancestors first; repeated edits before that need not walk them again.
def invalidate(n: Node) -> void {
    if n.dirty { return }
    n.dirty = true
    for child in n.children { invalidate(child) }
}
def change(n: Node) -> void {
    if !n.alive { return }
    n.world.revision++
    invalidate(n)
}
def (n: Node) matrix() -> s.Mat4 {
    if n.dirty {
        let m = s.trs(n.local.position, n.local.orientation, n.local.scale)
        if let some(p) = n.parent { m = p.matrix() * m }
        n.cached = m
        n.dirty = false
    }
    n.cached
}
def (n: Node) active() -> bool {
    if !n.alive || !n.shown { return false }
    if let some(p) = n.parent { return p.active() }
    true
}
def (n: Node) get visible() -> bool { n.shown }
def (n: Node) set visible(v: bool) -> void {
    if n.shown != v { n.shown = v; n.world.revision++; }
}
def (n: Node) get position() -> s.Vec3 { n.local.position }
def (n: Node) set position(p: s.Vec3) -> void {
    if p != n.local.position { n.local.position = p; change(n) }
}
def (n: Node) get scale() -> s.Vec3 { n.local.scale }
def (n: Node) set scale(p: s.Vec3) -> void {
    if p != n.local.scale { n.local.scale = p; change(n) }
}
def (n: Node) get orientation() -> s.Quat { n.local.orientation }
def (n: Node) set orientation(q: s.Quat) -> void {
    let normalized = q.unit()
    if normalized != n.local.orientation { n.local.orientation = normalized; change(n) }
}
def (n: Node) get euler() -> s.Vec3 { n.orientation.to_euler() }
def (n: Node) set euler(r: s.Vec3) -> void { n.orientation = s.euler(r.x, r.y, r.z); }
def (n: Node) get world_position() -> s.Vec3 { n.matrix().position() }
/** Absent for shear or singular scale; no guessed decomposition. */
def (n: Node) get world_orientation() -> s.Quat? {
    if let some(trs) = n.matrix().decompose() { return some(trs.orientation) }
    none
}
def (n: Node) move(delta: s.Vec3) -> void { n.position += delta; }
def (n: Node) rotate_y(angle: float) -> void { n.orientation = n.orientation * s.axis_angle(s.vec3(0, 1, 0), angle); }

def parent_inverse(parent: Node?) -> Result<s.Mat4, Error> {
    if let some(p) = parent {
        if let some(inv) = p.matrix().inverse() { return inv }
        fail err("singular", "parent transform is not invertible")
    }
    s.identity()
}
/** Set a world-space position, retaining the local rotation and scale. */
def (n: Node) move_to(point: s.Vec3) -> Result<void, Error> {
    if !n.alive { fail err("removed", "node was removed") }
    let inv = try parent_inverse(n.parent)
    n.position = inv.point(point);
}
/** Aim local -Z at a world-space point. An invalid direction does not change the pose. */
def (n: Node) look_at(point: s.Vec3, up?: s.Vec3) -> Result<void, Error> {
    if !n.alive { fail err("removed", "node was removed") }
    let inv = try parent_inverse(n.parent)
    let q = s.look(inv.direction(point - n.world_position), inv.direction(up ?? s.vec3(0, 1, 0)))
    if !q { fail err("direction", "look direction is zero or parallel to up") }
    n.orientation = q!;
}

def siblings(n: Node) -> [Node] {
    if let some(p) = n.parent { return p.children }
    n.world.roots
}
def unlink(n: Node) -> void {
    let list = siblings(n)
    for i in 0..list.length {
        if list[i] == n {
            list.remove(i)
            return
        }
    }
}
/** Omit parent to return to the root. Validate the proposed graph and TRS
before unlinking anything, including for a keep-world reparent. */
def (n: Node) reparent(parent?: Node, keep_world = false) -> Result<void, Error> {
    if !n.alive { fail err("removed", "node was removed") }
    if let some(p) = parent {
        if !p.alive { fail err("removed", "parent was removed") }
        if p.world != n.world { fail err("world", "nodes belong to different worlds") }
        let ancestor = parent
        while ancestor != none {
            let a = ancestor!
            if a == n { fail err("cycle", "reparent would create a cycle") }
            ancestor = a.parent
        }
    }
    if n.parent == parent { return; }
    let local = n.local
    if keep_world {
        let inv = try parent_inverse(parent)
        let parts = (inv * n.matrix()).decompose()
        if !parts { fail err("transform", "local transform would be singular or sheared") }
        local = parts!
    }
    unlink(n)
    n.parent = parent
    let list = siblings(n)
    list += n
    n.local = local
    change(n)
}

def retire(n: Node) -> void {
    n.alive = false
    n.parent = none
    for child in n.children { retire(child) }
    n.children = []
}
/** Idempotently remove this subtree. No other resource or placement is destroyed. */
def (n: Node) remove() -> void {
    if !n.alive { return }
    let w = n.world
    unlink(n)
    retire(n)
    w.meshes = w.meshes.filter(m => m.node.alive)
    w.lights = w.lights.filter(l => l.node.alive)
    w.cameras = w.cameras.filter(c => c.node.alive)
    w.revision++
}

// The typed facades forward the frequent local edits. Their .node is the
// single spatial identity used by groups, parenting and world-space edits.
def (m: MeshNode) get position() -> s.Vec3 { m.node.position }
def (m: MeshNode) set position(v: s.Vec3) -> void { m.node.position = v; }
def (m: MeshNode) get orientation() -> s.Quat { m.node.orientation }
def (m: MeshNode) set orientation(q: s.Quat) -> void { m.node.orientation = q; }
def (m: MeshNode) get euler() -> s.Vec3 { m.node.euler }
def (m: MeshNode) set euler(r: s.Vec3) -> void { m.node.euler = r; }
def (m: MeshNode) get scale() -> s.Vec3 { m.node.scale }
def (m: MeshNode) set scale(v: s.Vec3) -> void { m.node.scale = v; }
def (m: MeshNode) get visible() -> bool { m.node.visible }
def (m: MeshNode) set visible(v: bool) -> void { m.node.visible = v; }
def (m: MeshNode) get material() -> Material { m.own_material ?? m.mesh.material }
def (m: MeshNode) set material(v: Material) -> void { m.own_material = some(v); }
def (m: MeshNode) get tint() -> Color { m.own_tint ?? m.mesh.tint }
def (m: MeshNode) set tint(v: Color) -> void { m.own_tint = some(v); }
def (m: MeshNode) get emission() -> float { m.own_emission ?? m.material.emission }
def (m: MeshNode) set emission(v: float) -> void { m.own_emission = some(v); }
/** By default use world.emission_gain. Set zero to keep a luminous
decoration visible without lighting its surroundings. */
def (m: MeshNode) get emission_gain() -> float { m.own_emission_gain ?? m.node.world.emission_gain }
def (m: MeshNode) set emission_gain(v: float) -> void { m.own_emission_gain = some(v); }
def (m: MeshNode) reset_emission_gain() -> void { m.own_emission_gain = none; }
def (m: MeshNode) reset_material() -> void { m.own_material = none; }
def (m: MeshNode) reset_tint() -> void { m.own_tint = none; }
def (m: MeshNode) reset_emission() -> void { m.own_emission = none; }

def (c: CameraNode) get position() -> s.Vec3 { c.node.position }
def (c: CameraNode) set position(v: s.Vec3) -> void { c.node.position = v; }
def (c: CameraNode) get orientation() -> s.Quat { c.node.orientation }
def (c: CameraNode) set orientation(q: s.Quat) -> void { c.node.orientation = q; }
def (c: CameraNode) get euler() -> s.Vec3 { c.node.euler }
def (c: CameraNode) set euler(r: s.Vec3) -> void { c.node.euler = r; }
def (c: CameraNode) get fov() -> float { c.own_fov ?? c.camera.fov }
def (c: CameraNode) set fov(v: float) -> void { c.own_fov = some(v); }
def (c: CameraNode) reset_lens() -> void { c.own_fov = none; }
def (c: CameraNode) look_at(point: s.Vec3) -> Result<void, Error> { c.node.look_at(point) }

def (l: LightNode) get position() -> s.Vec3 { l.node.position }
def (l: LightNode) set position(v: s.Vec3) -> void { l.node.position = v; }
def (l: LightNode) get intensity() -> float { l.own_intensity ?? l.light.intensity }
def (l: LightNode) set intensity(v: float) -> void { l.own_intensity = some(v); }
def (l: LightNode) get enabled() -> bool { l.own_enabled ?? l.light.enabled }
def (l: LightNode) set enabled(v: bool) -> void { l.own_enabled = some(v); }
def (l: LightNode) get color() -> Color { l.own_color ?? l.light.color }
def (l: LightNode) set color(v: Color) -> void { l.own_color = some(v); }
def (l: LightNode) get radius() -> float { l.own_radius ?? l.light.radius }
def (l: LightNode) set radius(v: float) -> void { l.own_radius = some(v); }
def (l: LightNode) reset_intensity() -> void { l.own_intensity = none; }
def (l: LightNode) reset_light() -> void {
    l.own_intensity = none
    l.own_enabled = none
    l.own_color = none
    l.own_radius = none;
}
