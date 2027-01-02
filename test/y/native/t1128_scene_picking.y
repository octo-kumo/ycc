import std.scene;
import std.spatial as s;

def test() -> Result<void, scene.Error> {
    let w = new scene.World()
    let c = w.add(new scene.Camera(fov: s.deg(60), near: 0.05, far: 10))
    let origin = s.vec3(1e9, -2e9, 3e9)
    c.position = origin + s.vec3(0, 0, 3)
    let m = w.mesh(scene.plane(2, 1))
    m.position = origin
    m.euler = s.vec3(0.15, 0.4, 0.02)
    m.scale = s.vec3(1, 1.5, 0.5)
    let view: scene.Frustum = try c.frustum(800, 600)
    assert c.frustum(0, 300) is Err<scene.Error>
    assert view.intersects(origin) && view.screen_scale(origin) > 173
    assert view.screen_scale(c.position) == 0 && view.intersects(c.position, 0.05)
    assert !view.intersects(origin + s.vec3(0, 0, -7.5), 0.49)
    assert view.intersects(origin + s.vec3(0, 0, -7.5), 0.5)
    assert !view.intersects(origin, -1)
    let wide = try c.frustum(1200, 600)
    let edge = origin + s.vec3(2.55, 0, 0)
    assert !view.intersects(edge) && wide.intersects(edge)
    assert view.project(edge)!.x > 800 && view.intersects(edge, 0.2)
    assert !view.intersects(edge, 0.15)
    assert !view.intersects(origin + s.vec3(0, 2, 0))
    assert view.intersects(origin + s.vec3(0, 2, 0), 0.25)
    let half = try c.frustum(400, 300)
    assert view.screen_scale(origin) == half.screen_scale(origin) * 2
    let hit = c.pick(400, 300, 800, 600)!
    assert hit.mesh == m && abs(hit.distance - 3) < 1e-8
    for y in [0.01, 0.5, 0.99] {
        for x in [0.01, 0.5, 0.99] {
            let point = m.node.matrix().point(s.vec3(x * 2 - 1, y - 0.5, 0))
            let q = c.project(point, 800, 600)!
            assert q == view.project(point)! && view.intersects(point)
            let uv = c.pick(q.x * 2, q.y * 2, 1600, 1200)!.uv
            assert abs(uv.x - x) < 1e-6 && abs(uv.y - y) < 1e-6
        }
    }
    let cover = w.mesh(scene.box(1, 1, 0.1))
    cover.position = origin + s.vec3(0, 0, 1)
    assert c.pick(400, 300, 800, 600)!.mesh == cover
    let r = c.ray(400, 300, 800, 600)!
    assert hit.drag_uv(r)! == hit.uv
    assert hit.drag_uv(c.ray(950, 300, 800, 600)!)!.x > 1
    assert c.pick(950, 300, 800, 600) == none
    cover.blocks = false
    assert w.pick_ray(r)!.mesh == m
    assert w.pick_ray(r, far: 2.9) == none
    c.camera.near = 3.5
    assert !c.pick(400, 300, 800, 600)
    let updated = try c.frustum(800, 600)
    assert !updated.intersects(origin) && view.intersects(origin)
    c.camera.near = 0.5
    // Near and far are inclusive even at a large world origin. A point
    // behind the eye must not project onto the same screen coordinate.
    let clip = try c.frustum(800, 600)
    for depth in [-1.0, 0.0, 0.499999, 0.5, 0.500001, 9.999999, 10.0, 10.000001] {
        let point = c.position - s.vec3(0, 0, depth)
        if depth >= 0.5 && depth <= 10 { assert clip.project(point)! == s.vec2(400, 300) }
        else { assert !clip.project(point) }
    }
    c.euler.y = s.deg(90)
    let turned = try c.frustum(800, 600)
    assert !turned.intersects(origin) && turned.intersects(c.position + s.vec3(-3, 0, 0))
    // Compare against the full homogeneous transform, including offscreen points.
    c.euler = s.vec3(0.31, -0.77, 0.13)
    let tilted = try c.frustum(3440, 1440)
    for offset in [s.vec3(1, 2, -3), s.vec3(10, -3, 2), s.vec3(-4, 1, 5)] {
        let point = c.position + offset
        let v = point - tilted.lens.eye
        let q = tilted.lens.clip * s.vec4(v.x, v.y, v.z, 1)
        if q.w >= 0.5 && q.w <= 10 {
            assert tilted.project(point)! == s.vec2((1 + q.x / q.w) * 1720, (1 - q.y / q.w) * 720)
        } else { assert !tilted.project(point) }
    }
    m.node.remove()
    assert !hit.drag_uv(r)
    c.node.remove()
    assert !c.ray(0, 0, 1, 1)
    assert c.frustum(800, 600) is Err<scene.Error>
    assert view.project(origin)! == s.vec2(400, 300)
    println("scene picking ok")
}
if let { error: e } = test() { eprintln(e.message); exit(1) }
