// Plain values are copied at each boundary, including nested fields.
type Point = value { x: f32, y: f32 }
type Vertex = value { point: Point, visible: bool, depth: f32, id: long }
type Ref = { point: Point }
type Packed = packed { x: f32, y: f32, z: f32 }

def point(x: f32, y: f32) -> Point { { x: x, y: y } }
def shift(p: Point) -> Point {
    p.x += 4
    p
}
def vertex(p: Point, id: long) -> Vertex {
    { point: p, visible: true, depth: 0.5, id: id }
}
def copy<T>(p: T) -> T { p }

let a: Point = { x: 1, y: 2 }
let b = a
b.x += 4
assert a.x == 1 && b.x == 5
assert shift(a) == b && a != b && copy(a) == a
let v = vertex(a, 10)
let w = v
w.point = b
w.id++
assert v == vertex(a, 10) && w == vertex(b, 11)
assert v as str == "{point: {x: 1.000000, y: 2.000000}, visible: true, depth: 0.500000, id: 10}"
assert f"{w.point}" == "{x: 5.000000, y: 2.000000}"
println(v)
let r: Ref = { point: a }
let alias = r
alias.point.y = 7
assert r.point.y == 7 && a.y == 2
let captured = r.point
alias.point = b
assert captured.y == 7 && r.point == b
assert sizeof(Point) == 8 && sizeof(Vertex) == 24 && sizeof(Packed) == 12
assert offsetof(Vertex, point) == 0 && offsetof(Vertex, visible) == 8
assert offsetof(Vertex, depth) == 12 && offsetof(Vertex, id) == 16

let points = [a, b]
let same = points
let element = points[0]
points[0].x = 9
assert same[0].x == 9 && element.x == 1 && a.x == 1
points[0] = b
points[1] = a
assert points == [b, a]
let vertices = [v, w]
let calls = 0
def index() -> long { calls++; 1 }
vertices[index()].point.x += 5
assert calls == 1 && vertices[1].point.x == 10 && w.point.x == 5
vertices[0].point = b
assert vertices[0].point == b && v.point == a
for i in 0..100 {
    points += point(i as f32, 0)
    vertices += vertex(points[i + 2], i)
}
for p in points { p.x = -1 }
assert points[91].x == 89 && vertices[91] == vertex(points[91], 89)
let matrix = [points, [b, a]]
matrix[1][0].y += 2
assert matrix[1][0].y == 4 && b.y == 2
assert point(-0.0f, 0) == point(0, 0)
let nan = point(0.0f / 0.0f, 0)
assert nan != nan
println("value records ok")
