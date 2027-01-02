// Fixed-exposure, headless lighting checks. The centre ray of each odd
// square capture hits the same point of the white receiver, even when zoomed.
import std.scene;
import std.spatial as s;
import std.color as clr;
import std.img;
import std.gfx;

def center(r: scene.Renderer, cam: scene.CameraNode) -> Result<long, gfx.Error> {
    (try r.capture(cam, width: 129, height: 129)).pixel(64, 64)
}

def similar(a: long, b: long) -> bool {
    abs(clr.red(a) - clr.red(b)) <= 2 && abs(clr.green(a) - clr.green(b)) <= 2 && abs(clr.blue(a) - clr.blue(b)) <= 2
}

def atmosphere(r: scene.Renderer, shadow_map: long) -> Result<void, gfx.Error> {
    let w = new scene.World()
    assert w.sky_color == 0xffffffff && w.fog_density == 0 && w.fog_start == 0
    w.shadow_map = shadow_map
    w.sunlight = 0
    w.indirect = 0
    let cam = w.add(new scene.Camera(fov: s.deg(90)))
    cam.position = s.vec3(1e9, 0, 1e9)
    let wall = w.mesh(scene.plane(10, 10))
    wall.position = cam.position + s.vec3(0, 0, -4)
    // Fill every lamp slot from behind the wall to exercise uniform packing.
    for i in 0..8 {
        let lamp = w.add(new scene.PointLight())
        lamp.position = wall.position + s.vec3(i as float, 0, -1)
    }
    let mark = w.batch(scene.plane(), new scene.Material(unlit: true))
    mark.mesh.position = cam.position
    mark.place(s.vec3(-1.5, 0, -3), tint: 0xff934da5)
    let v = try r.view(cam, 101, 101)
    defer v.close()
    let neutral = (try v.capture()).pixel(50, 50)
    assert !v.dirty() && clr.red(neutral) > 100
    let uploads = r.instance_uploads
    w.sky_color = 0xff0080ff
    assert v.dirty()
    let clear = try v.capture()
    let tint = clear.pixel(50, 50)
    // The half-intensity display green is ~0.216 in linear light.
    assert clr.red(tint) == 0 && abs(clr.green(tint) - 55) <= 2
    assert clr.blue(tint) == clr.blue(neutral) && !(try v.update())
    w.fog_density = 0.69314718056
    assert v.dirty() && (try v.update()) && !v.dirty()
    w.fog_color = 0xffd69463
    assert v.dirty() && (try v.update()) && !v.dirty()
    w.fog_start = 3
    assert v.dirty()
    let fogged = try v.capture()
    // One half-life at the centre; two at the edge (distance ~5, not depth 4).
    assert similar(fogged.pixel(50, 50), clr.lerp(tint, w.fog_color, 50))
    assert similar(fogged.pixel(88, 50), clr.lerp(clear.pixel(88, 50), w.fog_color, 75))
    assert fogged.pixel(25, 50) == 0xff934da5 && !(try v.update())
    w.fog_start = 4.5
    assert (try v.capture()).pixel(50, 50) == tint
    w.fog_density = 0
    assert (try v.capture()).px == clear.px && r.instance_uploads == uploads
}

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let texels = img.create(1, 1)
    texels.fill(0xff30cc60)
    let texture = try d.texture(texels)
    defer texture.close()
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World(daylight: false)
    let wall = w.mesh(scene.plane(6, 4))
    let panel = w.mesh(scene.box(0.1, 2, 1.6), new scene.Material(color: 0xffff1010))
    panel.position = s.vec3(1.25, 0, 1)
    let lamp = w.add(new scene.PointLight(intensity: 1.35))
    lamp.position = s.vec3(0.8, 0, 1.1)
    let cam = w.add(new scene.Camera(fov: s.deg(60)))
    cam.position = s.vec3(0, 0, 4)

    w.indirect = 0
    let direct = try center(r, cam)
    assert clr.red(direct) > 100 && abs(clr.red(direct) - clr.green(direct)) <= 1
    w.indirect = 1
    let bounced = try center(r, cam)
    assert clr.red(bounced) > clr.red(direct) + 20
    assert abs(clr.green(bounced) - clr.green(direct)) <= 2
    // The entire panel is now out of shot (x >= 1.2; frustum x < 0.93).
    cam.fov = s.deg(26)
    assert similar(try center(r, cam), bounced)
    // Reflect the lamp about the receiver normal. Direct irradiance is
    // unchanged, but the lamp is now much farther from the red face.
    lamp.position = s.vec3(-0.8, 0, 1.1)
    let distant = try center(r, cam)
    assert clr.red(distant) + 15 < clr.red(bounced)
    assert abs(clr.green(distant) - clr.green(bounced)) <= 2
    lamp.position = s.vec3(0.8, 0, 1.1)

    // Block only the first leg (lamp -> red panel). Direct white illumination
    // is unchanged. Neither a fixed tint nor an emissive proxy can pass this.
    let blocker = w.mesh(scene.box(0.1, 0.5, 0.3), new scene.Material(color: 0xff000000))
    blocker.position = s.vec3(1, 0, 1.05)
    assert similar(try center(r, cam), direct)
    // Now block only the second leg (red panel -> white wall).
    blocker.position = s.vec3(0.84, 0, 0.7)
    assert similar(try center(r, cam), direct)
    blocker.visible = false
    assert similar(try center(r, cam), bounced)
    lamp.enabled = false
    assert (try center(r, cam)) == 0xff000000
    panel.emission = 1.0
    let glow = try center(r, cam)
    assert clr.red(glow) > clr.green(glow) + 40
    panel.reset_emission()
    lamp.enabled = true
    panel.node.remove()
    assert similar(try center(r, cam), direct)

    // Move the blocker into the direct beam but not the camera ray.
    blocker.visible = true
    blocker.position = s.vec3(0.4, 0, 0.55)
    blocker.euler = s.vec3(0, s.deg(25), 0)
    assert clr.red(try center(r, cam)) < 10
    blocker.shadows = false
    assert similar(try center(r, cam), direct)
    blocker.node.remove()
    lamp.node.remove()

    // Directional sun, textured albedo and the metallic roughness response.
    w.sunlight = 1.0
    w.sun_color = 0xffffffff
    w.sun = s.vec3(0, 0, 1)
    wall.material = new scene.Material(texture: texture, metallic: 1.0, roughness: 0.85)
    let rough = try center(r, cam)
    assert clr.green(rough) > clr.red(rough) + 50
    wall.material.roughness = 0.25
    let smooth = try center(r, cam)
    assert clr.green(smooth) > clr.green(rough) + 60
    w.sun = s.vec3(0, 0, -1)
    assert (try center(r, cam)) == 0xff000000
    w.ambient = 0.32
    assert clr.green(try center(r, cam)) > 30
    wall.material.unlit = true
    let unexposed = try r.capture(cam, width: 129, height: 129, exposure: 0.0)
    assert unexposed.pixel(64, 64) == 0xff30cc60
    wall.tint = 0xff00ffff
    wall.material.color = 0xffffff00
    assert (try center(r, cam)) == 0xff00cc00
    w.fog_density = 10
    assert (try center(r, cam)) == 0xff00cc00
    try atmosphere(r, 0)
    try atmosphere(r, 128)
    println(d.driver, ": lighting ok")
}

if let { error: e } = exercise() { eprintln(e.message); exit(1) }
