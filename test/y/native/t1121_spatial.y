import std.spatial as s;
import std.math;

def near(x: float, y: float) -> bool { abs(x - y) < 1e-9 }
def same(a: s.Vec3, b: s.Vec3) -> bool { (a - b).length() < 1e-9 }

let x = s.vec3(1, 0, 0)
let y = s.vec3(0, 1, 0)
let z = s.vec3(0, 0, 1)
let zero = s.vec3(0, 0, 0)
let one = x + y + z
assert x.cross(y) == z && x.dot(y) == 0
assert s.vec2(3, 4).length() == 5
assert s.vec4(3, 0, 0, 4).length() == 5
assert zero.unit() == zero && near((one * 1e-200).unit().length(), 1)
assert near((one * 1e200).unit().length(), 1)
assert s.deg(90) == s.rad(math.pi / 2)
let q = s.axis_angle(y * 5, s.deg(90))
assert same(q.rotate(-z), -x) && same(q.inverse().rotate(-x), -z)
assert s.look(y) == none && s.look(zero) == none
assert same(s.look(x)!.rotate(-z), x)
assert same(s.look(-z, x)!.rotate(y), x)
for i in -12..13 {
    let t = i as float
    let r = s.euler(t * 0.3, s.deg(15 * t), t * -0.19)
    let angles = r.to_euler()
    let again = s.euler(angles.x, angles.y, angles.z)
    assert same(again.rotate(x), r.rotate(x)) && same(again.rotate(y), r.rotate(y))
}
let p = s.vec3(3, 4, 5)
let m = s.trs(p, q, s.vec3(-2, 3, 4))
assert same(m.point(z), s.vec3(7, 4, 5)) && same(m.direction(z), x * 4)
assert same(m.inverse()!.point(m.point(one)), one)
let parts = m.decompose()!
let rebuilt = s.trs(parts.position, parts.orientation, parts.scale)
assert same(m.point(one), rebuilt.point(one))
let parent = s.trs(p, s.identity_quat(), s.vec3(2, 1, 1))
let child = s.trs(x, s.axis_angle(y, s.deg(45)), one)
let shear = parent * child
assert same(shear.point(x), parent.point(child.point(x)))
assert same(shear.inverse()!.point(shear.point(p)), p) && shear.decompose() == none
let singular = s.trs(p, q, y)
assert singular.inverse() == none && singular.decompose() == none
let proj = s.perspective(s.deg(90), 2, 0.1, 100)!
let front = proj * s.vec4(0.2, 0, -0.1, 1)
let far = proj * s.vec4(0, 0, -100, 1)
assert near(front.x / front.w, 1) && near(front.z / front.w, -1) && near(far.z / far.w, 1)
assert proj.inverse() == none && s.perspective(0, 1, 1, 2) == none
assert s.perspective(1, 1, 2, 1) == none && s.ortho(0, 0, 0, 1, 0, 1) == none
assert same(s.ortho(-2, 2, -1, 1, 1, 3)!.point(s.vec3(-2, -1, -1)), -one)
let origin = s.vec3(1e9, -1e9, 0)
let world = s.trs(origin + x * 0.25, q, one)
let upload = world.relative(origin).to_f32()
assert upload[12] == 0.25f && upload[15] == 1 && world.c3.x > 1e9
let start = heap_used()
let result = s.identity()
for i in 0..500 { result = result * m.relative(p); result = s.identity() * result.relative(zero) }
assert heap_used() == start
println("spatial ok")
