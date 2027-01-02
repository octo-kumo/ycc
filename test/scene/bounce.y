// Outdoor bounce: only the sun lights a right-angle corner. No ambient,
// point lights, exposure changes or temporal history to hide stale color.
import std.scene;
import std.spatial as s;
import std.gfx;
import std.color as clr;

def center(v: scene.View) -> Result<long, gfx.Error> {
    (try v.capture()).pixel(64, 64)
}

// Reconstruct the selected plane in the atlas coordinate system, including
// the orthographic depth sign, snapped light centre and camera rebasing.
def disk_plane(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World()
    let origin = s.vec3(1e9, -5, 1e9)
    let c = w.add(new scene.Camera())
    c.position = origin + s.vec3(0, 0, 6)
    w.indirect = 1
    w.sun = s.vec3(0.2, 0.4, 1)
    w.shadow_map = 512
    w.shadow_center = origin
    w.shadow_span = 14
    let flat = w.mesh(scene.plane(28, 23))
    flat.position = origin + s.vec3(0.38, 0, -0.2)
    flat.euler = s.vec3(0.21, -0.22, 0.16)
    let view = try r.view(c, 117, 93)
    defer view.close()
    for dx in [0.0, 6.9, -6.9] {
        w.shadow_center = origin + s.vec3(dx, 0, 0)
        assert try view.update()
        if !r.device.float_color { assert !r.reflector.owner; continue }
        let u = r.outdoor_data
        let a = r.disks!.data
        assert r.reflector.owner == flat.node.id && a[6] > 0.1f && u[55] < 0f
        let t = flat.node.matrix().relative(c.position)
        for corner in [s.vec3(-14, -11.5, 0), s.vec3(14, 11.5, 0), s.vec3(-14, 11.5, 0)] {
            let p = t.point(corner)
            def light(k: long) -> float {
                u[k] as float * p.x + u[k + 4] as float * p.y + u[k + 8] as float * p.z + u[k + 12] as float
            }
            let q = s.vec3(0.5 * light(128), 0.5 * light(129), -light(130))
            assert abs(q.dot(s.vec3(a[4], a[5], a[6])) + a[7] as float) < 1e-5
        }
    }
    // Mirroring reverses orientation; neither these, mapped receivers,
    // tiny maps nor an instanced plane can inherit the previous mask.
    flat.scale.x = -1
    assert (try view.update()) && !r.reflector.owner
    flat.scale.x = 1
    let normal = try r.device.render_target(1, 1)
    defer normal.close()
    try normal.clear(0xff8080ff)
    flat.material.normal_map = some(normal)
    assert (try view.update()) && !r.reflector.owner
    flat.material.normal_map = none
    w.shadow_map = 128
    assert (try view.update()) && !r.reflector.owner
    flat.visible = false
    w.shadow_map = 512
    let instances = w.batch(scene.plane(28, 23))
    instances.mesh.position = origin
    instances.place(s.vec3(0, 0, 0))
    assert (try view.update()) && !r.reflector.owner
}

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World(daylight: false)
    w.sun = s.vec3(-1, 0, 0.2)
    w.sun_color = 0xffffffff
    w.sunlight = 2.1
    w.shadow_map = 512
    w.shadow_span = 10
    w.indirect = 0
    let camera = w.add(new scene.Camera(fov: s.deg(60)))
    camera.position = s.vec3(0, 0, 4)
    let view = try r.view(camera, 129, 129)
    defer view.close()
    let receiver = w.mesh(scene.plane(5, 5))
    let red = w.batch(scene.plane(2, 3))
    let facing = s.axis_angle(s.vec3(0, 1, 0), s.deg(-90))
    let location = s.vec3(0.85, 0, 1)
    red.place(location, tint: 0xffff0000, orientation: facing)
    let direct = try center(view)
    assert clr.red(direct) > 50 && clr.red(direct) == clr.green(direct)
    w.indirect = 1
    let before = d.draws
    assert try view.update()
    // Two casters, optional full-precision expansion and two visible surfaces.
    let draws = before + (d.float_color ? 5 : 4)
    assert d.draws == draws && d.readbacks == 1 && !d.copies && !d.uploads
    let atlas = r.outdoor_samplers[2]
    if d.float_color {
        assert atlas.float_color && atlas.w == 2 * atlas.h && atlas.h == 17 && r.disks!.target == atlas
        assert r.disks!.inputs[1] == r.outdoor_samplers[1]
    } else { assert !r.disks && atlas == r.shadow! }
    let bounced = try center(view)
    assert clr.red(bounced) > clr.red(direct) + 10 && abs(clr.green(bounced) - clr.green(direct)) <= 2
    assert !(try view.update()) && d.draws == draws
    // Expand, zoom back in, and reuse a smaller corner without allocating.
    w.shadow_span = 137
    assert (try view.update()) && atlas.h >= 175
    let allocations = d.allocations
    w.shadow_span = 10
    assert (try view.update()) && d.allocations == allocations
    assert r.outdoor_samplers[2] == atlas
    // A small map and a pitch-one lattice larger than the cache budget
    // both take the direct route, retaining full-size shadow samples.
    for size in [127, 1024] {
        w.shadow_map = size
        w.shadow_span = 1200
        assert (try view.update()) && r.outdoor_samplers[2] == r.shadow!
    }
    w.shadow_span = 10
    w.shadow_map = 512
    assert (try view.update()) && r.outdoor_samplers[2] == atlas
    if d.float_color { assert r.disks!.inputs[1] == r.outdoor_samplers[1] && r.disks!.inputs[1].w == 512 }
    // Even with emission disabled, ordinary diffuse surfaces reflect the sun.
    w.emission_gain = 0
    assert (try center(view)) == bounced
    w.emission_gain = 1

    // Same point, side wall now entirely outside the camera frustum. Moving
    // the shadow window by many texels must not move the sample lattice.
    camera.fov = s.deg(16)
    assert abs(clr.red(try center(view)) - clr.red(bounced)) <= 2
    w.shadow_center = s.vec3(0.3, 0.5, 0)
    assert abs(clr.red(try center(view)) - clr.red(bounced)) <= 2
    w.indirect = 0.35
    let dim = try center(view)
    assert clr.red(dim) > clr.red(direct) && clr.red(dim) < clr.red(bounced)
    w.indirect = 1
    w.shadows = false
    assert abs(clr.red(try center(view)) - clr.red(direct)) <= 2
    w.shadows = true
    w.shadow_map = 256
    assert abs(clr.red(try center(view)) - clr.red(bounced)) <= 3

    // Sources used only by the reflective pass are still dependencies.
    // Reject feedback from either attachment before changing the target.
    let target = try d.render_target(129, 129, sample_depth: true)
    defer target.close()
    let depth = try target.depth_view()
    let previous = target.revision
    assert r.render_into(camera, depth) is Err<gfx.Error>
    for texture in [depth, target] {
        red.mesh.material.texture = some(texture)
        if let { error: e } = r.render_into(camera, target) { assert e.code == "feedback" } else { assert false }
        assert target.revision == previous
    }
    red.mesh.material.texture = none
    red.mesh.material.metallic = 1.0
    assert abs(clr.red(try center(view)) - clr.red(direct)) <= 2
    red.mesh.material.metallic = 0.0
    w.sunlight = 0
    assert (try center(view)) == 0xff000000
    w.sunlight = 2.1

    // A black partition blocks sunlight on the red side without blocking
    // the camera or the direct beam at the receiver.
    let partition = w.mesh(scene.plane(3, 4), new scene.Material(color: 0xff000000))
    partition.orientation = facing
    partition.position = s.vec3(0.4, 0, 1)
    assert abs(clr.red(try center(view)) - clr.red(direct)) <= 2
    partition.node.remove()
    assert abs(clr.red(try center(view)) - clr.red(bounced)) <= 2
    red.mesh.node.remove()
    assert abs(clr.red(try center(view)) - clr.red(direct)) <= 2

    // A regular, unlit display still illuminates in the absence of sunlight.
    let source = try d.render_target(16, 16)
    defer source.close()
    try source.clear(0xff00ff00)
    w.sunlight = 0
    let panel = w.mesh(scene.plane(2, 3), new scene.Material(texture: source, emission: 1.0, unlit: true))
    panel.position = location
    panel.orientation = facing
    let green = try center(view)
    assert clr.green(green) > 40 && clr.red(green) == 0 && clr.blue(green) == 0
    try source.clear(0xff0000ff)
    let blue = try center(view)
    assert clr.blue(blue) == clr.green(green) && !clr.green(blue)
    w.emission_gain = 0
    assert view.dirty() && (try center(view)) == 0xff000000
    panel.emission_gain = 1
    assert view.dirty() && (try center(view)) == blue
    panel.reset_emission_gain()
    assert (try center(view)) == 0xff000000
    w.emission_gain = 1
    panel.emission = 0
    assert (try center(view)) == 0xff000000
    panel.emission = 1
    w.indirect = 0
    assert (try center(view)) == 0xff000000
    w.indirect = 1
    receiver.material.metallic = 1.0
    assert (try center(view)) == 0xff000000
    try disk_plane(r)
    println(d.driver, ": outdoor bounce red ", clr.red(direct), " -> ", clr.red(bounced), ", emission ", clr.green(green))
}

if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
