# std.anim — Animate a value

A `Channel` holds one number and the motion that drives it. Give `step` elapsed **microseconds**; it returns the new `value`. Nothing reads the wall clock, draws a frame or keeps a reference to a camera or widget.

## Move a camera and fade a panel

Start a `tween` once, for example when a player selects a destination. Use `follow` for a description that can repeat every frame. The panel below reaches full opacity even though it gets the same request twice.

```y,runnable
import std.anim;
import std.spatial;

let start = spatial.vec3(2, 4, 8)
let end = spatial.vec3(6, 4, 2)
let travel = new anim.Channel()
travel.tween(1, 400000)
let opacity = new anim.Channel()
for frame in 0..2 {
    opacity.follow(1, 200000)
    opacity.step(100000)
    travel.step(100000)
}
let position = start + (end - start) * travel.value
assert position == spatial.vec3(4, 4, 5)
assert opacity.value == 1 && opacity.take_completed()
opacity.follow(0, 200000, anim.Ease.OutQuad)
assert opacity.step(100000) == 0.25
```

- `new anim.Channel(initial = 0.0)` starts idle. `tween(target, duration_us, curve)` always replaces the current motion from its current value, even for the same target. Zero duration finishes immediately. `follow` ignores a repeated tween destination or the current idle value. Use `tween` to change the timing for the same destination.
- The default `anim.Ease.Smooth` starts and ends at rest. Other curves are `Linear`, `InQuad`, `OutQuad`, `OutCubic` and `InOutCubic`. Already have a progress fraction? `anim.ease(t, curve)` clamps it to 0–1 and applies the curve without a channel.
- Call `step` once per update, not once per view or layout pass. For presentation, pass the elapsed time from [stage.animate](std-viewport.md). For simulation, advance from a [game tick](std-game.md) instead. `paused = true` ignores elapsed time without building up a backlog. `reduced_motion = true` finishes current and new motions immediately, even while paused. Set this on UI channels without changing gameplay time.

## Sequence a blink or stagger a swimming stroke

Share a `Timeline` between characters. Give each its own playback, or sample a shared clock at different offsets.

```y,runnable
import std.anim;

let blink = new anim.Timeline(1).hold(2000000).then(0, 50000).then(1, 90000)
let eyes = new anim.Channel()
eyes.play(blink, loop: true)
assert eyes.step(2050000) == 0
assert eyes.step(90000) == 1 && eyes.active

let stroke = new anim.Timeline(0).then(1, 200000, anim.Ease.OutCubic).then(0, 600000)
let time = 900000
let left = stroke.sample(time, loop: true)
let right = stroke.sample(time + stroke.duration_us / 2, loop: true)
assert left == 0.875 && right == 0.5
```

`then(target, duration_us, curve)` and `hold(duration_us)` append to the same timeline. Each duration must be positive and their sum must fit a `long`. `sample` clamps to the endpoints unless looping, when the exact end wraps to the start. Negative times give the initial value. `play` starts at the initial value and uses only the segments already present. An empty timeline finishes immediately, even when asked to loop.

## Bounce and redirect

`spring` keeps the current spring velocity when you change the destination. Supply a velocity in units per second to start a bounce at the resting position.

```y,runnable
import std.anim;

let height = new anim.Channel()
height.spring(0, hz: 3, damping: 0.35, velocity: 8.0)
assert height.step(30000) > 0
let speed = height.velocity
height.spring(1, damping: 1.0)
assert height.velocity == speed
assert height.step(2000000) == 1 && height.take_completed()
assert !height.take_completed()
```

The defaults are `hz: 4.0` and `damping: 0.65`. Choose 0.001–1000 Hz and a damping ratio above 0 and at most 1. Lower damping gives more bounce; 1 is critical damping. Each step solves for the elapsed interval without subdividing it into frames. The spring snaps to rest when the length of the pair `(displacement, velocity / (2π × hz))` falls to 0.00001 or less.

## Decide who writes the property

One channel runs one motion. To ignore competing requests, check `!channel.active` first. To queue known transitions, build a timeline. To add a bounce to a camera path or blend two motions, combine their values before assigning the property. Cancel or drop the channel when its owner goes away.

`cancel()` stops at the current value without completing. `finish()` jumps to the destination, including the last value of a loop. `take_completed()` returns true once after a motion finishes, not after each loop. Starting another motion clears any unread completion; a repeated `follow` that changes nothing leaves it intact.
