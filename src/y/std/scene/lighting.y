import std.spatial as s;
import std.math;
import std.color as clr;

// scene.vert/frag uniform layout, in vec4s. All positions are relative to
// the camera, but selection and illumination do not depend on the frustum.
// 0..3 VP, 4..7 model, 8..9 material, 10..12 sky/counts, 13..15 normals.
// The outdoor variant uses 0..31 plus a second VP and its map settings.
const LIGHT_VECTORS = 224
const LAMP_START = 16     // 8 point lights, 2 vectors apiece
const CASTER_START = 32   // 30 oriented shadow proxies, 4 vectors apiece
const PATCH_START = 152   // 24 diffuse radiance samples, 3 vectors apiece

def light_vector(data: [f32], slot: long, v: s.Vec3, w: float) -> void {
    let i = slot * 4
    data[i] = v.x as f32
    data[i + 1] = v.y as f32
    data[i + 2] = v.z as f32
    data[i + 3] = w as f32
}

// The room shader uses all 224 uniform vectors. Pack two atmosphere
// vectors into the spare w lanes of the eight RGB lamp powers, after
// writing the lamps. Both lighting modes share this layout.
def atmosphere_vector(data: [f32], first_lamp: long, rgb: s.Vec3, w: float) -> void {
    let i = (LAMP_START + 2 * first_lamp + 1) * 4 + 3
    data[i] = rgb.x as f32
    data[i + 8] = rgb.y as f32
    data[i + 16] = rgb.z as f32
    data[i + 24] = w as f32
}

def display_rgb(color: long) -> s.Vec3 {
    s.vec3(clr.red(color) as float, clr.green(color) as float, clr.blue(color) as float) / 255.0
}

def linear_channel(v: float) -> float {
    v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4)
}

def linear_rgb(color: long) -> s.Vec3 {
    let c = display_rgb(color)
    s.vec3(linear_channel(c.x), linear_channel(c.y), linear_channel(c.z))
}

// Both the room patches and the reflective sun map inject this amount.
// The eye pass uses the visible emission independently.
def injected(m: MeshNode) -> float { max(m.emission, 0.0) * max(m.emission_gain, 0.0) }

enum ObjectPass { Eye, Depth, Reflective }

// Keep the wind phase stable when moving the camera or rebasing the world.
// The depth variant only needs VP, model and wind (nine vectors).
def prepare_object(data: [f32], m: MeshNode, origin: s.Vec3, pass = ObjectPass.Eye) -> void {
    let world = m.node.matrix()
    let model = world.relative(origin)
    model.write_f32(data, 16)
    // The affine matrix's last element is always 1. Store the surface
    // clock here; reconstruct that constant in the vertex stage.
    data[31] = m.node.world.time as f32
    let amplitude = 0.0
    let phase = 0.0
    if let some(b) = m.batch { amplitude = b.sway }
    if amplitude != 0 {
        let p = world.position()
        phase = 1.9 * m.node.world.time + 0.52 * p.x + 0.31 * p.z
        phase -= math.floor(phase / math.tau) * math.tau
    }
    if pass == ObjectPass.Depth {
        light_vector(data, 8, s.vec3(amplitude, phase, 0), 0)
        return;
    }
    let mat = m.material
    let base = mat.unlit ? display_rgb(mat.color) * display_rgb(m.tint) : linear_rgb(mat.color) * linear_rgb(m.tint)
    let alpha = (clr.alpha(mat.color) * clr.alpha(m.tint)) as float / 65025.0
    let glow = pass == ObjectPass.Reflective ? injected(m) : max(m.emission, 0.0)
    let params = s.vec3(clamp(mat.metallic, 0.0, 1.0), clamp(mat.roughness, 0.06, 1.0), glow)
    light_vector(data, 8, base, alpha)
    light_vector(data, 9, params, mat.unlit ? 1.0 : 0.0)
    // Rows of the inverse transpose, including mirrored and sheared models.
    let inv = model.inverse() ?? s.identity()
    light_vector(data, 13, inv.c0.xyz(), m.node.id as float)
    light_vector(data, 14, inv.c1.xyz(), amplitude)
    light_vector(data, 15, inv.c2.xyz(), phase)
}

type LampSample = value { center: s.Vec3, power: s.Vec3, radius: float }
type ShadowProxy = value {
    id: long, center: s.Vec3, x: s.Vec3, y: s.Vec3, z: s.Vec3, extent: s.Vec3,
    sphere: bool, area: float
}
type PatchSurface = value {
    owner: long, emitter: long, emission: s.Vec3, diffuse: s.Vec3
}
type LightPatch = value {
    center: s.Vec3, normal: s.Vec3, radiance: s.Vec3, area: float,
    score: float, blocker1: long, blocker2: long, emitter: long
}
type Lighting = {
    lamps: [LampSample], casters: [ShadowProxy], patches: [LightPatch], sun: s.Vec3, power: s.Vec3
}

// Map offsets to distances from the three midplanes. This also represents
// a sheared box: its face normals need not be perpendicular to one another.
def add_caster(lighting: Lighting, m: MeshNode, model: s.Mat4) -> void {
    let inverse = model.inverse()
    if !inverse { return; }
    let inv = inverse!
    let g = m.mesh.geometry
    let half = (g.upper - g.lower) * 0.5
    let x = s.vec3(inv.c0.x, inv.c1.x, inv.c2.x)
    let y = s.vec3(inv.c0.y, inv.c1.y, inv.c2.y)
    let z = s.vec3(inv.c0.z, inv.c1.z, inv.c2.z)
    let extent = s.vec3(half.x / x.length(), half.y / y.length(), half.z / z.length())
    let a = model.c0.xyz() * half.x
    let b = model.c1.xyz() * half.y
    let c = model.c2.xyz() * half.z
    let area = a.cross(b).length() + b.cross(c).length() + c.cross(a).length()
    let proxy: ShadowProxy = {
        id: m.node.id, center: model.point((g.lower + g.upper) * 0.5),
        x: x.unit(), y: y.unit(), z: z.unit(), extent, sphere: g.shape == "sphere", area
    }
    // Retain the largest blockers. Keep equal scores in insertion order.
    let list = lighting.casters
    let i = len(list)
    while i > 0 && list[i - 1].area < area { i-- }
    let limit = (PATCH_START - CASTER_START) / 4
    if i >= limit { return; }
    list.insert(i, proxy)
    if len(list) > limit { list.pop(); }
}

def (b: ShadowProxy) slab_coordinates(v: s.Vec3) -> s.Vec3 { s.vec3(b.x.dot(v), b.y.dot(v), b.z.dot(v)) }

// Visibility on the first leg of the bounce. The second leg goes from the
// patch to the individual fragment and is evaluated in scene.frag.
def shadowed(lighting: Lighting, owner: long, point: s.Vec3, ray: s.Vec3, far: float) -> bool {
    for b in lighting.casters {
        if b.id == owner { continue }
        let o = b.slab_coordinates(point - b.center)
        let d = b.slab_coordinates(ray)
        let e = b.extent
        if b.sphere {
            let scale = s.vec3(1.0 / e.x, 1.0 / e.y, 1.0 / e.z)
            let p = o * scale
            let r = d * scale
            let closest = p + r * clamp(-p.dot(r) / r.dot(r), 0.0, far)
            if closest.dot(closest) < 1 { return true }
        } else {
            let span = clip_slab(s.vec2(0.0005, far), o.x, d.x, -e.x, e.x)
            span = clip_slab(span, o.y, d.y, -e.y, e.y)
            span = clip_slab(span, o.z, d.z, -e.z, e.z)
            if span.x <= span.y { return true }
        }
    }
    false
}

def incident(lighting: Lighting, owner: long, point: s.Vec3, n: s.Vec3, area: float) -> s.Vec3 {
    let light = s.vec3(0, 0, 0)
    let sun = n.dot(lighting.sun)
    if sun > 0 && !shadowed(lighting, owner, point, lighting.sun, 1e20) {
        light = lighting.power * sun
    }
    for lamp in lighting.lamps {
        let to = lamp.center - point
        let distance = to.length()
        if distance <= 0.0005 { continue }
        let ray = to / distance
        let cosine = n.dot(ray)
        if cosine > 0 && !shadowed(lighting, owner, point, ray, distance) {
            // A large face cannot intercept more than a hemisphere of power
            // even when its sample point nearly coincides with a lamp.
            let falloff = max(to.dot(to) + lamp.radius * lamp.radius, area / math.tau)
            light = light + lamp.power * (cosine / falloff)
        }
    }
    light
}

// One Lambertian sample per transformed face, never fed by another patch
// or tone-mapped color. Rank textured emitters by their full-white upper
// bound; the measured texture color stays entirely on the GPU.
def add_patch(lighting: Lighting, surface: PatchSurface, center: s.Vec3, normal: s.Vec3, area: float) -> void {
    if area <= 0 { return; }
    let radiance = surface.emission
    if surface.diffuse != s.vec3(0, 0, 0) {
        radiance = radiance + surface.diffuse * incident(lighting, surface.owner, center, normal, area)
    }
    // Prioritize the peak channel at a nominal metre, so saturated sources
    // compete with white ones and enormous walls don't starve small lamps.
    let score = max(radiance.x, max(radiance.y, radiance.z)) * area / (math.pi + area)
    if score <= 0 { return; }
    let list = lighting.patches
    let i = len(list)
    while i > 0 && list[i - 1].score < score { i-- }
    let limit = (LIGHT_VECTORS - PATCH_START) / 3
    if i >= limit { return; }
    // Select two large, nearby blockers in the emitting hemisphere instead
    // of tracing every fragment through every caster for every patch.
    let first = -1
    let second = -1
    let best = 0.0
    let next = 0.0
    for j in 0..len(lighting.casters) {
        let b = lighting.casters[j]
        let delta = b.center - center
        if b.id == surface.owner || delta.dot(normal) < 0 { continue }
        let weight = b.area / (0.001 + delta.dot(delta))
        if weight > best {
            next = best; second = first
            best = weight; first = j
        } else if weight > next {
            next = weight; second = j
        }
    }
    let patch: LightPatch = { center, normal, radiance, area, score, blocker1: first, blocker2: second, emitter: surface.emitter }
    list.insert(i, patch)
    if len(list) > limit { list.pop(); }
}

def add_patches(lighting: Lighting, m: MeshNode, index: long, model: s.Mat4) -> void {
    let mat = m.material
    let emission = injected(m)
    let diffuse = mat.unlit ? 0.0 : 0.96 * (1 - clamp(mat.metallic, 0.0, 1.0)) / math.pi
    if !diffuse && !emission { return; }
    let color = linear_rgb(mat.color) * linear_rgb(m.tint)
    let surface: PatchSurface = {
        owner: m.node.id, emitter: emission > 0 && mat.texture != none ? index : -1,
        emission: color * emission, diffuse: color * diffuse
    }
    let g = m.mesh.geometry
    let sign = model.c0.xyz().cross(model.c1.xyz()).dot(model.c2.xyz()) < 0 ? -1.0 : 1.0
    if g.shape == "triangles" {
        // Stratify large index buffers into at most 16 representative faces.
        let count = len(g.indices) / 3
        let step = (count + 15) / 16
        let i = 0
        while i < count {
            let ia = g.indices[i * 3]
            let ib = g.indices[i * 3 + 1]
            let ic = g.indices[i * 3 + 2]
            let a = model.point(read_xyz(g.vertices, ia * VERTEX_STRIDE))
            let b = model.point(read_xyz(g.vertices, ib * VERTEX_STRIDE))
            let c = model.point(read_xyz(g.vertices, ic * VERTEX_STRIDE))
            let face = (b - a).cross(c - a)
            let area = face.length() * 0.5 * min(step, count - i) as float
            let sample = surface
            if len(g.colors) {
                let rgb = (linear_rgb(g.colors[ia]) + linear_rgb(g.colors[ib]) + linear_rgb(g.colors[ic])) / 3.0
                sample.emission = surface.emission * rgb
                sample.diffuse = surface.diffuse * rgb
            }
            add_patch(lighting, sample, (a + b + c) / 3.0, face.unit() * sign, area)
            i += step
        }
        return;
    }
    let size = g.upper - g.lower
    let center = model.point((g.lower + g.upper) * 0.5)
    let x = model.c0.xyz() * size.x
    let y = model.c1.xyz() * size.y
    let z = model.c2.xyz() * size.z
    // Six cardinal patches for spheres, with the sphere/box area ratio.
    let ratio = g.shape == "sphere" ? math.pi / 6 : 1.0
    for axis in 0..3 {
        let offset = (axis == 0 ? z : axis == 1 ? x : y) * 0.5
        let face = axis == 0 ? x.cross(y) : axis == 1 ? y.cross(z) : z.cross(x)
        let n = face.unit() * sign
        let area = face.length() * ratio
        add_patch(lighting, surface, center + offset, n, area)
        if g.shape == "plane" { return; }
        add_patch(lighting, surface, center - offset, -n, area)
    }
}

def prepare_lighting(r: Renderer, data: [f32], world: World, origin: s.Vec3, view_projection: s.Mat4, exposure: float) -> Result<void, Error> {
    view_projection.write_f32(data)
    let lighting: Lighting = {
        lamps: [], casters: [], patches: [],
        sun: world.sunlight > 0 ? world.sun.unit() : s.vec3(0, 0, 0),
        power: linear_rgb(world.sun_color) * max(world.sunlight, 0.0)
    }
    for l in world.lights {
        if !l.node.active() || !l.enabled || l.intensity <= 0 { continue }
        let lamp: LampSample = {
            center: l.node.matrix().position() - origin, power: linear_rgb(l.color) * l.intensity,
            radius: max(l.radius, 0.01)
        }
        let slot = LAMP_START + 2 * len(lighting.lamps)
        light_vector(data, slot, lamp.center, lamp.radius)
        light_vector(data, slot + 1, lamp.power, 0)
        lighting.lamps += lamp
        if slot + 2 == CASTER_START { break }
    }
    let ambient = max(world.ambient, 0.0)
    atmosphere_vector(data, 0, linear_rgb(world.sky_color) * ambient, world.fog_start)
    atmosphere_vector(data, 4, display_rgb(world.fog_color), world.fog_density)
    light_vector(data, 10, lighting.sun, ambient)
    light_vector(data, 11, lighting.power, max(exposure, 0.0))
    if world.shadow_map > 0 {
        // The shadow pass supplies the lattice phase in y,z.
        light_vector(data, 12, s.vec3(len(lighting.lamps) as float, 0, 0), max(world.indirect, 0.0))
        return;
    }
    // Batches receive the indoor lighting but have no single placement to
    // use as a caster or patch. Their real silhouettes use the outdoor map.
    // Transparent surfaces receive light but never supply proxies or bounce.
    if world.shadows {
        for m in world.meshes {
            if m.batch == none && m.node.active() && m.shadows && !m.material.transparent {
                add_caster(lighting, m, m.node.matrix().relative(origin))
            }
        }
    }
    if world.indirect > 0 {
        for i in 0..len(world.meshes) {
            let m = world.meshes[i]
            if m.batch == none && m.node.active() && !m.material.transparent {
                add_patches(lighting, m, i, m.node.matrix().relative(origin))
            }
        }
    }
    let counts = s.vec3(len(lighting.lamps) as float, len(lighting.casters) as float, len(lighting.patches) as float)
    light_vector(data, 12, counts, max(world.indirect, 0.0))
    for i in 0..len(lighting.casters) {
        let b = lighting.casters[i]
        let slot = CASTER_START + 4 * i
        light_vector(data, slot, b.center, (b.sphere ? -b.id : b.id) as float)
        light_vector(data, slot + 1, b.x, b.extent.x)
        light_vector(data, slot + 2, b.y, b.extent.y)
        light_vector(data, slot + 3, b.z, b.extent.z)
    }
    for i in 0..len(lighting.patches) {
        let p = lighting.patches[i]
        let slot = PATCH_START + 3 * i
        light_vector(data, slot, p.center, p.area / math.pi)
        light_vector(data, slot + 1, p.normal, p.blocker1 as float)
        // Share the last scalar: five low bits for blocker #2 (at most
        // 30 casters), high bits for the atlas column. Zero means absent.
        let flags = p.blocker2 + 1
        if p.emitter >= 0 {
            let column = try emission_slot(r, world.meshes[p.emitter].material.texture!)
            flags += (column + 1) << 5
        }
        light_vector(data, slot + 2, p.radiance, flags as float)
    }
}
