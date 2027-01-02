# Graphics and sound

## Apps with ui

For buttons, text fields and lists use `std.ui`. It draws on Linux (Wayland via SDL2 on x86-64 glibc, or X11), Win32 (`--target=win`), Apple Silicon AppKit (`--target=macos`, see [systems](systems.md)) and in a page (`--target=web`). Use `UI_PLATFORM=x11` or `wayland` to override Linux auto-selection, `UI_BACKEND=soft` to disable GPU use, `ui.backend()` to see the choice. For offscreen pixels use `std.img` + `std.draw`, and display them with `ui.bitmap(...)`.

```y
import std.ui;

type Task = { text: str, done: bool };
let tasks: [Task] = [{ text: "Water the plants", done: false }];
let draft = "";

def left() { len(tasks.filter(t => !t.done)) }

ui.window("To do", 460, 620);
while ui.frame() {
    ui.row(() => {
        ui.title("To do")
        ui.spacer()
        ui.badge(f"{left()} left")
    })
    draft = ui.input(draft, hint: "What needs doing?", icon: "plus")
    if ui.last().submitted() && draft != "" {
        tasks += { text: draft, done: false };
        draft = ""
    }
    for t in tasks { t.done = ui.checkbox(t.text, t.done) }
}
```

- The window is described again every frame. Your variables are the state. A control takes a value and returns the new one: `name = ui.input(name)`, `on = ui.toggle("Wi-Fi", on)`, `n = ui.slider(n, 0, 100)`, `at = ui.select(at, ["A", "B"])`, `at = ui.tabs(at, names)`, `ui.number`, `ui.radio(label, choice, mine)`, `ui.textarea`.
- Other calls return an element (a number, valid this frame) whose methods chain: `ui.text("Hi").bold().muted().pad(12, 6).round(8).bg(0xffeeeeff)`, `if ui.button("Save", icon: "check").primary().clicked() { ... }`. After a control, `ui.last()` is its element: `.submitted()`, `.autofocus()`, `.tip("...")`. The default uses square paper panels, blue interaction states and mono controls. Name unlabeled controls and images with `.accessible("...")`. `ui.high_contrast()` and `ui.reduce_motion()` override preferences; check `ui.reduced_motion()` before animating.
- For retained state: `let app = new ui.App(); app.page("edit", () => { app.input("title", "Title") }); app.run()`. First page wins; `app.navigate("preview")`, `app.back()`, `app.route()`. Or call `app.view()` inside `while ui.frame()` in a shared shell. `app.input`, `checkbox`, `toggle`, `tabs`, `select`, `slider` (integers) and `disclosure` take a unique name first. `app.get(name, first)` / `set(name, n)`, `app.value(name, first)` / `set_text(name, s)` survive page changes; `reset(name)` or `clear()` forget values.
- `q = ui.search(q)`, `q = ui.autocomplete(q, options)`, `on = ui.chip("Pinned", on)`, `open = ui.disclosure("Details", open, body)`, `i = ui.accordion(i, labels, section => { ... })`, `ui.breadcrumbs(path)` (clicked ancestor, else -1), `page = ui.pagination(page, count)`, `row = ui.table(headers, count, (r, c) => ..., row)` (virtualized, zero-based, -1 for none). Use `ui.alert(text, ui.WARNING)`, `ui.skeleton()`, `ui.empty_state(title, detail)`.
- Containers take a body: `ui.row(() => { ... }).gap(8)`, `column`, `stack`, `card`, `scroll`, `sidebar`, `ui.grid(2, () => ...)`, `ui.tiles(200, () => ...)`, `ui.list(count, row_height, i => { ... })` for long lists. `.grow()`, `.wide()`, `.w(px)`, `.part_w(percent)`, `.center()`, `.between()`. In a loop pass `key: id` to containers so hover, focus and scroll follow the item. A line that starts with `(` or `[` after a call needs a `;` before it.
- `open = ui.dialog("Sure?", open, () => { if ui.button("Yes").clicked() { act(); ui.close() } })`. Close with `ui.close()`, not by setting `open` in the body. `el.menu(() => { if ui.item("Copy").clicked() { ... } })`, `el.context_menu(...)`, `ui.toast("Saved")`.
- `ui.text("Paused").at(12, 12).pass_through()` draws over another element without intercepting pointer input. It applies to children too, not to popups or keyboard focus.
- `ui.text("Title").serif()` or `.rounded()` selects a heading face instead of `.bold()` or `.mono()`. Attach `.backdrop(c => { ... })` to a row, column, stack or grid to draw a clipped canvas between its background and its children. `c.blit(im, x, y, version: n)` stamps an `img.Image` at natural logical size. Change `n` after editing pixels.
- `ui.key("ctrl+s")` shortcuts, `ui.state(0)` a number a component keeps (`.get()`, `.set(v)`, `.flip()`, `.on()`), `ui.smooth(v)` animation, `ui.every(1000)` a timer, `.drag(id)` and `.dropped()` drag and drop, `ui.dark(true)`, `ui.accent(0xff6366f1)`, `ui.theme.muted` colors, all `0xAARRGGBB` via `std.color`.
- Inside a row use `width = ui.split(width, least: 100, most: 500)` between two panels, then `ui.last().accessible("Sidebar width")`. Drag the divider or focus it and use Left/Right, Home/End. Tab leaves a select or autocomplete popup without committing the highlight.
- `ui.frame()` sleeps while nothing happens. `ui.frame_rate(fps)` caps animation; 0 restores display pacing. Do slow work outside the frame and look for results with `if ui.every(100) { ... }`.
- Test without a screen: `ui.headless(500, 640)`, run `if ui.frame() { view() }` some 40 times, then `ui.send_click("Add")`, `ui.send_text("hi")`, `ui.send_key("enter")`, step again and check your variables or `ui.find("text") >= 0`. `ui.screenshot("a.png")` or `UI_SHOT=a.png ./app` to look at it.

## Place and pick objects without a display

```y
import std.spatial as s;
import std.scene;

let world = new scene.World()
let cube = world.mesh(scene.box())
let camera = world.add(new scene.Camera(fov: s.deg(60)))
camera.position = s.vec3(0, 0, 3)
let hit = camera.pick(160, 90, 320, 180)
assert hit != none && hit!.mesh == cube
let before = cube.position
cube.position.x += 2
assert before.x == 0 && camera.pick(160, 90, 320, 180) == none
```

- `std.spatial` uses binary64 values, right-handed axes, +Y up, forward −Z, radians. `a * b` applies matrix `b` first. Vector multiplication is componentwise; use `.dot()` or `.cross()`. For large worlds rebase before narrowing: `matrix.relative(eye).to_f32()`.
- `world.add(mesh)`, `world.add(light)` and `world.add(camera)` place reusable resources and return typed nodes. Change a placement's `position`, `orientation`, `scale` or overrides, not its shared defaults, for an independent instance. `try child.node.reparent(parent.node, keep_world: true)` can fail, e.g. for cycles or shear. `camera.project` and `camera.pick` use top-left pixels and the actual view dimensions. Picking returns an optional hit with mesh, point and UV.
- `let frame = try camera.frustum(width, height)` snapshots the camera for many `frame.project(point)` and `frame.intersects(center, radius)` calls. `frame.screen_scale(center, radius)` gives pixels per world unit at center depth or zero if the sphere is excluded. Refresh on camera or size changes. Plane tests don't handle occlusion; account for shadow casters at the edges.
- Rendering is separate. Use `let d = try gfx.open()`, `let r = try scene.renderer(d)`, `let v = try r.view(camera, width, height)`. Defer each `.close()` as acquired. `try v.live()` borrows a changing GPU texture; `try v.snapshot()` returns a stable GPU copy you close. `try v.capture()` reads pixels back to a CPU image. Reuse the view; `try v.update()` returns false when unchanged. Rendering does not advance simulation.

## Models, repeated shapes and lighting

- `std.assets` returns `Result<scene.Model, assets.Error>` from `assets.load(path)` or `assets.decode(bytes)` without a device. Use static glTF 2.0/GLB triangles with position, optional normals, UV0 and `COLOR_0`, opaque factor materials and nonsingular TRS. Vertex colors that would change emission are unsupported. No textures, skins, animations, cameras or extensions. Only `load` resolves external buffers (safe relative `.bin` paths, Linux with procfs). Handle `io`, `invalid`, `unsupported` and `limit`.
- `let copy = world.add(model)` shares geometry and materials. Move `copy.node`, use `copy.find_node(name)` for a uniquely named live group, or match `copy.nodes[i]` to `model.parts[i]`. Override `copy.meshes[i].material` for one placement.
- `let b = world.batch(scene.cylinder(top_radius: 0.0))` makes an empty batch of cones. `b.place(at, size, tint, orientation)` or `b.append(affine, tint)` adds one copy. Keep local offsets small (`f32`); move `b.mesh.position` to a region origin. Split regions for independent culling. `hit.instance` is zero-based until `b.clear()`, −1 on ordinary meshes. `b.sway` uses UV height and `world.time` for wind, not CPU picking.
- For static regions, `world.batch(shape, material, combine: true)` merges consecutive compatible opaque outdoor batches after per-pass culling. Share geometry, material, placement transform, sway and overrides. Append nearby copies together so the eye and sun can independently skip hidden clusters without renumbering picks. Changes to members or visibility refresh the entire combined buffer.
- `world.depth_prefill = true` draws solid depth before colour to reject hidden fragments in high-overdraw scenes. Blending, fading, discard and depth-writing shaders don’t supply preliminary depth. Default off; measure the extra geometry cost.
- `world.receiver_floor = some(y)` lets the outdoor sun cull distant casters if a continuous opaque floor bounds all visible receivers, including light shafts, at or above world Y `y`. Default `none`; keep it unset over gaps.
- For outward-wound closed solids `meshNode.cull_back = true` keeps counterclockwise fronts in eye and shadow draws. Mirrored transforms reverse winding. Keep the default, two-sided drawing, on sheets and cutouts. The same `cull_back: true` is available on `device.pipeline` and `device.raster`.
- For layered, map-free procedural cutouts and dithered batches try `new scene.Material(coverage_pass: true)`: resolve discard across all participating layers before shading at matching depth. Avoid coincident faces and use deterministic masks. Independent of solid prefill; ignored for textures, transparency or custom depth writes.
- `g.lattice(Vec2)` returns four repeatable `[0,1)` values as `Vec4` at `floor(p)` plus `(0,0),(1,0),(0,1),(1,1)` in all three scene hooks and host code. Use signed 32-bit cell coordinates.
- In a `gpu_surface` hook, `g.coverage_only()` is true only on that preliminary draw. Return early to skip colour work once discard is impossible; both passes must agree on coverage.
- `try scene.triangles(vertices, indices, colors)` copies interleaved `f32` XYZ/normal XYZ/UV, triangle indices and one straight `0xAARRGGBB` per vertex. Omit colors or pass `[]` for white. Lit surfaces interpolate in linear RGB, unlit in display RGB.
- `let pose = try scene.bake([body, hat])` snapshots local batch transforms, geometry and instance tints, not nodes, materials, visibility or sway. It multiplies vertex colors by tints in display RGBA. Use `world.batch(pose, material)` for many copies. Bake once per static pose and shared finish, near the origin. All-empty input, singular transforms and collapsed `f32` triangles fail.
- `scene.ring(0.4, 0.5, 48)` makes a +Y facing flat band in XZ (inner radius, outer radius, segments), with a real hole for picking. For decorative markers turn off `b.mesh.blocks` and `b.mesh.shadows`.
- For smoke or glass use `new scene.Material(color: 0x60fff2de, transparent: true)`. Straight material, texture, vertex, placement and instance alphas multiply. Default opaque draws never blend, even with zero alpha. Translucent meshes and batches draw far to near by bounds center, testing but not writing opaque depth. Instances keep insertion order; both sides of spheres contribute. They don't cast shadows or supply indirect light. Set `mesh.blocks = false` separately to pick through them.
- `new scene.Camera(antialias: true, vignette: 0.12)` enables spatial edge smoothing and corner darkening in one display-space pass. Shared settings: vignette 0–1, saturation and contrast 0–2 (neutral 1). Defaults skip this pass.
- `lens.post(opaque_output: true)` allows RGB-only filtering if background and unblended surfaces write opaque alpha everywhere. Transparent overlays already blended into that background are fine. Default off.
- `new scene.Camera(bloom: 0.4)` adds soft glow to bright display RGB, including unlit surfaces, before grading. Shared `bloom` ranges from 0 (off) to 1. It uses two reusable quarter-size targets, keeps alpha and doesn't light the scene. It's not HDR: clipped highlights can't get brighter.
- `lens.post(exposure: 1.1, defocus: 0.4, focus: 6.0, focus_range: 1.0, shafts: 0.4, occlusion: 0.6, occlusion_radius: 0.5)` on the `Camera` resource updates only supplied fields. Exposure multiplies view gain before tone mapping. Other strengths are 0–1, distances in world units. Focus stays sharp ± range. Depth effects use opaque surfaces. Shafts require active outdoor sun shadows. `world.sun_softness = 0.04` adds contact-hardening penumbras outdoors.
- `new scene.World(sky: new scene.Sky())` draws a distant sky following sun and fill. A custom sky returns linear radiance but doesn't itself light the scene.
- Lit `new scene.Material(normal_map: normals, orm_map: packed, roughness: 1, metallic: 1)` borrows optional linear data textures. RGB tangent normals use +U, +V, outward. ORM multiplies ambient/indirect, roughness and metallic respectively. Use factors 1 to read G and B directly. Maps precede custom shading.
- `world.sky_color` (white by default) tints `world.ambient` in linear light. Positive `world.fog_density` fades lit surfaces exponentially toward `world.fog_color` in display RGB beyond `world.fog_start` world units from the camera. Start and density default to zero (off). Unlit materials bypass both effects.
- `world.emission_gain` (default 1) scales emission into indirect light only. Set `meshNode.emission_gain = 0` to keep a luminous surface from lighting others; `meshNode.reset_emission_gain()` restores the world default. `world.indirect = 0` disables both emission onto other surfaces and reflected light.
- Room mode budgets eight point lights, 30 shadow proxies and 24 diffuse samples. Batches receive lighting but supply no room proxies or samples. Set `world.shadow_map = 512`, `world.shadow_center` and a positive full `world.shadow_span` for filtered outdoor sun shadows including batches. Point lights then cast no shadows. With `world.shadows` on and `world.indirect > 0`, the sun map also estimates one nearby diffuse bounce and emission; hidden layers and small sources can be missed.

## Checked scene shaders

```y
import std.scene;
import std.shader as g;

def paint(offset: g.Vec3, uv: g.Vec2, seconds: f32, s: g.Surface) -> g.Surface {
    s.glow += g.vec3(0.2f, 1f, 0.5f) * g.smoothstep(0.2f, 0.8f, uv.y)
    s
}
def sky(ray: g.Vec3, sun: g.Vec3, light: g.Vec3, ambient: g.Vec3, seconds: f32) -> g.Vec3 {
    ambient + light * g.smoothstep(0.999f, 1f, g.dot(ray, sun))
}
let material = new scene.Material(shader: new scene.Shader(gpu_surface(paint)))
let world = new scene.World(sky: new scene.Sky(gpu_sky(sky)))
assert material.shader != none && world.sky != none
```

- Entries and reachable helpers: top-level Y functions in the same compilation unit with explicit returns. `gpu_surface`, `gpu_sky` and `gpu_cloud` generate driver source (`str`) at compile time. Reuse the resources. The driver still links them on render.
- For a smaller embedded resource, use `gpu_surface(paint, "compact")`, `gpu_sky(sky, "compact")` or `gpu_cloud(bank, "compact")`. The second argument must be that literal. Pass the result directly to the corresponding scene constructor, not a string processor. The resource's `source` is plain text.
- `world.clouds = some(new scene.Clouds(gpu_cloud(bank)))` modifies outdoor coverage for the sun, bounce, shafts and `g.cloud_cover`. Supply `bank(projectedWorldXZ: g.Vec2, seconds: f32, scattered: f32) -> f32`. Return 0–1; no derivatives or other stage queries. Set positive `world.shadow_map` and `world.cloud_shadows` to enable it.
- With cloud shadows, `shadow_map >= 256` and float-color support, the renderer caches the noise seeds in one extra draw on first use. It still evaluates the moving cloud field every frame.
- Use `f32` literals (`1f`), `bool`, `g.Vec2/3/4` or flat `value` records of `f32` and vectors. `g.vec3(1f)` broadcasts; `v.xz()` selects components. Use `+ - * /` componentwise with vectors or scalars, `g.dot`, `g.normalize`, `g.mix`, `g.fract`, `g.sin`, local assignments, `if`, `?:` and early returns. No captures, allocation, loops, recursion, indirect calls or arbitrary host operations.
- `offset` is from the node in world axes, `ray` points away from the eye, `seconds` is `world.time`. On lit materials return the copy of `Surface` with any changes to `albedo`, `normal`, `glow` (world-space normal, linear colors) and `roughness`. Bounce uses the base inputs.
- Only surfaces can use `g.view()` toward eye, `g.sun()` toward sun, `g.sunlight()` and `g.sky()` for linear light including gain, `g.sun_visibility(unitNormal)` for a separate visibility query, and `g.discard()` to drop a fragment. Ordinary direct shading includes shadows already. Evaluate `g.dx`, `g.dy` or `g.fwidth` before non-uniform branches. These fragment-only operations stop the program if called on the host.
- Surface-only `g.eye()` includes distance; `g.opacity(fraction)` sets a clamped alpha multiplier (blend with a transparent material). Set `world.cloud_height` and sample the outdoor shadow field with `g.cloud_cover(delta)` at a world-space offset from the fragment. Coverage is zero when disabled, otherwise independent of the shadow strength.
- Sky-only `g.sky_parameters()` reads the application vector `world.sky_parameters` (default zero). For a self-lit surface use `new scene.Shader(gpu_surface(paint), emission_only: true)`: glow supplies radiance before fog, exposure and lens effects. It rejects normal and ORM maps.

## Combine cameras and UI

```y
import std.scene;
import std.viewport;
import std.ui;

def preview() -> Result<void, viewport.Error> {
    let stage = try viewport.headless(320, 200)
    defer stage.close()
    let world = new scene.World()
    let camera = world.add(new scene.Camera())
    camera.position.z = 3
    let cube = world.mesh(scene.box())
    stage.layout(() => {
        stage.viewport(camera, 240, 120, key: 1)
        if ui.button("Turn").clicked() { cube.euler.y += 0.25 }
    })
    let _ = try stage.step()
    assert stage.view(1) != none
}
if let { error: e } = preview() { eprintln(e.message) }
```

- For interactive use, replace `viewport.headless` with `viewport.open("Preview", 320, 200)` and drive registered stages with `try viewport.run()` instead of stepping once. Give each camera slot a stable unique key. Use `stage.feed(view, ...)` for a caller-sized view (input forwarding off by default). Call `stage.redraw()` after external changes.
- For a quick desktop viewer, `try viewport.preview(camera)` fits, enables orbit and runs the loop. For your own layout use `let center = try camera.fit(aspect: 1.6)` then `stage.orbit(camera, center)`. Fit keeps orientation; pass a subtree node first to frame only that subject.
- `stage.on_event(e => { ... })` observes raw events before routing. Use `stage.viewport_point(e.a, e.b, key)` for an unobstructed drawable pixel in the outer slot; pass the resulting coordinates and `stage.view(key)!.texture` dimensions to `camera.pick`. Use `forward: false` to disable automatic panel/orbit handling.
- `stage.on_key(e => { ... })` runs after the observer. Return `true` to consume this key edge instead of also activating a focused button. Text commits are separate; check `typing_text()` on the optional `stage.focus()` for keyboard shortcuts that should yield to text fields.
- `stage.animate(us => { ... }, fps: 60)` runs once per active turn after events, not per layout or view. `fps` schedules wakeups, not a fixed step. `stage.stop_animation()` restores demand rendering. Manual `stage.step(us)` supplies elapsed microseconds.
- Animated windows use `stage.resolution(scale: 1.0, adaptive: true, minimum: 0.60)` by default. Only outer implicit views scale to meet the animation budget; HUD and feeds keep their resolution. Headless starts fixed at native. Lock with `stage.resolution(scale: 0.8, adaptive: false)`. Read `stage.adaptive()`, `stage.render_scale()` and `stage.render_us()` (paint wall time, zero without a fresh implicit frame).
- For fixed simulation, `import std.game;` and keep one `let clock = new game.Clock(60, max_steps: 8)`. Call `clock.advance(us, tick)` once per turn with `tick: () -> void`. Set `world.time` yourself in seconds. `clock.speed` scales incoming time, `paused` freezes it, `step(tick)` adds a tick even paused. `pending` holds overdue steps until processed or explicitly dropped with `discard_backlog()`. Interpolate previous to current by `alpha` (1 while behind).
- To put controls on a UV mesh, create `let panel = ui.surface(controls, 320, 160)` with a `() -> void` callback, then `try stage.panel(mesh, panel)`. Reuse the surface, call `panel.redraw()` after external changes and close it after detaching. `stage.output` and `stage.view(key)` are borrowed.
- Linux x64: `viewport.open` and `viewport.headless` accept `backend: "auto"` (honors `GFX_BACKEND`), `"gles"` or `"vulkan"`. Both use a device-local UI compositor. Headless needs a driver; presentation needs X11. For just windows and events, `std.window` offers `window.open`, `window.run` and `window.headless` with injectable `w.send` events, no GPU needed. Keep events and device use on their owning thread.
- Web: the same `window`, `gfx`, `viewport` and `scene` code runs with `--target=web` on one page-filling WebGL 2 canvas. The page owns the size; VSync is always on; `set_fullscreen(true)` needs a click or key. A hidden tab stops the clock and sends `SUSPEND`. A call failing with code `"lost"` means the browser took the device: save, then exit with a message, and the page offers a reload.
- Check `w.key_down(65)` for held A; handle `window.KEY` with `e.b != 0 && e.d == 0` for a new press. Use `window.TEXT` for committed characters. `w.set_fullscreen(!w.fullscreen)` requests a change on the same drawable. Watch `window.FULLSCREEN`, `w.fullscreen` and `window.RESIZE`. Bare X11 restores the previous window bounds.
- X11 requests VSync per window by default. `let actual = try stage.device.set_vsync(stage.window, false)` requests off; `true` returned means synchronized even if off was requested. Query `stage.device.vsync(stage.window)` (`none` if no active surface). EGL clamps the interval; Vulkan falls back to FIFO without IMMEDIATE. This is not a frame timer. Skip the setter when headless.
- For rebindable actions use `import std.input;`, a fieldless `enum Command { Fire }` and `let keys = new input.Actions<Command>()`. `keys.bind(Command.Fire, input.key('F'))` accepts any modifiers; pass a second argument for an exact mask. Add `input.button(window.LEFT)` as a second source, or use `rebind` to replace all. Feed every event in order, even `keys.feed(e, consumed: true)` for UI so releases are not lost. Sample `held`, `just_pressed`, `just_released`, `axis` or `axis2` before calling `clear_edges()` once per tick. Focus loss clears held state.
- For manual GPU replay use `let r = try ui.compositor(d)` once per `gfx.Device`. Describe `ui.texture(source, w, h, key: id)` inside `ui.surface`, call `panel.update()`, then `try panel.render_into(r, target)`. Use different input and target textures on this device. Close the compositor before the device. Do not mix raw `ui.gles_texture` names into `render_into`.
- For custom draws use `std.gfx` with [typed raster stages](systems.md). Keep resources on one device; closing a handle invalidates aliases. Texture coordinates start at bottom left, CPU images at top left. Check fallible opens and draws; `std.gpu` compute is not a raster fallback.
- `device.raster` keeps the complete declared sampler layout, even when an earlier sample is dead. Supply all slots in order starting at zero. Raw `device.pipeline` requires consecutive active samplers.
- Draw translucent geometry after opaque, back to front, with `device.raster(program, blend: true, write_depth: false)` or the same flags on `device.pipeline`. Supply straight source alpha. `depth: false` disables testing as well as writes.
- `device.raster` and `device.pipeline` default to `depth_equal: false` (strictly nearer). After a depth prepass, replay with `depth_equal: true, write_depth: false` to shade only exact depth matches, including ties. Keep vertex position calculations and bias identical. `depth_bias: 2.0` shifts depth after clipping in device units (positive farther, negative nearer, default zero). Equality and nonzero bias both require depth testing.
- Optional calibration: `let p = new gfx.Profile("scene-640x360-v1", "renderer-1", workload, cache: text)` then `try gfx.open(profile: p)` or pass `profile: p` to `viewport.open`, `headless` or `preview`. Only unpinned auto probes. In `workload(probe: gfx.Probe) -> Result<void, gfx.Error>` borrow `probe.device`, set up resources, `try probe.measure(frame)` and close resources. `frame(i: long) -> Result<void, gfx.Error>` draws offscreen (0 warmup, 1–3 timed including GPU completion). Persist `p.cache` yourself; inspect `p.report`.
- `try device.instances(layout)` creates a reusable instance stream. `try stream.update(records)` replaces its packed `f32` records. `try target.draw_instanced(pipeline, mesh, stream)` expects vertex attributes followed by instance attributes. Close the stream. For a sampleable depth attachment use `try device.render_target(w, h, sample_depth: true)` then `try target.depth_view()`; borrow only for sampling on another target.
- `try target.copy_from(source)` copies color only. `depth: true` copies both color and depth. Use distinct, equal-sized RGBA8 targets on one device, not depth views.
- For offscreen throughput tests, `try device.finish()` before and after a timed batch waits for submitted GPU work with no image readback. Keep it out of the live frame loop.
- For intermediate GPU data, check `device.float_color` before `try device.render_target(w, h, float_color: true)` (RGBA32F or `unsupported`, no fallback). Clear or draw without blending, then sample on another target with `sample` or a `highp sampler2D`. Nearest only; no upload, capture, copy or present. `sample_depth: true` still works. `target.float_color` survives resize.

## Animation and contacts

- `import std.anim;` then `let fade = new anim.Channel()`. Start `fade.tween(1, 300000)` once or `fade.follow(target, 300000)` on every description. `fade.spring(target, hz: 4.0, damping: 0.65)` redirects without losing spring velocity. Step once per update, not per view: `fade.step(us)` returns `fade.value`. `reduced_motion` snaps to the destination. `take_completed()` consumes completion. Write the result to the property yourself.
- Sample shared motion without per-object channels: `let blink = new anim.Timeline(1).hold(1800000).then(0, 50000).then(1, 70000)` and `blink.sample(us + delay, loop: true)`. Durations are positive microseconds.
- For planar crowds use `import std.physics;` and `new physics.Grid(minPoint, maxPoint, cell: 2.0)` with `spatial.Vec2` bounds. Each tick `clear()` then `add(point, layer: 1)` to get zero-based slots. `nearest(point, radius, mask: 1, skip: slot)` returns an optional slot. Do queries before committing moves. `remove(slot)` hides it immediately without renumbering.
- `grid.separate(targets, spacing)` adjusts one proposed endpoint per slot in place. Use `exclude(center, radius)` for static no-go circles and `grid.slide(slot, target, spacing)` in a stable order to commit each new position. On `none` the slot hasn't moved. This is discrete contact resolution, not pathfinding or a rigid-body solver.

## Pixels (`std.color`, `std.img`, `std.draw`)

```y
import std.color;
import std.img;
import std.draw;
let im = img.create(64, 48);
let ink = color.rgb(240, 80, 30);
im.fill_circle(32, 24, 10, ink);
println(im.pixel(32, 24) == ink)
```

- All visual modules share `color.Color = long` packed as **`0xAARRGGBB`** (`color.rgb(r,g,b)` sets `AA=0xFF`, `color.rgba(r,g,b,a)`, `color.blend(src,dst)` source-over, `color.lerp(a,b,t_pct)`).
- `img.load(path)`, `img.decode(bytes)` → `Result<Image, img.Error>` (PNG/BMP/GIF/JPEG/PNM). Top-left origin, RGBA bytes in `im.px`, packed `Color` in `0xAARRGGBB`. `im.fill(c)`, `im.set_pixel(x,y,c)` return `void`; `im.pixel(x,y)`, `im.copy()`, `im.restore(copy)`, `im.crop(x,y,w,h)`, `im.resize(w,h,smooth: false)`. `im.save(path)` → `Result<void, img.Error>`. `im.encode_png()` → `[byte]`. Pass `img.fill` as an `(img.Image, long) -> void` callback.
- Directly import `std.draw` to enable image methods. Use `draw.line(im, ...)` or `im.line(x0,y0,x1,y1,ink,width: 2)`, `rect(x,y,w,h,ink)`, `fill_rect`, `circle(cx,cy,r,ink)`, `gradient_v(x,y,w,h,top,bottom)`, `blit(src,x,y)`.
- `std.gui` has been retired; display `img.Image` bitmaps in a window with `ui.bitmap(im, w, h, version)`.

## Terminal

`import std.tui as t;` Check `t.is_tty(0)`. On `t.raw_mode()` success, `defer t.restore();`, then `t.enter_screen(); defer t.leave_screen();`. Return normally for cleanup. `t.size()` gives rows/cols. Reuse `t.new(rows,cols)` (max 128×256). `t.clear(s,bg)`, `t.text(s,row,col,text,color.rgb(r,g,b),bg)`, `t.flush_diff(s)`. `t.cell_width(text)` measures display cells. `t.clip_left(text,cells)` keeps a suffix, `t.clip_right(text,cells)` a prefix. `t.read_key_timeout(ms)` → key or `t.KEY_NONE`.

## Audio

- `let mix = new audio.Mixer(48000)` mixes stereo. `mix.voice(sound)` plays a borrowed sound; pass a `spatial.Vec3` for a point source. Set `mix.listener.position` and `orientation`, or `mix.listeners` for weighted listeners. Supply `voice.occlusion` and `mix.room` in 0–1 yourself. `mix.mix(frameCount)` renders offline, no audio server needed.
- For interactive Linux (PulseAudio/PipeWire) or Windows (waveOut) playback, or a page (silent until the first click or key), `let out = try audio.open_stereo(mix.rate, "Game")` once, then `let _ = try out.pump(mix)` once per update instead of `mix.mix`. Opening is synchronous but pumping is nonblocking and may mix zero frames. Keep both on one thread. Always call `out.close()` to discard queued sound and release resources.

`audio.load(path)`, `audio.decode(b)` → `Result<Sound, audio.Error>` with rate, channels, interleaved signed 16-bit LE pcm. `audio.create(rate,ch,frames)`, `audio.from_pcm(...)`, `audio.tone(44100,440.0,250)` (Hz and ms). `s.frames()`, `s.sample(frame,channel)`, `s.set_sample(frame,ch,v)` (`void`), `s.resample(rate)`, `s.gain(0.5)`. `audio.save("tone.wav",s)` returns `Result<void, audio.Error>`. Playback lives in `std.audio`: `audio.open_output(rate,ch,name)` → `Result<Stream, audio.Error>`, `stream.write(pcm)` / `stream.drain()` → `Result<void, audio.Error>`, `stream.close()`, `audio.available()`.
