# std.viewport — Put a camera in a UI

A `Stage` connects [window events](std-window.md), [UI surfaces](std-ui.md) and [camera views](std-scene.md). `stage.viewport` puts a camera in a layout. `stage.panel` goes the other way: it displays a working UI on a mesh.

For a quick look on an X11 desktop, add a camera to your world and call `try viewport.preview(camera)` from a function returning `Result<void, viewport.Error>`. It opens a 960 by 600 window, fits the active meshes once, enables drag and wheel orbit controls and runs the managed loop. Pass `title`, `width` and `height` to customize the window. The camera stays in your world at its new pose. For a toolbar, custom input or simulation, build a stage instead.

## Click a button through a camera

Make a 160 by 80 button cover a two-by-one plane. Aim the camera straight at its center. Instead of calling the button by name, send a press and release to the **window** at the center of its drawable. This exercises the layout, camera, mesh coordinates and widget together.

```y,check
import std.viewport;
import std.scene;
import std.ui;
import std.window;

def click() -> Result<void, viewport.Error> {
    let count = 0
    let controls = ui.surface(() => {
        if ui.button("Add").w(160).h(80).clicked() { count++ }
    }, 160, 80, pad: 0)
    defer controls.close()
    let stage = try viewport.headless(400, 300)
    defer stage.close()
    let world = new scene.World()
    let screen = world.mesh(scene.plane(2, 1))
    let camera = world.add(new scene.Camera())
    camera.position.z = 3
    try stage.panel(screen, controls)
    stage.layout(() => { stage.viewport(camera, key: 7) })
    assert try stage.step()
    for down in [1, 0] {
        assert stage.window.send(window.BUTTON, 200, 150, window.LEFT, down)
    }
    let _ = try stage.step(16000)
    assert count == 1 && stage.focus() == some(controls)
}
if let { error: e } = click() { eprintln(e.message); exit(1) }
```

`headless` simulates the window, **not** the graphics device. This still needs a working [gfx device](std-gfx.md) on Linux x86-64. `step` processes queued events without waiting, advances UI clocks by the supplied microseconds and returns whether it produced new output. `stage.output` is borrowed. Use `try stage.output.capture()` only when you need CPU pixels.

Try changing the press and release to `(5, 5)`. The camera now misses the panel, so expect zero clicks. An overlaid control or a nearer blocking mesh can also intercept input. A drag follows its captured path even after the pointer leaves the mesh. Keyboard input goes to the focused surface.

## Open an interactive version

On an X11 desktop, replace `viewport.headless(400, 300)` with `viewport.open("Panel", 400, 300)`. Keep the layout and replace the two steps, simulated input and assertion with `try viewport.run()`. The managed loop drives every registered stage. Do not start a second `ui.frame()` loop. For background drag and wheel control, call `stage.orbit(camera, screen.node.world_position)` before running.

Use `stage.redraw()` to wake the loop after an external change. If the change affects a panel's description, call `controls.redraw()` too. A stage made by `open` or `headless` owns its device and window. `viewport.attach(w, device)` borrows both; close the stage first.

## Choose a graphics device

`open`, `headless` and `preview` accept `backend: "auto"` (default), `"gles"` or `"vulkan"`. Auto honors `GFX_BACKEND`; otherwise it prefers accelerated EGL/GLES 3, trying Vulkan before settling for software GLES. Vulkan requires a suitable driver and `libshaderc_shared.so.1`. Use `backend: "vulkan", adapter: 0` to request Vulkan loader index 0 without fallback. Check `stage.device.backend` and `stage.device.driver` for the actual choice.

For opt-in timing, pass `profile: p` to `open`, `headless` or `preview` with a [representative workload](std-gfx.md#compare-devices-with-a-workload). A native window requires a presentation surface for each candidate. The callback draws offscreen before the stage is created. `attach` uses your existing device without selecting another.

The same program runs in a page with `--target=web`, on [WebGL 2](std-gfx.md#choose-a-device). Drawing there is asynchronous, so automatic resolution also watches how long the GPU takes to finish a frame.

Both backends use the same [UI compositor](std-ui.md). Stages attached to one device share it. The compositor batches UI quads and samples live camera and panel textures on the device; it doesn't capture the scene or upload a full UI image each frame. Use `ui.texture` for other GPU images, not raw GLES names. Targets and input textures must belong to the stage's device.

## Pick under the pointer

`stage.on_event` observes raw events before normal routing; it doesn't consume them. For a game that handles its own pointer input, set `forward: false` on the viewport to skip automatic panel and orbit handling. Convert the drawable pixel to a texture location **before** picking. This matters when the window is scaled or the camera occupies only part of it.

```y,check
import std.viewport;
import std.window;
import std.scene;

def select() -> Result<void, viewport.Error> {
    let stage = try viewport.headless(320, 200, scale: 128)
    defer stage.close()
    let world = new scene.World()
    let cube = world.mesh(scene.box())
    let camera = world.add(new scene.Camera())
    let center = try camera.fit(aspect: 1.6)
    assert center == cube.node.world_position
    stage.layout(() => { stage.viewport(camera, forward: false) })
    stage.on_event(e => {
        if e.kind == window.BUTTON && e.c == window.LEFT && e.d != 0 {
            if let some(p) = stage.viewport_point(e.a, e.b) {
                let t = stage.view()!.texture
                if let some(hit) = camera.pick(p.x, p.y, t.w, t.h) {
                    hit.mesh.tint = 0xff44bb88
                }
            }
        }
    })
    assert stage.window.send(window.BUTTON, 320, 200, window.LEFT, 1)
    assert try stage.step()
    assert cube.tint == 0xff44bb88
}
if let { error: e } = select() { eprintln(e.message); exit(1) }
```

`stage.viewport_point(x, y, key)` uses the last outer layout and returns `none` outside the slot, behind a UI control or before layout. Use the same key in `stage.view(key)`; both default to 1. For automatic orbit instead, restore forwarding and call `stage.orbit(camera, center)` with the target returned by `fit`. A panel under the pointer takes priority over orbit. `stage.captured()` reports whether the pointer is reserved for a gesture.

Register `stage.on_key(e => { ... })` to reserve a key for the application. It sees virtual key **edges** after `on_event`. Return `true` to prevent a focused widget from also acting on this edge, `false` to forward it as usual. For example, when Space pauses a game, it shouldn't buy a second building by activating the last focused button. Check `e.b != 0 && e.d == 0` for the initial press. Check `stage.focus()` and the surface's `typing_text()` to leave shortcuts to a text field. Text commits are separate events.

## Update before drawing

`stage.animate(us => { ... }, fps: 60)` registers one callback per active turn, after events and before composition. It gets elapsed **microseconds**, not a frame number. With manual `step`, you supply that time; the default is zero. Suspended stages skip updates. The rate (1–1000) schedules idle wakeups, not a guaranteed frame rate. Input can wake the loop sooner. `stage.stop_animation()` returns to drawing on demand without stopping UI timers.

Use [std.game](std-game.md) to turn this elapsed time into fixed simulation steps. Do not update the simulation in a layout callback or call `stage.step()` recursively.

## Keep the HUD sharp under load

Windowed stages start with `stage.resolution(scale: 1.0, adaptive: true, minimum: 0.60)`. During animation the `fps` argument to `stage.animate` sets the time budget. When rendering consistently exceeds it, the stage first lowers the resolution of its **outer camera slots**, not lighting, shadows or simulation frequency. The compositor samples those views with bilinear filtering at their original layout rectangles. `stage.output` and the outer UI stay at drawable resolution. There is no temporal reconstruction.

- `scale` sets the starting and maximum **linear** fraction. `minimum` sets the floor, capped at `scale`. Both must be in (0, 1]. A scale of 0.75 renders a 1280 by 800 slot at 960 by 600.
- Use `stage.resolution(adaptive: false)` for fixed native rendering or `stage.resolution(scale: 0.75, adaptive: false)` to lock a lower resolution. Call `stage.resolution()` to re-enable the defaults. Headless stages start fixed at native resolution, even with animation. `stop_animation()` returns to the configured maximum on the next layout.
- `stage.adaptive()` reports the policy; `stage.render_scale()` reports the scale before rounding to whole pixels. For picking, always pair `viewport_point` with the **current** view texture dimensions. Don't multiply by the scale again. A feed keeps its caller-chosen size. A panel follows its own projected-size policy; the outer scale isn't applied again inside it.
- `stage.render_us()` reports wall microseconds spent painting views and compositing the last turn, or zero without a new outer camera frame. This excludes input, simulation, layout, presentation and sleeps. It measures CPU work and any queue waits during rendering, **not** GPU timestamps. Asynchronous work or stalls inside presentation may not show up.

The controller skips startup and resize warmup, ignores cached-only turns and trims timing extremes. It tries a ten-percentage-point cut above 110% of budget. If the cut leaves rendering slow without a meaningful speedup, it undoes the cut and avoids retrying at the same load. Recovery takes sustained headroom below 75% of budget and adds only five points at a time.

## Share a view deliberately

- Call `stage.viewport` inside the layout or a panel description. Give each viewport a stable, unique key **within that surface**. Omitted dimensions grow to fill available space. `stage.view(7)` borrows the outer view after layout; removing the key retires the implicit view.
- `stage.feed(view)` displays an existing, caller-sized view on the same device. Unlike `viewport`, a feed forwards input only with `forward: true`.
- Bind panels between frames. A panel surface belongs to one stage at a time. Two meshes displaying it share pixels and widget state. By default the texture resolution adapts to the projected size while the logical layout stays fixed. `stage.unpanel(screen)` detaches the UI without closing it.
- A panel can itself contain a viewport. `stage.depth` bounds nesting (default 8, maximum 32). Input stops at a repeated surface. Rendering a cycle uses the previous completed texture, initially transparent, instead of drawing recursively forever.

## Explore a larger scene

In [Evening study](../../examples/scene/main.y), the stage surrounds a camera with a toolbar and a status line. Follow the monitor into [the room description](../../examples/scene/studio.y) to see how its slider changes a point light. Stand the book in front of the monitor and try clicking through it.
