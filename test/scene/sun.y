// The shadow caster is outside the camera. A distant world origin and a
// grazing receiver also exercise camera rebasing and PCF slope correction.
import std.scene;
import std.spatial as s;
import std.gfx;
import std.color as clr;

def sunlight(r: scene.Renderer) -> Result<void, gfx.Error> {
    let d = r.device
    let w = new scene.World(daylight: false)
    let origin = s.vec3(1e9, 0, 1e9)
    w.sun = s.vec3(1, 0, 1)
    w.sun_color = 0xffffffff
    w.sunlight = 2.5
    w.indirect = 0
    w.shadow_map = 256
    w.shadow_span = 8
    w.shadow_center = origin
    let camera = w.add(new scene.Camera(fov: s.deg(35)))
    camera.position = origin + s.vec3(0, 0, 4)
    let view = try r.view(camera, 257, 257)
    defer view.close()
    let wall = w.mesh(scene.plane(4, 4))
    wall.position = origin
    let shape = scene.box(0.36, 0.5, 0.36)
    let caster = w.batch(shape)
    caster.mesh.position = origin
    caster.place(s.vec3(1.6, 0, 1.6))
    let distant = w.batch(scene.sphere())
    distant.mesh.position = origin + s.vec3(0, 1000, 0)
    distant.place(s.vec3(0, 0, 0))
    assert try view.update()
    assert d.draws == 3 && r.instance_uploads == 1 && r.uploads == 2 && !d.readbacks
    let shadow = try view.capture()
    assert clr.red(shadow.pixel(128, 128)) < 5
    let lit = clr.red(shadow.pixel(200, 128))
    assert lit > 150
    let partial = 0
    for x in 128..200 {
        let red = clr.red(shadow.pixel(x, 128))
        if red > 10 && red < lit - 10 { partial++ }
    }
    assert partial >= 2
    for x in 0..257 { assert clr.red(shadow.pixel(x, 40)) > 150 }
    assert !(try view.update()) && d.draws == 3
    let allocations = d.allocations
    // An extended sun widens the penumbra, but neither brightens the
    // umbra nor darkens the receiver away from an off-camera caster.
    w.sun_softness = 0.07
    assert view.dirty()
    let soft = try view.capture()
    let penumbra = 0
    let changes = 0
    for x in 128..200 {
        let red = clr.red(soft.pixel(x, 128))
        if red > 10 && red < lit - 10 {
            penumbra++
            if red > clr.red(soft.pixel(x - 1, 128)) { changes++ }
        }
    }
    println(d.backend, ": shadow edge width hard / soft / increasing ", partial, "/", penumbra, "/", changes)
    assert changes * 4 >= penumbra * 3
    assert penumbra > partial && clr.red(soft.pixel(128, 128)) < 5
    assert soft.pixel(200, 128) == shadow.pixel(200, 128)
    for x in 0..257 { assert clr.red(soft.pixel(x, 40)) > 150 }
    w.sun_softness = 0
    w.shadow_center = origin + s.vec3(0, 0.002, 0)
    assert view.dirty() && (try view.capture()).px == shadow.px
    assert r.instance_uploads == 1 && d.allocations == allocations
    // This batch is entirely outside the view; only the shadow can move.
    caster.sway = 0.2
    let breeze = try view.capture()
    w.time = 0.8
    assert (try view.capture()).px != breeze.px && r.instance_uploads == 1
    caster.sway = 0
    caster.mesh.shadows = false
    assert clr.red((try view.capture()).pixel(128, 128)) > 150
    caster.mesh.shadows = true
    caster.clear()
    caster.place(s.vec3(1.6, 0.7, 1.6))
    assert clr.red((try view.capture()).pixel(128, 128)) > 150 && r.instance_uploads == 2
    caster.clear()
    let block = w.mesh(shape)
    block.position = origin + s.vec3(1.6, 0, 1.6)
    w.shadow_map = 512
    assert view.dirty() && clr.red((try view.capture()).pixel(128, 128)) < 5
    assert d.allocations == allocations + 1
    r.trim()
    assert !len(r.batches)
    w.shadows = false
    assert clr.red((try view.capture()).pixel(128, 128)) > 150
    w.shadows = true
    w.shadow_center = origin + s.vec3(0, 20, 0)
    assert clr.red((try view.capture()).pixel(128, 128)) > 150
    w.shadow_center = origin
    let previous = view.texture.revision
    w.shadow_span = 0
    assert view.update() is Err<gfx.Error> && previous == view.texture.revision
    w.shadow_span = 6
    // Now a regular object casts onto an instanced receiver.
    wall.visible = false
    let receiver = w.batch(wall.mesh.geometry)
    receiver.mesh.position = origin
    receiver.place(s.vec3(0, 0, 0), tint: 0xff00ff00)
    let green = try view.capture()
    assert clr.green(green.pixel(128, 128)) < 5
    assert clr.green(green.pixel(200, 128)) > 150 && clr.red(green.pixel(200, 128)) < 60
    w.sun = s.vec3(0, 1, 0)
    assert try view.update()
    // A shear changes the plane's normal. The streamed inverse transpose
    // should light it identically to a rigid rotation with the same normal.
    block.visible = false
    receiver.clear()
    let shear = s.identity()
    shear.c0.z = 1
    receiver.append(shear)
    w.sun = s.vec3(-1, 0, 1)
    let tilted = (try view.capture()).pixel(128, 128)
    receiver.clear()
    receiver.place(s.vec3(0, 0, 0), orientation: s.axis_angle(s.vec3(0, 1, 0), s.deg(-45)))
    assert (try view.capture()).pixel(128, 128) == tilted
}

def instances(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    let camera = w.add(new scene.Camera(fov: s.deg(90)))
    camera.position = s.vec3(0, 0, 1)
    let view = try r.view(camera, 128, 128)
    defer view.close()
    let b = w.batch(scene.plane(0.5, 0.5), new scene.Material(unlit: true))
    b.place(s.vec3(-0.5, 0, 0), tint: 0xffed3241)
    b.place(s.vec3(0.5, 0, 0), tint: 0xff1740cf)
    for i in 0..2000 { b.place(s.vec3(20 + i as float, 0, 0)) }
    let draws = r.device.draws
    let uploads = r.instance_uploads
    let still = try view.capture()
    assert r.device.draws == draws + 1 && r.instance_uploads == uploads + 1
    assert still.pixel(32, 64) == 0xffed3241 && still.pixel(96, 64) == 0xff1740cf
    b.sway = 0.25
    let wind = try view.capture()
    w.time = 1
    assert view.dirty() && (try view.capture()).px != wind.px
    assert r.instance_uploads == uploads + 1 && !(try view.update())
    b.sway = 0
    assert (try view.capture()).px == still.px
    b.clear()
    assert (try view.capture()).pixel(32, 64) == 0xff000000
    r.trim()
    assert !len(r.batches)
    // A rotated child of a reflecting, anisotropic parent has sheared
    // axes. Its leftmost corner reaches 2 * sqrt(2) * 0.25 past center.
    let parent = w.group()
    parent.position = s.vec3(1.65, 0, 0)
    parent.scale = s.vec3(-2, 1, 1)
    try b.mesh.node.reparent(parent)
    b.mesh.euler.z = s.deg(45)
    b.place(s.vec3(0, 0, 0))
    let count = r.device.draws
    assert try view.update()
    assert r.device.draws == count + 1
    parent.position.x = 1.74
    assert try view.update()
    assert r.device.draws == count + 1
    // Include wind displacement even if the undeformed bounds miss.
    b.sway = 0.1
    assert try view.update()
    assert r.device.draws == count + 2
    parent.position.x = 5
    assert try view.update()
    assert r.device.draws == count + 2
}

// Meter only direct sunlight on a large wall. Moving clouds must cross
// draw boundaries, not restart at a node or follow the camera.
def clouds(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    w.sun = s.vec3(0, 0.6, 1)
    w.sunlight = 2.5
    w.shadow_map = 64
    w.shadows = false
    w.cloud_scale = 1.25
    let camera = w.add(new scene.Camera(fov: s.deg(90)))
    camera.position.z = 4
    let v = try r.view(camera, 128, 128)
    defer v.close()
    let wall = w.mesh(scene.plane(12, 12))
    let clear = try v.capture()
    w.cloud_shadows = 0.92
    let cloudy = try v.capture()
    let dark = 0
    let bright = 0
    for y in 0..128 {
        for x in 0..128 {
            let delta = clr.red(clear.pixel(x, y)) - clr.red(cloudy.pixel(x, y))
            if delta > 35 { dark++ }
            if delta == 0 { bright++ }
        }
    }
    assert dark > 1024 && bright > 1024
    wall.visible = false
    let b = w.batch(scene.plane(6, 12))
    b.mesh.position.x = 2
    b.place(s.vec3(-5, 0, 0))
    b.place(s.vec3(1, 0, 0))
    assert (try v.capture()).px == cloudy.px
    camera.position.x = 0.5
    let shifted = try v.capture()
    for x in 0..120 { assert abs(clr.red(shifted.pixel(x, 64)) - clr.red(cloudy.pixel(x + 8, 64))) <= 2 }
    w.time = 15
    assert (try v.capture()).px != shifted.px
    w.cloud_scale = 0
    assert v.dirty() && v.update() is Err<gfx.Error>
    println(r.device.backend, ": cloud shade / sun pixels ", dark, "/", bright)
}

// Both depth-only and reflective shadows survive even a complete eye fade.
def fade(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    let camera = w.add(new scene.Camera(fov: s.deg(90)))
    camera.position.z = 2
    let v = try r.view(camera, 64, 64)
    defer v.close()
    let mat = new scene.Material(unlit: true)
    let b = w.batch(scene.plane(1, 1), mat)
    for i in 0..3 {
        let a = [0, 128, 255][i]
        b.place(s.vec3(i as float - 1, 0, 0), tint: (a << 24) | 0xff0000)
    }
    let solid = try v.capture()
    assert solid.pixel(16, 32) == 0x00ff0000 && solid.pixel(32, 32) == 0x80ff0000
    mat.dither = true
    assert v.dirty()
    let faded = try v.capture()
    let first = faded.pixel(32, 32) == 0xffff0000
    for y in 26..38 {
        for x in 26..38 {
            assert faded.pixel(x - 16, y) == 0xff000000
            assert faded.pixel(x + 16, y) == 0xffff0000
            assert faded.pixel(x, y) == (((x + y) % 2 == 0) == first ? 0xffff0000 : 0xff000000)
        }
    }
    let uploads = r.instance_uploads
    b.coverage(1, 1, 0)
    b.coverage(1, 2, 128)
    assert b.nonopaque == 2 && !v.dirty()
    b.coverage(1, 3, 0)
    assert b.nonopaque == 3
    assert v.dirty() && (try v.capture()).pixel(48, 32) == 0xff000000
    b.coverage(1, 2, 128)
    b.coverage(2, 3, 255)
    assert (try v.capture()).px == faded.px && r.instance_uploads == uploads + 2
    b.coverage(0, 3, 255)
    assert !b.nonopaque && (try v.update())
    b.coverage(0, 1, 0)
    b.coverage(1, 2, 128)
    assert b.nonopaque == 2 && (try v.update())
    w.shadow_map = 128
    w.shadow_span = 6
    w.sun = s.vec3(0, 0, 1)
    w.sunlight = 2.5
    let wall = w.mesh(scene.plane(6, 6))
    wall.position.z = -0.5
    for bounce in [0.0, 1.0] {
        w.indirect = bounce
        b.mesh.shadows = true
        assert clr.red((try v.capture()).pixel(19, 32)) < 5
        b.mesh.shadows = false
        assert clr.red((try v.capture()).pixel(19, 32)) > 150
    }
    b.clear()
    assert !b.nonopaque
}

def combined(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    w.shadow_map = 128
    w.shadow_span = 20
    w.sun = s.vec3(0, 0, 1)
    w.sunlight = 2
    w.indirect = 1
    let camera = w.add(new scene.Camera(fov: s.deg(90)))
    camera.position = s.vec3(0, 0, 4)
    let view = try r.view(camera, 64, 64)
    defer view.close()
    let geo = scene.sphere(0.3)
    let mat = new scene.Material(dither: true)
    let left = w.batch(geo, mat, combine: true)
    let right = w.batch(geo, mat, combine: true)
    let outside = w.batch(geo, mat, combine: true)
    left.place(s.vec3(-1, 0, 0))
    right.place(s.vec3(1, 0, 0))
    outside.place(s.vec3(7, 0, 0))
    let draws = r.device.draws
    let uploads = r.instance_uploads
    assert try view.update()
    assert r.device.draws == draws + 2 && r.instance_uploads == uploads + 2
    assert r.used_runs == 2 && r.runs[0].buffer.count == 2 && r.runs[1].buffer.count == 3
    w.depth_prefill = true
    assert view.dirty() && (try view.update())
    assert r.masks[0].prefill && r.masks[1].prefill && !r.masks[2].prefill
    assert r.device.draws == draws + 5 && r.instance_uploads == uploads + 2
    w.time = 1.0
    assert (try view.update()) && r.instance_uploads == uploads + 2
    outside.clear()
    outside.place(s.vec3(8, 0, 0))
    assert (try view.update()) && r.instance_uploads == uploads + 3
    // Identical revision numbers don't imply identical contributors.
    left.mesh.visible = false
    assert (try view.update()) && r.runs[0].members[0].id == right.id
    right.mesh.visible = false
    left.mesh.visible = true
    assert (try view.update()) && r.runs[0].members[0].id == left.id
    assert r.instance_uploads == uploads + 7
    right.mesh.visible = true
    outside.mesh.visible = false
    right.mesh.tint = 0xffee7777
    assert (try view.update()) && r.used_runs == 4
    right.mesh.reset_tint()
    right.sway = 0.1
    assert (try view.update()) && r.used_runs == 4
    right.sway = 0
    // A single-sided draw can't absorb double-sided neighbors, even
    // with matching materials and the same wind. Split both passes.
    right.mesh.cull_back = true
    assert view.dirty() && (try view.update()) && r.used_runs == 4
    left.mesh.cull_back = true
    assert view.dirty() && (try view.update()) && r.used_runs == 2
    assert !(try view.update())
    right.coverage(0, 1, 128)
    assert (try view.update()) && r.used_runs == 3 && r.runs[2].buffer.count == 2
    assert r.masks[0].prefill && !r.masks[1].prefill
    // Solid left uses the world prefill, fading right resolves its own
    // coverage. Both share one unsplit, undithered shadow submission.
    let before = r.device.draws
    mat.coverage_pass = true
    assert view.dirty() && (try view.update()) && !view.dirty()
    assert r.device.draws == before + 5 && r.used_runs == 3
    assert r.cutouts.length == 1 && r.cutouts[0] == 1
    // Both masks participate, but the combined run is submitted once
    // per pass. Splitting by wind keeps both coverage draws in order.
    left.coverage(0, 1, 64)
    assert (try view.update()) && r.cutouts.length == 2 && r.masks[1].eye_run < 0
    assert r.device.draws == before + 8 && r.used_runs == 2
    right.sway = 0.1
    assert (try view.update()) && r.cutouts[0] == 0 && r.cutouts[1] == 1
    assert r.device.draws == before + 14 && r.used_runs == 4
    mat.transparent = true
    assert (try view.update()) && !r.used_runs && !r.cutouts.length
    assert r.device.draws == before + 16
    assert !r.masks[0].prefill && !r.masks[1].prefill
    mat.transparent = false
    w.shadow_map = 0
    assert (try view.update()) && !r.used_runs
    r.trim()
    assert !r.runs.length && !r.staging.length
}

// A single run covers the whole crossing. Reuse it only while every
// omitted cluster is still outside. Picking always uses source indices.
def clusters(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    w.shadow_map = 128
    w.shadow_span = 20
    w.sun = s.vec3(0, 0, 1)
    w.sunlight = 2
    let camera = w.add(new scene.Camera(fov: s.deg(90)))
    camera.position = s.vec3(0, 0, 4)
    let view = try r.view(camera, 64, 64)
    defer view.close()
    let b = w.batch(scene.box(0.3, 0.3, 0.3), combine: true)
    for x in [-7.0, 0.0, 7.0] {
        for i in 0..(x == 7 ? 3 : 4) { b.place(s.vec3(x, i as float, 0)) }
    }
    assert try view.update()
    assert r.used_runs == 2 && r.runs[0].buffer.count == 4 && r.runs[1].buffer.count == 11
    assert b.count() == 11 && camera.pick(32, 32, 64, 64)!.instance == 4
    let uploads = r.instance_uploads
    w.time = 2
    camera.position = s.vec3(0.01, 0, 4)
    assert (try view.update()) && r.instance_uploads == uploads
    camera.position = s.vec3(7, 0, 4)
    assert (try view.update()) && r.runs[0].buffer.count == 3
    assert camera.pick(32, 32, 64, 64)!.instance == 8
    b.mesh.scale = s.vec3(-1, 1, 1)
    assert (try view.update()) && r.runs[0].buffer.count == 4
    assert camera.pick(32, 32, 64, 64)!.instance == 0
    // Inside the batch bounds but between all three clusters.
    camera.position = s.vec3(3.5, 0, 1)
    assert (try view.update()) && r.runs[0].buffer.count == 0 && r.runs[1].buffer.count == 11
    b.sway = 2
    assert (try view.update()) && r.runs[0].buffer.count >= 8
    b.clear()
    b.sway = 0
    for i in 0..4 { b.place(s.vec3(-3.5, i as float, 0)) }
    b.place(s.vec3(7, 0, 0))
    assert (try view.update()) && r.runs[0].buffer.count == 4 && r.runs[1].buffer.count == 5
    assert camera.pick(32, 32, 64, 64)!.instance == 0
}

// An overhead view reaches +/-4 at the floor. With grazing light a
// caster high above the right edge can still shade the center.
def caster_window(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World()
    let origin = s.vec3(1e9, -80, 1e9)
    w.shadow_center = origin
    w.shadow_map = 512
    w.shadow_span = 32
    w.indirect = 0
    w.sun = s.vec3(0, 1, 0)
    let camera = w.add(new scene.Camera(fov: s.deg(90)))
    camera.position = origin + s.vec3(0, 4, 0)
    camera.euler.x = s.deg(-90)
    let box = scene.box(0.2, 0.2, 0.2)
    for x in [-7.0, 7.0, 5.4, 4.9] {
        let b = w.batch(box)
        b.mesh.position = origin
        b.place(s.vec3(x, 1, 0))
    }
    let view = try r.view(camera, 64, 64)
    defer view.close()
    assert try view.update()
    for mask in r.masks[:4] { assert mask.depth && !mask.opaque }
    w.receiver_floor = some(origin.y)
    assert view.dirty() && (try view.update())
    for mask in r.masks[:4] { assert !mask.depth }
    w.meshes[3].batch!.sway = 0.3
    assert (try view.update()) && r.masks[3].depth
    w.indirect = 1
    assert (try view.update()) && r.masks[2].depth && !r.masks[1].depth
    w.indirect = 0
    w.sun = s.vec3(7, 1, 0)
    assert (try view.update()) && r.masks[1].depth && !r.masks[0].depth
    w.sun = s.vec3(-7, 1, 0)
    assert (try view.update()) && !r.masks[1].depth && r.masks[0].depth
    w.receiver_floor = none
    assert (try view.update()) && r.masks[1].depth && !view.dirty()
    // Eye shading reconstructs position from the same ray used for
    // picking. Cover both axes, a non-square target and a rotated eye.
    camera.euler = s.vec3(-0.53, 0.8, 0.22)
    let wide = try r.view(camera, 237, 91)
    defer wide.close()
    assert try wide.update()
    def axis(i: long) -> s.Vec3 {
        let u = r.outdoor_data
        s.vec3(u[i] as float, u[i + 1] as float, u[i + 2] as float)
    }
    for y in [0.5, 45.5, 90.5] {
        for x in [0.5, 118.5, 236.5] {
            let ray = axis(164) * x + axis(168) * (91 - y) + axis(172)
            assert (ray.unit() - camera.ray(x, y, 237, 91)!.direction).length() < 1e-6
        }
    }
}

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let r = try scene.renderer(d)
    defer r.close()
    try sunlight(r)
    try instances(r)
    try fade(r)
    try clouds(r)
    try combined(r)
    try clusters(r)
    try caster_window(r)
    r.close()
    assert !d.live_targets
    println(d.driver, ": instancing and filtered sunlight ok")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
