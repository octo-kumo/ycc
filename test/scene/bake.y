// Local pose snapshots and the same vertex colors through each real pass.
import std.scene;
import std.spatial as s;
import std.color as clr;
import std.gfx;
import std.img;

def geometry() -> Result<void, scene.Error> {
    let panel = scene.plane(2, 2)
    let paint = [0x80ff8040, 0xff0000ff, 0xff00ff00, 0xff110022]
    let colored = try scene.triangles(panel.vertices, panel.indices, colors: paint)
    paint[0] = 0
    assert colored.colors[0] == 0x80ff8040 && !len(panel.colors)
    assert scene.triangles(panel.vertices, panel.indices, paint[1:]) is Err<scene.Error>
    assert scene.bake([]) is Err<scene.Error>
    let w = new scene.World()
    let plain = w.batch(panel)
    let layer = w.batch(colored, new scene.Material(0xff000000))
    assert scene.bake([plain]) is Err<scene.Error>
    plain.place(s.vec3(-5, 0, 0))
    let white = try scene.bake([plain, layer])
    assert !len(white.colors) && white.indices == panel.indices && white.id != panel.id
    // A reflection with shear and unequal scales. Outer transforms, color,
    // visibility and wind aren't part of this local snapshot.
    let transform = s.mat4(s.vec4(-2, 0, 1, 0), s.vec4(1, 3, 0, 0), s.vec4(0, 0, 0.5, 0), s.vec4(5, 0, 1, 1))
    layer.append(transform, 0x808040ff)
    layer.mesh.position.x = 1e9
    layer.mesh.tint = 0
    layer.mesh.visible = false
    layer.sway = 2
    let merged = try scene.bake([plain, layer])
    assert layer.count() == 1 && plain.count() == 1
    plain.clear()
    layer.clear()
    assert merged.lower == s.vec3(-6, -3, 0) && merged.upper == s.vec3(8, 3, 2)
    assert merged.center == s.vec3(1, 0, 1) && merged.half == s.vec3(7, 3, 1)
    let nested = w.batch(merged)
    nested.append(transform)
    assert nested.lower == s.vec3(-14, -9, -5) && nested.upper == s.vec3(20, 9, 10)
    assert merged.indices == [0, 1, 2, 0, 2, 3, 4, 6, 5, 4, 7, 6]
    assert merged.colors == [0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff, 0x40802040, 0x800000ff, 0x80004000, 0x80090022]
    let ray: scene.Ray = { origin: s.vec3(5, 0, 4), direction: s.vec3(0, 0, -1) }
    let hit = merged.intersect(ray)!
    assert hit.triangle == 2 && hit.distance == 3 && hit.uv == s.vec2(0.5, 0.5)
    assert (hit.normal - s.vec3(3, -1, 6).unit()).length() < 1e-6
    plain.place(s.vec3(0, 0, 0), s.vec3(1, 1, 0))
    assert scene.bake([plain]) is Err<scene.Error>
    plain.clear()
    plain.place(s.vec3(1e12, 0, 0)) // corners collapse after narrowing to f32
    assert scene.bake([plain]) is Err<scene.Error>
}

def near(actual: long, expected: long) -> void {
    for shift in [0, 8, 16, 24] {
        let difference = ((actual >> shift) & 255) - ((expected >> shift) & 255)
        assert abs(difference) <= 2, f"expected {expected:08x}, got {actual:08x}"
    }
}

def gradient(r: scene.Renderer) -> Result<void, scene.Error> {
    let w = new scene.World(daylight: false)
    w.indirect = 0
    let camera = w.add(new scene.Camera())
    camera.position.z = 2
    let v = try r.view(camera, 65, 65)
    defer v.close()
    let plane = scene.plane(2, 2)
    let g = try scene.triangles(plane.vertices, plane.indices, [0x80800000, 0xff0000ff, 0xff0000ff, 0x80800000])
    let panel = w.mesh(g, new scene.Material(unlit: true, emission: 1.0))
    near((try v.capture()).pixel(32, 32), 0xc0400080)
    // Lit RGB interpolates after conversion to linear, alpha is unchanged.
    panel.material.unlit = false
    let lit = (try v.capture()).pixel(32, 32)
    panel.visible = false
    w.mesh(plane, new scene.Material(0xc05c00bc, emission: 1.0))
    near(lit, (try v.capture()).pixel(32, 32))
}

def crowd(r: scene.Renderer) -> Result<void, scene.Error> {
    let w = new scene.World(daylight: false)
    let camera = w.add(new scene.Camera(fov: s.deg(90)))
    camera.position.z = 2
    let v = try r.view(camera, 65, 65)
    defer v.close()
    let material = new scene.Material(unlit: true)
    let parts = w.batch(scene.plane(), material)
    parts.place(s.vec3(-1, 0, 0), tint: 0x80ff0000)
    parts.place(s.vec3(1, 0, 0), tint: 0xff00ff00)
    let original = try v.capture()
    let pose = try scene.bake([parts])
    parts.clear()
    let copies = w.batch(pose, material)
    for i in 0..256 { copies.place(s.vec3(i as float * 4, 0, 0)) }
    let before = r.device.draws
    let uploads = r.uploads
    let streams = r.instance_uploads
    let frame = try v.capture()
    assert r.device.draws == before + 1 && r.uploads == uploads + 1 && r.instance_uploads == streams + 1
    for x in [16, 48] { assert frame.pixel(x, 32) == original.pixel(x, 32) }
    assert camera.pick(48.5, 32.5, 65, 65)!.instance == 0
    assert !(try v.update())
    // Straight vertex alpha multiplies the existing instance, placement,
    // material and texture factors. A changing pose needs no new mesh upload.
    let tex = try r.device.render_target(1, 1)
    defer tex.close()
    try tex.clear(0xffff80ff)
    material.texture = some(tex)
    material.color = 0xffff80ff
    material.transparent = true
    copies.mesh.tint = 0xffff80ff
    copies.clear()
    copies.place(s.vec3(0, 0, 0), tint: 0x8080ffff)
    let glass = try v.capture()
    near(glass.pixel(16, 32), 0xff200000)
    near(glass.pixel(48, 32), 0xff001000)
    assert r.uploads == uploads + 1 && r.instance_uploads == streams + 2
}

def bounce(r: scene.Renderer) -> Result<void, scene.Error> {
    // Side wall lights the receiver. The camera sees only the receiver.
    let w = new scene.World(daylight: false)
    w.sun = s.vec3(-1, 0, 0.2)
    w.shadow_span = 10
    let camera = w.add(new scene.Camera(fov: s.deg(16)))
    camera.position.z = 4
    let v = try r.view(camera, 65, 65)
    defer v.close()
    w.mesh(scene.plane(5, 5))
    let parts = w.batch(scene.plane(2, 3))
    parts.place(s.vec3(0.85, 0, 1), tint: 0xffffff00, orientation: s.euler(0, s.deg(-90), 0))
    let wall = try scene.bake([parts])
    parts.clear()
    let light = new scene.Material(emission: 1.0, unlit: true)
    let panel = w.mesh(wall, light)
    for size in [0, 256] {
        w.shadow_map = size
        let c = (try v.capture()).pixel(32, 32)
        assert clr.red(c) > 40 && clr.green(c) == clr.red(c) && !clr.blue(c)
    }
    panel.visible = false
    let lamps = w.batch(wall, light)
    lamps.place(s.vec3(0, 0, 0), tint: 0xff00ffff)
    let green = (try v.capture()).pixel(32, 32)
    assert clr.green(green) > 40 && !clr.red(green) && !clr.blue(green)
    w.indirect = 0
    w.sunlight = 1
    let before = r.device.draws
    assert try v.update()
    assert r.device.draws == before + 3 // receiver twice and depth-only wall
}

def exercise() -> Result<void, scene.Error> {
    try geometry()
    let d = try gfx.open()
    defer d.close()
    let r = try scene.renderer(d)
    defer r.close()
    try gradient(r)
    try crowd(r)
    try bounce(r)
    println(d.driver, ": baked poses and vertex colors ok")
}

if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
