import std.scene;
import std.spatial as s;
import std.math;

def stream() -> Result<void, scene.Error> {
    let w = new scene.World()
    let g = try scene.triangles([1f, 2f, -1f, 0f, 0f, 1f, 0f, 0f,
                                 3f, 2f, 1f, 0f, 0f, 1f, 1f, 0f,
                                 1f, 6f, 3f, 0f, 0f, 1f, 0f, 1f], [0, 1, 2])
    let b = w.batch(g)
    let data = b.data
    let revision = w.revision
    b.clear()
    assert b.epoch == 0 && b.revision == 0 && w.revision == revision

    // Off-center and sheared. Both xx and the translation round on
    // upload; the resulting endpoints still need binary64.
    b.append(s.mat4(s.vec4(1.00000001, -2.5, 0, 0), s.vec4(3, -0.5, 0, 0),
        s.vec4(-2, 4, 0.125, 0), s.vec4(16777217, -5.5, 2, 1)), 0x7f0811fe)
    assert data == [1f, 3f, -2f, 16777216f, -2.5f, -0.5f, 4f, -5.5f, 0f, 0f, 0.125f, 2f,
                    8f / 255f, 17f / 255f, 254f / 255f, 127f / 255f]
    assert b.lower == s.vec3(16777217, -20, 1.875) && b.upper == s.vec3(16777239, 3, 2.375)
    b.place(s.vec3(-4, 2, 4), s.vec3(-1, 0, 1))
    assert b.lower == s.vec3(-7, -20, 1.875) && b.upper == s.vec3(16777239, 3, 7)
    assert math.is_signed_zero(data[20] as float) && math.is_signed_zero(data[24] as float)
    assert b.nonopaque == 1 && b.count() == 2 && b.revision == 2 && w.revision == revision + 2
    b.coverage(0, 1, 127)
    b.clear()
    b.clear()
    assert data.length == 0 && b.nonopaque == 0 && b.epoch == 1 && b.revision == 3 && w.revision == revision + 3

    let zero = s.vec3(0, 0, 0)
    let neg = s.vec3(math.neg_zero, math.neg_zero, math.neg_zero)
    for v in [zero, neg, zero] { b.place(v, v) }
    assert data.length == 48 && b.lower == zero && b.upper == zero
    assert math.is_signed_zero(b.lower.x) && !math.is_signed_zero(b.upper.x)
    for i in 16..28 { assert math.is_signed_zero(data[i] as float) }

    // Finite f32 coefficients may overflow if summed in f32.
    b.clear()
    let large = 3.4e38f as float
    let tiny = 1.4e-45f as float
    let col = s.vec4(large, 0, 0, 0)
    b.append(s.mat4(col, s.vec4(large, tiny, 0, 0), col, s.vec4(large, 0, 0, 1)))
    assert b.lower.x == large * 3 && b.upper.x == large * 13
    assert tiny > 0 && b.lower.y == tiny * 2 && b.upper.y == tiny * 6

    // After growth the same stream is refilled without allocating.
    let pose = s.trs(s.vec3(4, 5, 6), s.euler(0.68, -0.4, 1.2), s.vec3(-2, 3, 0.5))
    b.clear()
    for i in 0..256 { b.append(pose, i) }
    let start = heap_used()
    for frame in 0..8 {
        b.clear()
        for i in 0..256 { b.append(pose, i) }
    }
    assert heap_used() == start && b.count() == 256 && b.nonopaque == 256
}

def run() -> Result<void, scene.Error> {
    try stream()
    let w = new scene.World()
    let c = w.add(new scene.Camera())
    let group = w.group()
    group.position = s.vec3(1e9, -7, 3e9)
    let b = w.batch(scene.plane())
    try b.mesh.node.reparent(group)
    assert (try c.fit(group)) == group.position
    assert !c.pick(50, 50, 100, 100)
    b.place(s.vec3(2, 0, 0))
    b.place(s.vec3(0, 0, 0), s.vec3(-2, 2, 1), 0xff123456)
    b.append(s.trs(s.vec3(0, 0, 1), s.identity_quat(), s.vec3(1, 1, 1)))
    assert b.count() == 3 && b.lower.x == -1 && b.upper.x == 2.5 && b.upper.z == 1
    c.position = group.position + s.vec3(0, 0, 4)
    let hit = c.pick(50, 50, 100, 100)!
    assert hit.mesh == b.mesh && hit.instance == 2 && hit.uv == s.vec2(0.5, 0.5)
    let forward = c.ray(50, 50, 100, 100)!
    assert w.pick_ray(forward, near: 3.5)!.instance == 1
    b.place(s.vec3(-3, 0, 0))
    assert hit.drag_uv(forward)! == hit.uv
    b.clear()
    for i in 0..3 { b.place(s.vec3(i as float, 0, 0)) }
    assert !hit.drag_uv(forward) && b.lower.x == -0.5
    b.mesh.blocks = false
    assert !w.pick_ray(forward)
    let outlier = w.mesh(scene.box())
    outlier.position = group.position + s.vec3(1e6, 0, 0)
    assert c.fit() is Err<scene.Error>
    outlier.visible = false
    c.euler = s.vec3(-0.5, 0.75, 0)
    for width in [90, 210] {
        let at = try c.fit(group, aspect: width as float / 120.0)
        let center = c.project(at, width, 120)!
        assert abs(center.x - width as float / 2) < 0.001 && abs(center.y - 60) < 0.001
        for x in [-0.5, 2.5] {
            for y in [-0.5, 0.5] {
                let p = c.project(group.position + s.vec3(x, y, 0), width, 120)!
                assert p.x > 0 && p.x < width as float && p.y > 0 && p.y < 120
            }
        }
    }
    let before = c.position
    assert c.fit(aspect: 0) is Err<scene.Error>
    assert c.fit(padding: 0.99) is Err<scene.Error>
    group.remove()
    assert c.fit(group) is Err<scene.Error> && c.position == before
    println("instance picking and framing ok")
}
if let { error: e } = run() { eprintln(e.message); exit(1) }
