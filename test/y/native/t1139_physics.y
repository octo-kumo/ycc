import std.physics;
import std.spatial as s;

let zero = s.vec2(0, 0)
let g = new physics.Grid(s.vec2(-5, -5), s.vec2(5, 5), cell: 0.75)
assert !g.nearest(zero, 2)
let first = g.add(s.vec2(-2, 0))
let second = g.add(s.vec2(2, 0), layer: 2)
assert first == 0 && second == 1
assert g.nearest(zero, 2)! == first && !g.nearest(zero, 1.999)
assert g.nearest(zero, 2, mask: 2)! == second
assert g.nearest(zero, 2, skip: first)! == second
assert g.slide(first, s.vec2(1.9, 0), 1)!.x < 1
assert !g.nearest(s.vec2(-2, 0), 1)
assert g.nearest(s.vec2(1, 0), 0.01)! == first
g.remove(second)
assert !g.nearest(zero, 4, mask: 2)
assert g.slide(first, s.vec2(7, -9), 1)! == s.vec2(5, -5)
assert g.nearest(s.vec2(5, -5), 0)! == first
let other = g.add(s.vec2(12, -5))
assert g.nearest(s.vec2(12, -5), 0)! == other
assert g.slide(first, zero, 1)! == zero
g.clear()
assert !g.nearest(zero, 100)
let a = g.add(zero)
let b = g.add(zero)
assert a == 0 && b == 1
assert g.slide(a, zero, 1)!.y >= 1 && g.position(b) == zero
g.exclude(zero, 2)
assert g.slide(a, zero, 1)!.y >= 2
assert g.slide(b, s.vec2(-1, 0), 1)!.x <= -2
g.exclude(zero, 10)
assert !g.slide(b, zero, 1) && g.position(b).x <= -2
g.clear()
assert g.add(zero) == 0 && g.slide(0, zero, 1)! == zero

// Contact prediction is symmetric, leaves the snapshot unchanged and
// sees bodies whose proposed endpoints cross several bins.
g.clear()
g.add(s.vec2(-4, 0))
g.add(s.vec2(4, 0))
g.add(zero)
g.remove(2)
let targets = [s.vec2(-0.25, 0), s.vec2(0.25, 0), zero]
g.separate(targets, 1)
assert targets[0] == s.vec2(-0.5, 0) && targets[1] == s.vec2(0.5, 0) && targets[2] == zero
assert g.position(0) == s.vec2(-4, 0) && g.position(1) == s.vec2(4, 0)
targets[0] = zero
targets[1] = zero
g.separate(targets, 1, sidestep: 0.5)
assert targets[0] == -targets[1] && (targets[0] - targets[1]).length() >= 1
assert physics.outside(zero, zero, 3) == s.vec2(0, 3)
assert physics.outside(s.vec2(0, -2), zero, 1) == s.vec2(0, -2)
assert physics.outside(s.vec2(1e-200, 0), zero, 2) == s.vec2(2, 0)
assert physics.outside(s.vec2(0, -1e200), zero, 2e200) == s.vec2(0, -2e200)

// A wedged endpoint keeps its previous legal position. Ignoring a layer
// affects contacts, not future targeting of those points.
g.clear()
let start = s.vec2(-4, -4)
g.add(start)
g.add(s.vec2(5, 5), layer: 2)
assert g.slide(0, s.vec2(5, 5), 1)! == start
assert g.slide(0, s.vec2(5, 5), 1, mask: 1)! == s.vec2(5, 5)
assert g.nearest(s.vec2(5, 5), 0, mask: 2)! == 1

// Moving the lower slot to the head of the higher slot's bin breaks
// insertion order. The second body still needs its half of the correction.
g.clear()
let high = 1 << 62
g.add(s.vec2(-4, 0), layer: 2)
g.add(s.vec2(1, 0), layer: high)
assert g.slide(0, s.vec2(1.25, 0), 0)! == s.vec2(1.25, 0)
let pair = [g.position(0), g.position(1)]
g.separate(pair, 1)
assert pair[0] == s.vec2(1.625, 0) && pair[1] == s.vec2(0.625, 0)
assert g.nearest(s.vec2(1.125, 0), 0.125)! == 0
assert g.nearest(s.vec2(1.125, 0), 0.125, mask: high)! == 1
g.clear()
assert g.add(zero) == 0 && !g.nearest(zero, 5, mask: high)

// Both keys and slots can exceed 16 bits. Probe an exact tie between
// outliers in opposite edge bins, then move one across the full width.
let wide = new physics.Grid(s.vec2(-256, -128), s.vec2(256, 128))
for i in 0..65536 { wide.add(zero) }
let east = wide.add(s.vec2(258, 130), layer: high)
let west = wide.add(s.vec2(-258, 130), layer: high)
assert east == 65536 && west == 65537
assert wide.nearest(s.vec2(0, 130), 258, mask: high)! == east
assert wide.nearest(s.vec2(0, 130), 258, mask: high, skip: east)! == west
assert wide.slide(east, s.vec2(-256, 128), 0)! == s.vec2(-256, 128)
assert !wide.nearest(s.vec2(258, 130), 1)
wide.clear()
assert wide.add(zero) == 0 && !wide.nearest(s.vec2(-256, 128), 4)

// Check filtered queries against a linear reference, including non-head
// removal, repeated relocations, ties, outliers and a smaller second batch.
def compare(n: long) -> void {
    g.clear()
    let points: [s.Vec2] = []
    let layers: [long] = []
    for i in 0..n {
        let p = s.vec2((i % 31 - 15) as float / 3, (i % 23 - 11) as float / 2)
        let layer = (i % 7) + 1
        assert g.add(p, layer) == i
        points += p
        layers += layer
    }
    for i in 0..n {
        if i % 3 == 0 {
            g.remove(i)
            layers[i] = 0
        } else if i % 3 == 1 {
            let p = s.vec2((i % 13 - 6) as float / 2, (i % 17 - 8) as float / 2)
            assert g.slide(i, p, 0)! == p
            points[i] = p
        }
    }
    for k in 0..257 {
        let p = s.vec2((k % 37 - 18) as float / 3, (k % 29 - 14) as float / 3)
        let mask = k % 8
        let radius = (k % 13) as float * 0.25
        let best = radius * radius
        let expected = -1
        for i in 0..n {
            if !(layers[i] & mask) || i == k { continue }
            let delta = points[i] - p
            let d = delta.dot(delta)
            if d < best || (d == best && expected == -1) {
                best = d
                expected = i
            }
        }
        assert (g.nearest(p, radius, mask, skip: k) ?? -1) == expected
    }
}
compare(2048)
compare(11)
compare(0)
println("physics ok")
