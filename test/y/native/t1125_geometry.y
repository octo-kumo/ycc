import std.scene;
import std.spatial as s;
import std.math;

def ray(origin: s.Vec3, direction: s.Vec3) -> scene.Ray { { origin, direction } }
def close(a: float, b: float) -> bool { abs(a - b) < 1e-7 }
def xyz(v: [f32], i: long) -> s.Vec3 { s.vec3(v[i] as float, v[i + 1] as float, v[i + 2] as float) }

// Every generated triangle has outward CCW winding and unit vertex normals,
// including seam and pole faces. No degenerate pole triangles.
def check_mesh(g: scene.Geometry) -> void {
    let data = g.vertices
    assert scene.triangles(data, g.indices) is Ok<scene.Geometry>
    for i in 0..len(data) / 8 {
        assert close(xyz(data, i * 8 + 3).length(), 1)
        for j in 6..8 { assert data[i * 8 + j] >= 0f && data[i * 8 + j] <= 1f }
    }
    for i in 0..len(g.indices) / 3 {
        let start = g.indices[i * 3] * 8
        let a = xyz(data, start)
        let b = xyz(data, g.indices[i * 3 + 1] * 8)
        let c = xyz(data, g.indices[i * 3 + 2] * 8)
        let face = (b - a).cross(c - a)
        assert face.dot(xyz(data, start + 3)) > 0
        if g.shape != "plane" && g.shape != "ring" { assert face.dot(a) > 0 }
    }
}

let x = s.vec3(1, 0, 0)
let y = s.vec3(0, 1, 0)
let z = s.vec3(0, 0, 1)
let zero = s.vec3(0, 0, 0)
let panel = scene.plane(4, 2)
assert panel.shape == "plane" && panel.upper == s.vec3(2, 1, 0) && panel.lower == -panel.upper
assert panel.vertices.length == 4 * 8 && panel.indices.length == 6
check_mesh(panel)

// Inverse-transforming the direction without normalizing preserves distance.
let placement = s.trs(s.vec3(-1, 2, -4), s.euler(0.3, 0.6, 0), s.vec3(3, 2, 0.5))
let inverse = placement.inverse()!
let eye = s.vec3(1, 3, 8)
for uv in [s.vec2(0, 0), s.vec2(0, 1), s.vec2(1, 0), s.vec2(1, 1), s.vec2(0.5, 0.5), s.vec2(0.25, 0.75)] {
    let target = placement.point(s.vec3(uv.x * 4 - 2, uv.y * 2 - 1, 0))
    let local = ray(inverse.point(eye), inverse.direction((target - eye).unit()))
    let hit = panel.intersect(local)!
    assert close(hit.distance, (target - eye).length()) && hit.normal == z
    assert (hit.uv - uv).length() < 1e-9
}
let center = ray(z * 6, -z * 2)
assert panel.intersect(center, 3, 3)!.triangle == 0
assert panel.intersect(center, 3.01) == none && panel.intersect(center, far: 2.99) == none
assert panel.intersect(center, -1) == none && panel.intersect(center, 4, 2) == none
assert panel.intersect(ray(-z, z))!.normal == z
assert panel.intersect(ray(z, z)) == none && panel.intersect(ray(z, zero)) == none
assert panel.intersect(ray(z, x)) == none && panel.intersect(ray(z, z * math.nan)) == none
let outside = ray(s.vec3(4, -2, 1), -z)
assert panel.intersect(outside) == none
assert panel.plane_uv(outside)! == s.vec2(1.5, -0.5) && panel.plane_uv(outside, 1)! == s.vec2(1.5, -0.5)
assert panel.plane_uv(outside, -1) == none && panel.plane_uv(outside, 2) == none
assert panel.plane_uv(ray(z, x)) == none && panel.plane_uv(ray(z, z)) == none

let cube = scene.box(2, 4, 6)
assert cube.shape == "box" && cube.upper == s.vec3(1, 2, 3) && cube.lower == -cube.upper
assert cube.vertices.length == 24 * 8 && cube.indices.length == 36
check_mesh(cube)
for axis in [x, -x, y, -y, z, -z] {
    let hit = cube.intersect(ray(axis * 10, -axis))!
    assert hit.normal == axis && hit.uv == s.vec2(0.5, 0.5)
    assert hit.distance == 10 - abs(axis.dot(cube.upper))
}
assert cube.intersect(center, near: 2)!.distance == 4.5
assert cube.intersect(ray(zero, y))!.distance == 2

let drum = scene.cylinder(2, 6, 8, smooth: true)
check_mesh(drum)
assert drum.shape == "cylinder" && drum.upper == s.vec3(2, 3, 2) && drum.lower == -drum.upper
assert drum.indices.length == 8 * 12 && drum.intersect(ray(y * 5, -y))!.normal == y
assert drum.intersect(ray(-y * 5, y))!.uv.y == 0
assert close(drum.intersect(center)!.distance, 2) && close(drum.intersect(center)!.uv.y, 0.5)
check_mesh(scene.cylinder(segments: 3, top_radius: 1.0))
for smooth in [false, true] {
    let cone = scene.cylinder(top_radius: 0.0, smooth: smooth)
    check_mesh(cone)
    assert cone.indices.length == 16 * 6
    assert close(cone.intersect(center)!.distance, 2.875)
    assert close(cone.intersect(ray(y * 5, -y))!.uv.y, 1)
    check_mesh(scene.cylinder(segments: 5, top_radius: 0.28, smooth: smooth))
}

let band = scene.ring(0.5, 1.0, 8)
check_mesh(band)
check_mesh(scene.ring(segments: 3))
assert band.shape == "ring" && band.upper == x + z && band.lower == -band.upper
assert band.vertices.length == 18 * 8 && band.indices.length == 8 * 6
assert band.intersect(ray(y, -y)) == none
let rim = band.intersect(ray(y + x * 0.75, -y))!
assert rim.normal == y && close(rim.uv.x, 0.25) && close(rim.uv.y, 0.5)
assert band.intersect(ray(y + z * 0.75, -y))!.uv.x == 0

let ball = scene.sphere()
assert ball.id != cube.id && ball.id != panel.id && cube.id != panel.id
assert ball.shape == "sphere" && ball.upper == s.vec3(0.5, 0.5, 0.5) && ball.lower == -ball.upper
check_mesh(ball)
check_mesh(scene.sphere(2, 3, 2))
let front = ball.intersect(center)!
assert close(front.distance, 2.75) && (front.uv - s.vec2(0.5, 0.5)).length() < 1e-7
assert (front.normal - z).length() < 1e-7
assert close(ball.intersect(ray(y, -y))!.uv.y, 1)
assert close(ball.intersect(ray(-y, y))!.uv.y, 0)
assert ball.intersect(ray(s.vec3(0.49, 0.49, 2), -z)) == none

// Non-axis-aligned input, arbitrary UV range, interpolated normals and
// caller-owned buffers. Subsequent writes cannot invalidate the resource.
let vertices: [f32] = [0, 0, 0, 0, 0, 1, -1, 0, 2, 0, 1, 1, 0, 0, 1, 0, 0, 2, 0, 0, 1, 0, -1, 2]
let indices = [1, 2, 0]
if let { value: g } = scene.triangles(vertices, indices) {
    vertices[0] = 10f
    indices[0] = -1
    assert g.shape == "triangles" && g.lower == zero && g.upper == s.vec3(2, 2, 1)
    let hit = g.intersect(ray(s.vec3(1.5, 1.5, 2.25), s.vec3(-0.5, -0.25, -1)))!
    assert hit.distance == 2 && hit.uv == s.vec2(-0.5, 1)
    assert (hit.normal - s.vec3(1, 2, 1).unit()).length() < 1e-9
    assert g.plane_uv(ray(s.vec3(4, 4, 4), -z))! == s.vec2(3, 4)
} else { assert false }
vertices[0] = 0f
assert scene.triangles([], []) is Err<scene.Error>
assert scene.triangles(vertices[1:], [0, 1, 2]) is Err<scene.Error>
for invalid in [indices, [0, 1], [0, 1, 3], [0, 1, 1]] {
    assert scene.triangles(vertices, invalid) is Err<scene.Error>
}
vertices[7] = math.nan as f32
assert scene.triangles(vertices, [0, 1, 2]) is Err<scene.Error>
vertices[7] = 0f
vertices[5] = 0f
assert scene.triangles(vertices, [0, 1, 2]) is Err<scene.Error>
println("geometry ok")
