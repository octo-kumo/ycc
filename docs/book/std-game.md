# std.game — Run fixed simulation steps

A frame can arrive early or late. A simulation tick always represents the same amount of game time. Give a `Clock` the elapsed **microseconds** once per frame, and let it decide how many times to call your update. It does not read the system clock or draw anything.

## Catch up after a slow frame

At 20 Hz a tick takes 50,000 microseconds. This clock can do at most two ticks per call. A delay of 175,000 microseconds earns three ticks and a half.

```y,runnable
import std.game;

let clock = new game.Clock(20, max_steps: 2)
let distance = 0
def tick() -> void { distance += 5; }
assert clock.advance(175000, tick) == 2
assert distance == 10 && clock.pending == 1 && clock.alpha == 1
assert clock.advance(0, tick) == 1
assert distance == 15 && clock.pending == 0 && clock.alpha == 0.5
clock.paused = true
assert clock.advance(1000000, tick) == 0
clock.step(tick)
assert distance == 20 && clock.ticks == 4
```

- `advance` returns the number of callbacks it ran. `ticks` counts completed callbacks. Don't reenter the clock or pass negative time. `new game.Clock()` defaults to 60 Hz and eight steps per call. Choose 1–4096 Hz and a positive step budget.
- Overdue whole ticks stay in `pending`. Use `discard_backlog()` only if you want to drop time: it returns the number dropped and keeps the fractional phase. For smooth drawing, save the previous state before each tick and interpolate toward the current state by `alpha`. While behind, `alpha` is 1, so draw the latest completed state.
- Set `speed` to a multiplier from 0.001 to 128, rounded to thousandths. This changes how quickly new time accumulates, not the duration of a tick in game time. `paused` freezes accumulation and catch-up, even when set inside a callback. `step` always runs one extra tick without consuming accumulated time.

## Drive one simulation from a stage

A [viewport](std-viewport.md) can lay out controls more than once and render several views. Put the clock in `stage.animate`, not in the layout. This offscreen turn needs a working [graphics device](std-gfx.md).

```y,check
import std.game;
import std.scene;
import std.viewport;

def turn() -> Result<void, viewport.Error> {
    let stage = try viewport.headless(320, 200)
    defer stage.close()
    let world = new scene.World()
    let cube = world.mesh(scene.box())
    let camera = world.add(new scene.Camera())
    camera.position.z = 3
    let clock = new game.Clock(20)
    stage.layout(() => { stage.viewport(camera) })
    stage.animate(us => {
        clock.advance(us, () => {
            cube.node.rotate_y(0.05)
            world.time += 0.05
        })
    })
    assert try stage.step(125000)
    assert clock.ticks == 2 && clock.alpha == 0.5
}
if let { error: e } = turn() { eprintln(e.message); exit(1) }
```

`world.time` is in seconds. Advancing it here keeps material effects and wind on simulation time. If several stages share this world, choose one to advance it. A second camera should not make the cube spin twice as fast.
