# Windows, UI and input

[Design index](README.md) · Proposed contracts and syntax, not current APIs.

The two directions are equally important. A viewport is a normal UI element with layout, clipping and focus. A physical UI is a real surface in the world, with a material, depth, perspective and interactive content. Projecting a screen-space rectangle over a mesh does not satisfy the second contract.

## Hosting and scheduling

### D40. Standalone windows

Extract `std.window` from the single-window assumptions in [UI platform code](../../src/y/std/ui/ui_sys.y) and [event handling](../../src/y/std/ui/ui_event.y). A window owns its native surface identity, size, scale, focus, cursor, platform events, text input and lifecycle. `std.gfx` owns the compatible presentation resources. `std.ui` can still choose software. A window is useful without either a UI or a scene, and offscreen rendering does not require a fake visible window.

### D41. Multiple windows from the start

Offer a single-window shorthand over the same machinery as multiple windows. Route events by window identity. Track independent logical and drawable sizes, DPI, focus, fullscreen state, pacing, suspension and close requests. Share a compatible device and assets, not a swapchain, widget table or camera history. Closing a preview must not exit an editor or close a world it merely displays. Test two windows with different scales viewing one world and close either first.

### D42. The standard library drives the loop unless asked not to

Provide simple `ui.run`, `camera.run` and `game.run` entry points backed by one scheduler, `window.run` for multiple registered hosts and a manual `while window.frame()` alternative. Preserve existing `ui.frame()` and `App.run()` callers. Never nest competing event pumps. On callback-driven platforms return control to the host between frames.

A proposed scheduling turn:

1. Drain events, due timers and asynchronous completions. Route input using a coherent presented view and layout.
2. Run due [simulation ticks](simulation.md) and at most one application update for this turn. A static viewer may have no ticks.
3. Resolve dirty UI state and layout, collect visible and offscreen dependencies, and take a consistent render snapshot. Additional UI description passes do not redeliver actions.
4. Render only due producers and consumers, then present each ready window independently. Retire completed resources.
5. Wait until a deadline, input, invalidation or completion when there is nothing to draw. A minimized or occluded window alone does not force continuous rendering. Timed game, audio or streaming work may still be due.

[Today's immediate UI](../../src/y/std/ui/ui.y) can describe a window more than once after an event. Never put a simulation step, resource creation per pass or level-triggered gameplay action in that description. Explicit redraw, signal writes, camera motion, streaming, UI animation and unfinished GI can all wake an otherwise idle view.

## Composition

Proposed shape, with a `camera` and a placed `lamp` in `world`:

```text
let level = 60
let note = ""
def controls() -> void {
    if ui.button("Power").clicked() { lamp.enabled = !lamp.enabled }
    let next_level = ui.slider(level, 0, 100)
    if next_level != level {
        level = next_level
        lamp.intensity = level
    }
    note = ui.input(note, "Label")
}
lamp.intensity = level
let screen = ui.surface(controls, width: 640, height: 360)
let monitor = world.add(scene.panel(screen))
try ui.run(() => { ui.viewport(camera, key: "room"); })
```

The UI context, panel and camera outlive individual descriptions. Assigning an unchanged effective value should not keep the renderer awake. The sketch uses a bridge that consumes generic surface/view interfaces; neither module needs to import the other's implementation.

### D19. Arbitrary composition, bounded execution

Treat views, UI surfaces, mirrors and camera feeds as producers. A consumer depends on the resources it samples. Resolve dirty producers first and reuse completed textures for unchanged producers. Visibility includes indirect consumers: a hidden emissive monitor can still light a nearby wall. Rendering the same producer twice is not how to implement sharing.

For example, the main view sees a monitor whose UI includes a feed of the main view. Break the cycle at a deterministic feedback edge by sampling the **previous completed** texture, never a texture currently being written. Use a defined fallback on the first frame. Bound recursion, work and refresh rate; expose controls and diagnostics. Feedback alone must not make a static scene redraw forever. This is bounded image feedback, not unbounded physical mirror simulation.

### D21. Any UV-mapped geometry can host UI

Flat and curved panels are conveniences. Allow a surface in a chosen material slot and UV channel on imported, skinned, morphed, displaced or procedurally changing meshes. Mapping must agree with rendering: face policy, primitive, UV seams, material transforms, wrap/clamp, crop, aspect fit, alpha cutouts and Y origin. A repeated UV island can show the same logical control several times. A missing UV channel is a diagnostic, not an arbitrary screen-space hit box.

### D23. Three different kinds of sharing

| Construction | Shared | Independent |
|---|---|---|
| Instantiate a UI function twice | Code | UI contexts, widget state, scroll, focus and layout; model state if created per instance |
| Place the same `Surface` twice | One UI context, rendered texture and widget state | World transforms and hit paths |
| Create two surfaces over one model | Application data, e.g. a volume signal | Layouts, focus, scrolling and carets |

Move per-context state out of process globals, including identity tables, input queues, focus, animation clocks, layout trees and paint lists. Scope the active context while describing it and restore it on exit. Fonts and immutable GPU assets may be shared safely. Existing immediate-mode calls still address the current context. Do not use a CPU `ui.bitmap` copy as the shared texture interface.

### D24. Adaptive rasterization, stable logical layout

A surface designed for 640 × 360 logical units remains that size to its widgets. Choose texture resolution from projected coverage and output scale, with configured bounds, discrete steps and hysteresis. A shared surface serves the highest useful demand among its consumers within budget. Reallocate raster storage without resetting focus, scroll or composition. Offscreen textures can be evicted without destroying state. Resuming a surface or changing its DPI must not send a second click or move the caret.

### D69. Appearance is separate from interaction

Physical screens default to emissive. Support a printed, surface-lit material and a readability-oriented treatment that still respects world occlusion. A HUD is composited in display space and does not light the scene. Preserve [packed ARGB](../../src/y/std/color.y) at UI boundaries. Specify color space and alpha convention on each texture; decode color once to linear values, scale emissive radiance in HDR, composite with consistent alpha and encode once for display. Avoid double tone mapping a viewport embedded in the UI or applying screen bloom to the HUD. Test translucent glyph edges and gray swatches as well as solid colors.

## Input

### D64. Raw events and typed actions

`std.input` exposes window/device events and snapshots, plus typed, rebindable actions for buttons, axes and vectors. Support keyboard, pointer, scroll, touch, gamepads and custom sources. A controller can bind “look” without owning the mouse. Text input and IME composition are not reconstructed from key codes. Fixed ticks need explicit sampling of held state and one-time consumption of edge events.

### D65. Focus, capture and selective propagation

Give modals, focused controls and active captures priority over lower layers. Propagate only unconsumed actions to viewport navigation and gameplay. Typing `W` in an in-world text box must not move the player; an unrelated action may still pass. Track capture per pointer through the whole nested path. A dragged slider continues to receive moves outside its rectangle without a fresh pick selecting another widget. Release or cancel on pointer-up, focus loss, destroyed targets or invalid paths. Clear held actions on blur. Transform IME caret positions back to window coordinates where supported.

### D66. Four ways to start a physical interaction

Support a direct pointer, a center-screen crosshair, explicit engagement with a surface, and application-provided rays such as a hand controller. All use the same hit semantics. Allow distance limits and interaction filters. Engagement can lock navigation or remap controls until exited; simply showing a surface does not imply focus.

### D22. Blocking is not a physics flag

Resolve a per-surface default with a per-object override. Visual transparency, collision, pointer blocking and widget acceptance are separate decisions.

| Surface | Proposed pointer default |
|---|---|
| Opaque geometry, physical monitor casing or solid glass | Block farther hits, even if there is no handler. On a screen, try its UI first. |
| Cutout surface | Discard covered-out texels consistently with the visible mask; solid texels block. |
| Floating widget surface | Handle actual widgets; pass through empty space. |
| Hidden decoration | Ignore unless explicitly made an interaction proxy. |

Provide explicit block, pass-through and disabled interaction policies. Disabling a button must not let the user click through a solid wall. Conversely, a transparent decorative mesh should be able to opt out without removing a collider.

### D20. Recursive forwarding is deliberate

Start at the frontmost accepting UI path. A viewport maps its unclipped content rectangle into a ray for its view. Intersect the visible geometry front to back, respecting blockers. Convert the selected hit to material UV, then logical UI coordinates. If the hit widget is another viewport, repeat. Ordinary nested viewports can forward; camera feeds, reflected images and mirrors require explicit permission and a valid mapping. A texture alone is not permission to send input to its producer.

For a top-left normalized UV of `(0.25, 0.75)` after mapping, a 640 × 360 surface receives `(160, 270)` both at 320 × 180 and at 1280 × 720 raster resolution. Use ray/triangle barycentrics in geometry space or perspective-correct interpolation in raster space, not affine interpolation of projected corners. Honor letterboxes, clipping and DPI before generating the ray. Track visited paths and a configurable depth limit. One source event must produce at most one accepted action, even through a feedback loop.

### D77. Pick what was displayed

Use fast CPU spatial queries for rigid geometry and evaluate matching deformation on the CPU where possible. For GPU-only displacement or topology, provide an asynchronous ID/depth/UV path that respects the actual visibility and material mask, including intervening noninteractive objects. This is a small explicit pick result, not full-frame readback. Tag requests with the presented frame, view, geometry and target generations. Discard or revalidate stale results, including a press released before completion. Never silently treat a coarse collider as exact widget geometry. Rendering, interaction, GI proxies and physics may use different representations for good reasons.
