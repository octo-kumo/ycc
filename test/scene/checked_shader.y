// Link the checked hooks into the real renderer. A discarded part of a
// full-screen plane must expose the sky, not black or the plane's depth.
import std.gfx;
import std.scene;
import std.shader as g;
import std.spatial as s;
import std.color;

def band(x: f32, width: f32) -> f32 { g.smoothstep(-width, width, x) }

def paint(p: g.Vec3, uv: g.Vec2, seconds: f32, m: g.Surface) -> g.Surface {
    let width = g.fwidth(p.x)
    if g.coverage_only() && p.x <= 0f { return m }
    let left = band(-p.x, width)
    if p.x > 0f { g.discard() }
    m.albedo = g.vec3(g.lattice(uv).x * 1e-6f)
    m.glow = g.vec3(left, seconds, uv.y)
    if g.dot(g.view(), m.normal) > 0f { return m }
    m.glow = g.vec3(0f)
    m
}

def background(ray: g.Vec3, sun: g.Vec3, sunlight: g.Vec3, ambient: g.Vec3, seconds: f32) -> g.Vec3 {
    let fill = band(ray.x + g.lattice(ray.xy()).z * 0.001f, 0.1f)
    g.mix(ambient, g.vec3(0f, seconds, 1f), fill) + g.sky_parameters()
}

def cover(p: g.Vec2, t: f32, scattered: f32) -> f32 {
    g.mix(scattered, 1f, band(p.x + t + g.lattice(p).y, 1f))
}

// Ignores the scattered layer altogether. The GL compiler may remove
// the corner table but keep the depth and radiance samplers after it.
def blanket(p: g.Vec2, t: f32, scattered: f32) -> f32 { 0.6f }

def exercise() -> Result<void, gfx.Error> {
    let device = try gfx.open()
    defer device.close()
    let renderer = try scene.renderer(device)
    defer renderer.close()
    let dome = new scene.Sky(gpu_sky(background, "compact"))
    assert dome.source == gpu_sky(background)
    let world = new scene.World(daylight: false, sky: dome)
    let camera = world.add(new scene.Camera(fov: s.deg(90)))
    camera.position = s.vec3(0, 0, 1)
    let stored = gpu_surface(paint, "compact")
    assert stored.length < gpu_surface(paint).length
    let material = new scene.Material(shader: new scene.Shader(stored))
    assert material.shader!.source == gpu_surface(paint) && !material.shader!.full_depth
    world.mesh(scene.plane(2, 2), material)
    let view = try renderer.view(camera, 64, 64)
    defer view.close()
    let first = try view.capture()
    let plane = first.pixel(16, 32)
    let sky = first.pixel(48, 32)
    assert color.red(plane) > 200 && color.blue(plane) > 100 && !color.green(plane)
    assert !color.red(sky) && !color.green(sky) && color.blue(sky) > 200
    world.depth_prefill = true
    world.time = 1
    let later = try view.capture()
    assert !renderer.masks[0].prefill
    assert color.green(later.pixel(16, 32)) > 200 && color.green(later.pixel(48, 32)) > 200
    // Re-evaluate the same discard in a coverage pass and equality draw.
    // It must not turn into a solid prefill or write depth over the sky.
    let before = device.draws
    material.coverage_pass = true
    assert view.dirty()
    assert (try view.update()) && !view.dirty()
    assert device.draws == before + 3 && !renderer.masks[0].prefill
    material.transparent = true
    assert (try view.update()) && device.draws == before + 5
    material.transparent = false
    world.sky_parameters = s.vec3(1, 0.5, 0.2)
    assert view.dirty() && (try view.update()) && !view.dirty()
    material.shader = some(new scene.Shader(gpu_surface(paint), emission_only: true))
    for size in [0, 128] {
        world.shadow_map = size
        assert try view.update()
    }
    // Exercise all three programs, including reuse when the world
    // switches fields. No material re-creation should be necessary.
    let clouds = new scene.Clouds(gpu_cloud(cover, "compact"))
    assert clouds.source == gpu_cloud(cover)
    world.sunlight = 1
    world.cloud_shadows = 0.5
    camera.camera.shafts = 1
    for on in [true, false, true] {
        world.clouds = on ? some(clouds) : none
        assert view.dirty() && (try view.update()) && !view.dirty()
    }
    assert !renderer.cloud_samplers.length
    world.shadow_map = 256
    world.clouds = some(clouds)
    material.shader = some(new scene.Shader(gpu_surface(paint)))
    assert try view.update()
    let count = device.draws
    let tables = renderer.cloud_samplers
    if device.float_color {
        // Both 256-square seed sets share the otherwise unused paint slot.
        assert tables.length == 3 && tables[0].w == 512 && tables[0].h == 256 && tables[0].float_color
        assert tables[1] == renderer.outdoor_samplers[1] && tables[2] == renderer.outdoor_samplers[2]
    } else { assert !len(tables) }
    assert !(try view.update()) && device.draws == count
    // Reuse across weather programs and switching to the analytic path.
    for size in [128, 256] {
        world.shadow_map = size
        world.clouds = some(new scene.Clouds(gpu_cloud(blanket)))
        assert try view.update()
        if device.float_color { assert renderer.cloud_samplers[0] == tables[0] && !tables[0].closed }
    }
    material.shader = some(new scene.Shader(gpu_surface(paint), emission_only: true))
    let extra = try device.render_target(1, 1)
    defer extra.close()
    material.orm_map = some(extra)
    assert view.update() is Err<gfx.Error>
    view.close()
    renderer.close()
    if device.float_color { assert tables[0].closed }
    println(device.backend, ": checked surface and sky ok")
}
if let { error: e } = exercise() { eprintln(e.message); exit(1) }
