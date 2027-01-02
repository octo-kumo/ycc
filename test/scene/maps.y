// Linear PBR texture inputs. Exercise the eye and reflective passes using
// real render targets so revision tracking never needs a CPU image upload.
import std.scene;
import std.gfx;
import std.spatial as s;
import std.color as clr;

def center(v: scene.View) -> Result<long, gfx.Error> {
    (try v.capture()).pixel(32, 32)
}

def near(actual: long, expected: long) -> void {
    for shift in [0, 8, 16, 24] {
        let delta = ((actual >> shift) & 255) - ((expected >> shift) & 255)
        assert abs(delta) <= 2, f"expected {expected:08x}, got {actual:08x}"
    }
}

def lighting(r: scene.Renderer, size: long, normal: gfx.Texture, orm: gfx.Texture) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    w.shadow_map = size
    w.shadow_span = 5
    w.indirect = 0
    w.sun = s.vec3(1, 0, 0.2)
    w.sun_color = 0xffffffff
    w.sunlight = 1
    let camera = w.add(new scene.Camera())
    camera.position.z = 2
    let v = try r.view(camera, 65, 65)
    defer v.close()
    let plane = scene.plane(2, 2)
    let mat = new scene.Material()
    let wall = w.mesh(plane, mat)
    let flat = try center(v)
    let uploads = r.uploads
    try normal.clear(0xffe680cc) // tilt towards +U
    mat.normal_map = some(normal)
    assert v.dirty() && clr.red(try center(v)) > clr.red(flat) + 50
    wall.scale.x = -2
    assert (try center(v)) == 0xff000000
    // Mirroring U must leave +V pointing up. A nonuniform scale must not
    // change the tangent-space slope.
    try normal.clear(0xff80e6cc)
    assert v.dirty()
    w.sun = s.vec3(0, 1, 0.2)
    let up = try center(v)
    assert clr.red(up) > clr.red(flat) + 50
    wall.scale.x = 1
    try orm.clear(0xffffffff)
    mat.orm_map = some(orm) // exercise both maps together with the pass-specific inputs
    near(try center(v), up)
    assert r.uploads == uploads && !(try v.update())
    mat.orm_map = none
    let vertices = plane.vertices[:]
    for i in 0..4 { vertices[8 * i + 7] = vertices[8 * i + 6] }
    wall.mesh.geometry = try scene.triangles(vertices, plane.indices)
    near(try center(v), flat)
    wall.mesh.geometry = plane
    mat.normal_map = none

    let base = try r.device.render_target(1, 1)
    defer base.close()
    try base.clear(0xff40cd60)
    mat.texture = some(base)
    mat.metallic = 1
    mat.roughness = 0.9
    w.sun = s.vec3(0, 0, 1)
    let rough = try center(v)
    mat.orm_map = some(orm)
    try orm.clear(0x0000ffff) // zero AO and alpha don't affect direct light or opacity
    near(try center(v), rough)
    try orm.clear(0xffff80ff)
    assert v.dirty()
    let smooth = try center(v)
    assert clr.green(smooth) > clr.green(rough) + 60
    try orm.clear(0xffffff00)
    assert clr.green(try center(v)) > clr.green(rough) + 35
    // Midtones are data, not sRGB. Compare to the equivalent scalar BRDF.
    mat.metallic = 0.6
    try orm.clear(0xffffa080)
    let mixed = try center(v)
    mat.orm_map = none
    mat.metallic *= 128.0 / 255
    mat.roughness *= 160.0 / 255
    near(try center(v), mixed)
    w.sunlight = 0
    w.ambient = 0.5
    mat.orm_map = some(orm)
    assert clr.green(try center(v)) > 100
    try orm.clear(0xff00a080)
    assert (try center(v)) == 0xff000000
    mat.emission = 1
    assert clr.green(try center(v)) > 150
}

// The batch is outside the camera frustum but contributes to sun bounce.
def bounce(r: scene.Renderer, normal: gfx.Texture, orm: gfx.Texture) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    w.sun = s.vec3(-1, 0, 0.2)
    w.sun_color = 0xffffffff
    w.sunlight = 2.1
    w.shadow_map = 256
    w.shadow_span = 10
    let camera = w.add(new scene.Camera(fov: s.deg(16)))
    camera.position.z = 4
    let v = try r.view(camera, 65, 65)
    defer v.close()
    let receiver = w.mesh(scene.plane(5, 5))
    try normal.clear(0xff8080ff)
    try orm.clear(0xffffff00)
    let mat = new scene.Material(0xffff0000, metallic: 1, normal_map: normal, orm_map: orm)
    let source = w.batch(scene.plane(2, 3), mat)
    source.place(s.vec3(0.85, 0, 1), orientation: s.axis_angle(s.vec3(0, 1, 0), s.deg(-90)))
    let bounced = try center(v)
    let uploads = r.instance_uploads
    try orm.clear(0xffffffff)
    let direct = try center(v)
    assert clr.red(direct) + 10 < clr.red(bounced)
    try orm.clear(0xffffff00)
    try normal.clear(0xff008080) // -U points away from the sun
    near(try center(v), direct)
    try normal.clear(0xff8080ff)
    near(try center(v), bounced)
    receiver.material.orm_map = some(orm)
    try orm.clear(0xff00ff00)
    near(try center(v), direct)
    receiver.material.orm_map = none
    assert r.instance_uploads == uploads

    let target = try r.device.render_target(65, 65, sample_depth: true)
    defer target.close()
    let previous = target.revision
    let depth = try target.depth_view()
    for t in [depth, target] {
        mat.normal_map = some(t)
        if let { error: e } = r.render_into(camera, target) { assert e.code == "feedback" } else { assert false }
        mat.normal_map = none
        mat.orm_map = some(t)
        if let { error: e } = r.render_into(camera, target) { assert e.code == "feedback" } else { assert false }
        assert target.revision == previous
    }
    w.indirect = 0 // depth alone has no texture dependencies
    try r.render_into(camera, target)
}

const SURFACE = "void shade(vec3 p, vec2 uv, float seconds, inout vec3 a, inout vec3 n, inout vec3 glow, inout float r) { glow = vec3(n.x, r, 0.0); }"

def dependencies(r: scene.Renderer, normal: gfx.Texture, orm: gfx.Texture) -> Result<void, gfx.Error> {
    let d = r.device
    let w = new scene.World(daylight: false)
    w.indirect = 0
    let camera = w.add(new scene.Camera())
    camera.position.z = 2
    let v = try r.view(camera, 65, 65)
    defer v.close()
    let mat = new scene.Material(roughness: 1, shader: new scene.Shader(SURFACE), normal_map: normal, orm_map: orm)
    let b = w.batch(scene.plane(2, 2), mat)
    b.place(s.vec3(0, 0, 0))
    try normal.clear(0xffe680cc)
    try orm.clear(0xffff2000)
    let pixel = try center(v)
    assert clr.red(pixel) > 200 && clr.green(pixel) < 130
    let draws = d.draws
    let readbacks = d.readbacks
    let allocations = d.allocations
    for t in [normal, orm] {
        try t.clear(0xffffffff)
        assert v.dirty()
        v.accept_feedback(t)
        assert !v.dirty() && !(try v.update())
    }
    assert d.draws == draws
    try orm.clear(0xffffff00)
    assert v.dirty() && (try v.update()) && !(try v.update())
    assert d.draws == draws + 1 && d.readbacks == readbacks && d.allocations == allocations
    // A custom shader can overwrite the normal entirely. GLES may then
    // optimize out the normal sampler while the ORM sampler remains live.
    mat.shader = some(new scene.Shader(SURFACE.replace("glow =", "n = vec3(0., 0., 1.); glow =")))
    assert clr.red(try center(v)) == 0
    let prior = v.texture.revision
    mat.normal_map = some(v.texture)
    if let { error: e } = v.update() { assert e.code == "feedback" } else { assert false }
    let other = try gfx.open()
    defer other.close()
    let foreign = try other.render_target(1, 1)
    defer foreign.close()
    mat.normal_map = some(normal)
    mat.orm_map = some(foreign)
    if let { error: e } = v.update() { assert e.code == "device" } else { assert false }
    mat.orm_map = some(orm)
    assert !v.dirty()
    normal.close()
    assert v.dirty()
    if let { error: e } = v.update() { assert e.code == "closed" } else { assert false }
    assert v.texture.revision == prior
    mat.shader = none
    mat.unlit = true
    assert (try center(v)) == 0xffffffff
    try orm.clear(0xff000000)
    assert !v.dirty()
}

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let normal = try d.render_target(1, 1)
    defer normal.close()
    let orm = try d.render_target(1, 1)
    defer orm.close()
    let r = try scene.renderer(d)
    defer r.close()
    try lighting(r, 0, normal, orm)
    try lighting(r, 128, normal, orm)
    try bounce(r, normal, orm)
    try dependencies(r, normal, orm)
    r.close()
    assert !orm.closed && d.live_targets == 1 && !d.uploads && !d.copies
    println(d.backend, ": normal and ORM maps ok")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
