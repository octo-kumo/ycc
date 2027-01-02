import std.scene;
import std.gfx;
import std.spatial as s;
import std.color;

const STYLE = "void shade(vec3 p, vec2 uv, float seconds, inout vec3 albedo, inout vec3 normal, inout vec3 glow, inout float roughness) { glow = vec3(p.x > 0.0 ? 1.0 : 0.0, seconds, uv.y); }"

// Isolate the public lighting inputs in glow; suppress the default lobes.
const PROBE = "void shade(vec3 p, vec2 uv, float t, inout vec3 a, inout vec3 n, inout vec3 g, inout float rough) { g = vec3(sceneSunVisibility(n) * sceneSunlight().r * sceneSun().z, sceneSky().g, max(0.0,sceneView().x)); a = vec3(0.0); n = -n; }"

def incident(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    let at = s.vec3(1e9, -1e9, 1e9)
    let lens = new scene.Camera(fov: s.deg(45))
    let camera = w.add(lens)
    camera.position = at + s.vec3(0, 0, 2)
    let mat = new scene.Material(metallic: 1.0, shader: new scene.Shader(PROBE))
    w.mesh(scene.plane(3, 3), mat).position = at
    let blocker = w.mesh(scene.box(0.27, 0.4, 0.27))
    blocker.position = at + s.vec3(1, 0, 1)
    w.sun = s.vec3(1, 0, 1)
    w.sun_color = 0xffff0000
    w.sunlight = 1
    w.sky_color = 0xff00ff00
    w.ambient = 0.5
    w.indirect = 0
    w.shadow_center = at
    w.shadow_span = 4
    let v = try r.view(camera, 129, 129)
    defer v.close()
    for size in [0, 256] {
        w.shadow_map = size
        let image = try v.capture()
        let left = image.pixel(18, 64)
        let center = image.pixel(64, 64)
        assert color.red(left) > 200 && color.red(center) < 5
        assert color.green(center) > 180 && color.green(left) == color.green(center)
        assert color.blue(left) > 100 && color.blue(image.pixel(110, 64)) == 0
        // View and camera exposures multiply in linear light before tone mapping.
        lens.post(exposure: 0.5)
        assert v.dirty() && color.green((try v.capture()).pixel(64, 64)) < color.green(center) - 20
        v.exposure = 2
        assert (try v.capture()).px == image.px
        lens.exposure = 1
        v.exposure = 1
        w.sunlight = 0
        w.ambient = 0
        assert (try v.capture()).pixel(110, 64) == 0xff000000
        w.sunlight = 1
        w.ambient = 0.5
    }
}

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World(daylight: false)
    let camera = w.add(new scene.Camera(fov: s.deg(90)))
    let center = s.vec3(1e9, 1e9, 1e9)
    camera.position = center + s.vec3(0, 0, 1)
    let mat = new scene.Material(shader: new scene.Shader(STYLE))
    let plane = scene.plane(2, 2)
    let m = w.mesh(plane, mat)
    m.position = center
    let v = try r.view(camera, 128, 128)
    defer v.close()
    let first = try v.capture()
    assert color.red(first.pixel(32, 64)) == 0 && color.red(first.pixel(96, 64)) > 200
    assert color.blue(first.pixel(64, 32)) > color.blue(first.pixel(64, 96))
    assert color.green(first.pixel(64, 64)) == 0 && !v.dirty()
    w.time = 1.0
    assert v.dirty() && color.green((try v.capture()).pixel(64, 64)) > 200
    let last = v.texture.revision
    mat.shader = some(new scene.Shader("missing shade"))
    assert v.update() is Err<gfx.Error> && v.texture.revision == last
    mat.shader = none
    assert v.dirty() && (try v.capture()).pixel(64, 64) == 0xff000000
    m.visible = false
    mat.shader = some(new scene.Shader(STYLE))
    w.shadow_map = 128
    let b = w.batch(plane, mat)
    b.mesh.position = center
    b.place(s.vec3(0, 0, 0))
    w.time = 0
    assert (try v.capture()).px == first.px
    mat.unlit = true
    assert v.update() is Err<gfx.Error>
    try incident(r)
    println("shared surface functions ok")
}
if let { error: e } = exercise() { eprintln(e.message); exit(1) }
