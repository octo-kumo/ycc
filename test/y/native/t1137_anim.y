import std.anim;
import std.math;

def near(x: float, y: float) -> bool { abs(x - y) < 1e-9 }

for curve in anim.Ease.cases {
    assert anim.ease(-1, curve) == 0 && anim.ease(2, curve) == 1
    let last = 0.0
    for i in 0..101 {
        let w = anim.ease((i as float) / 100.0, curve)
        assert w >= last && w <= 1
        last = w
    }
}
assert anim.ease(0.25) == 0.15625 && anim.ease(0.25, anim.Ease.Linear) == 0.25
assert anim.ease(0.5, anim.Ease.InQuad) == 0.25 && anim.ease(0.5, anim.Ease.OutQuad) == 0.75
assert anim.ease(0.5, anim.Ease.OutCubic) == 0.875
assert anim.ease(0.25, anim.Ease.InOutCubic) == 0.0625 && anim.ease(0.75, anim.Ease.InOutCubic) == 0.9375

let zoom = new anim.Channel(2)
assert !zoom.active && !zoom.take_completed() && zoom.step(30000) == 2
zoom.follow(6, 100000, anim.Ease.Linear)
for i in 1..5 {
    zoom.follow(6, 100000, anim.Ease.Linear)
    assert zoom.step(25000) == 2.0 + i as float
}
zoom.follow(6, 100000)
assert !zoom.active && zoom.take_completed() && !zoom.take_completed()
zoom.tween(10, 100000)
assert zoom.step(50000) == 8
zoom.tween(10, 100000)
assert zoom.step(50000) == 9
zoom.follow(1, 100000)
assert zoom.step(0) == 9 && zoom.step(50000) == 5 && !zoom.take_completed()
zoom.cancel()
zoom.finish()
assert !zoom.active && zoom.step(math.LONG_MAX) == 5 && !zoom.take_completed()
zoom.tween(2, 0)
assert zoom.value == 2 && !zoom.active && zoom.take_completed()
zoom.tween(3, 0)
zoom.tween(4, 100000)
assert !zoom.take_completed() && zoom.step(math.LONG_MAX) == 4 && zoom.take_completed()

let blink = new anim.Timeline(1).hold(800).then(0, 80).then(1, 120)
assert blink.duration_us == 1000 && blink.sample(-20) == 1 && blink.sample(800) == 1
assert blink.sample(840) == 0.5 && blink.sample(880) == 0 && blink.sample(940) == 0.5
assert blink.sample(1880) == 1 && blink.sample(1880, loop: true) == 0
let a = new anim.Channel()
let b = new anim.Channel()
a.play(blink, loop: true)
b.play(blink)
assert a.value == 1 && b.step(880) == 0 && a.step(2840) == 0.5
b.paused = true
assert b.step(50000) == 0 && a.step(160) == 1 && !a.take_completed()
blink.then(2, 200, anim.Ease.Linear)
assert blink.sample(1100) == 1.5 && blink.sample(1200, loop: true) == 1
b.paused = false
assert b.step(500) == 1 && b.take_completed() && !b.active
assert a.step(880) == 0 && a.active
a.reduced_motion = true
assert a.value == 1 && !a.active && a.take_completed()
a.paused = true
a.play(blink, loop: true)
assert a.value == 2 && a.take_completed()
a.spring(3)
assert a.value == 3 && a.take_completed()
a.follow(5, 1000)
assert a.value == 5 && a.take_completed()
a.reduced_motion = false
a.paused = false
let empty = new anim.Timeline(7)
a.play(empty, loop: true)
assert empty.sample(100, loop: true) == 7 && a.value == 7 && a.take_completed()
a.play(new anim.Timeline(0).then(1, math.LONG_MAX, anim.Ease.Linear), loop: true)
let half = math.LONG_MAX / 2
assert near(a.step(half), 0.5) && near(a.step(math.LONG_MAX), 0.5)
a.finish()
assert a.value == 1 && a.take_completed()

// One exact step and many small steps give the same displacement and speed.
for damping in [0.3, 0.999999999, 1.0] {
    let x = new anim.Channel()
    let y = new anim.Channel()
    x.spring(1, hz: 2, damping: damping)
    y.spring(1, hz: 2, damping: damping)
    x.step(250000)
    for i in 0..25 { y.step(10000) }
    assert near(x.value, y.value) && near(x.velocity, y.velocity)
    if damping == 1 { assert near(x.value, 1 - (1 + math.pi) * math.exp(-math.pi)) }
    if damping == 0.3 { assert x.value > 1 }
    let speed = x.velocity
    x.spring(-1)
    assert x.velocity == speed && speed != 0 && x.step(0) == x.value
    assert x.step(math.LONG_MAX) == -1 && x.velocity == 0 && x.take_completed()
}
let jump = new anim.Channel()
jump.spring(0, velocity: 8.0)
assert jump.step(10000) > 0 && jump.active
jump.cancel()
assert jump.velocity == 0 && !jump.take_completed()
jump.spring(0)
for i in 0..120 { jump.step(16000) }
assert jump.value == 0 && !jump.active && jump.take_completed()

// Shared curves and per-frame targeting need no per-frame allocations.
a.play(blink, loop: true)
let start = heap_used()
for i in 0..500 {
    zoom.follow(7, 100000)
    jump.spring(2)
    assert a.step(10) == blink.sample((i + 1) * 10, loop: true)
    zoom.step(10)
    jump.step(10)
}
assert heap_used() == start
println("animation ok")
