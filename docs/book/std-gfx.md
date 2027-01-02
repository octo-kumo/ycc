# std.gfx — Draw indexed triangles

Use `gfx` for raster drawing into textures, not [compute kernels](std-gpu.md). For meshes with cameras and lights already set up, start with [std.scene](std-scene.md).

## Draw one triangle offscreen

This example needs Linux x86-64 with a [GLES or Vulkan device](#choose-a-device). It needs no visible window. The vertex stage passes through a clip-space position and a red intensity. The fragment stage receives the interpolated intensity and returns an opaque color.

```y,check
import std.gfx;
import std.img;

type Four = value { x: f32, y: f32, z: f32, w: f32 }
type Vertex = value { position: Four, red: f32 }
def vertex(v: Vertex) -> Vertex { v }
def pixel(v: Vertex) -> Four { { x: v.red, y: 0f, z: 0f, w: 1f } }

def draw() -> Result<void, gfx.Error> {
    let program = gpu_raster(vertex, pixel)
    let device = try gfx.open()
    defer device.close()
    let pipeline = try device.raster(program)
    defer pipeline.close()
    let vertices: [f32] = [
        -1, -1, 0, 1, 1,
         1, -1, 0, 1, 1,
         0,  1, 0, 1, 0
    ]
    let mesh = try device.mesh(vertices, [0, 1, 2], program.layout)
    defer mesh.close()
    let target = try device.render_target(64, 64)
    defer target.close()
    try target.clear(0xff000000)
    try target.draw(pipeline, mesh)
    let image: img.Image = try target.capture()
    assert image.pixel(32, 32) != image.pixel(0, 0)
}
if let { error: e } = draw() { eprintln(e.code, ": ", e.message); exit(1) }
```

The center is redder than the top-left corner. Set the last number in each vertex row to zero and the assertion fails. `capture()` waits for the GPU and returns an independent, top-row-first [image](std-img.md). Texture coordinates start at the bottom left on both backends. To keep pixels on the device, sample the texture in a later draw or use `copy_from` between equal-sized targets.

## Match the data to the stages

`gpu_raster` checks a restricted pair of Y functions and produces a `gfx.Program`. `device.raster` links it on the driver. The layout here is `[4, 1]`: four `f32` components followed by one scalar per vertex. Indices start at zero. The vertex output needs a four-component `position`; fragment input must match the output fields in name, order and width. In the fragment stage `position` holds framebuffer coordinates.

Stage interfaces use value records with `f32` scalars or two to four `f32` components named `x`, `y`, `z`, `w` in order. Optional uniform fields each occupy **four** floats, even a scalar. Only the fragment stage can sample textures; number slots consecutively from zero. Supply every declared slot to `draw`, even if a driver optimizes out an earlier sample. Do not sample the target being drawn. For existing GLSL ES 3.00 source use `device.pipeline` instead; it infers the layout and requires consecutive active slots.

## Blend without writing depth

Draw opaque geometry first, then use `device.raster(program, blend: true, write_depth: false)` for translucent geometry in back-to-front order. Blending uses straight source RGB and alpha over an opaque or premultiplied destination. It leaves the depth attachment and its revision unchanged when `write_depth` is false, including for instanced draws.

Both `device.raster` and `device.pipeline` default to `depth: true, blend: false, write_depth: true, depth_bias: 0.0, depth_equal: false`. The default depth test (`LESS`) accepts strictly nearer fragments. Set `depth: false` to disable both testing and writing.

## Replay a depth prepass

Draw the geometry once with the default depth settings. Then use `device.raster(program, depth_equal: true, write_depth: false)` to shade only fragments that match the stored depth exactly (`EQUAL`). Both nearer and farther fragments fail. Use the same vertex position calculations and depth bias in both passes. Coplanar ties pass too. `depth_equal` does not change `write_depth`; requesting equality with `depth: false` returns a `usage` error.

Alternatively, use `device.raster(program, depth_bias: 1.0)` in the prepass to push the stored depth slightly farther away. Draw the same geometry with an unbiased pipeline to pass the strict `LESS` test. The offset applies **after clipping**, with no slope term. Positive values push away, negative values pull closer. Units depend on the device and depth format; they are not world distances or normalized depth. Nonzero bias requires depth testing and must convert to a finite, nonzero `f32`.

## Sample depth in a second pass

Ask for `sample_depth: true` when creating the source target. `depth_view()` borrows the actual depth attachment, with no copy or readback. Pass the view as a texture to a **different** target. Read `sample(...).x` in Y or `texture(...).r` with a `highp sampler2D` in GLSL. This is raw window depth from 0 to 1, not distance in world units. A clear sets it to 1.

This example draws a full-screen triangle at clip-space Z = −0.5 with W = 1. The depth value is `(−0.5 / 1 + 1) / 2 = 0.25`. The second pass turns it into gray.

```y,check
import std.gfx;
import std.img;

type Four = value { x: f32, y: f32, z: f32, w: f32 }
type Vertex = value { position: Four }
def vertex(v: Vertex) -> Vertex { v }
def green(v: Vertex) -> Four { { x: 0f, y: 1f, z: 0f, w: 1f } }
def gray(v: Vertex, sample: (long, f32, f32) -> Four) -> Four {
    let z = sample(0, v.position.x / 64f, v.position.y / 64f)
    { x: z.x, y: z.x, z: z.x, w: 1f }
}

def depth_picture() -> Result<void, gfx.Error> {
    let device = try gfx.open()
    defer device.close()
    let paint = try device.raster(gpu_raster(vertex, green))
    defer paint.close()
    let inspect = try device.raster(gpu_raster(vertex, gray), depth: false)
    defer inspect.close()
    let corners: [f32] = [-1, -1, -0.5, 1, 3, -1, -0.5, 1, -1, 3, -0.5, 1]
    let mesh = try device.mesh(corners, [0, 1, 2], [4])
    defer mesh.close()
    let source = try device.render_target(64, 64, sample_depth: true)
    defer source.close()
    let result = try device.render_target(64, 64)
    defer result.close()
    let depth = try source.depth_view()
    try source.draw(paint, mesh)
    try result.draw(inspect, mesh, textures: [depth])
    assert device.readbacks == 0 && device.live_targets == 2
    let image = try result.capture()
    assert image.pixel(32, 32) == 0xff404040
}
if let { error: e } = depth_picture() { eprintln(e.message); exit(1) }
```

The view uses nearest filtering, clamps at the edges and does no depth comparison. It is sampler-only: draw, clear, resize, upload, copy, capture and present operate on color targets, not depth views. Sampling a target's own depth while drawing to it is feedback, even with depth testing disabled.

Repeated borrows share one handle. It follows the parent's resize and gets a new revision after clear, resize or a depth-writing draw. Color-only writes leave depth unchanged. Closing the parent invalidates the view. You need not close the view separately; if you do, all its aliases close and `depth_view()` can borrow it again.

`try other.copy_from(source)` copies just color. Use `try other.copy_from(source, depth: true)` to copy color **and** the depth attachment on the device. Pass two different RGBA8 targets of the same size on the same device, not the borrowed depth view. Neither needs `sample_depth` for the copy itself. If `other` has a depth view, the second form updates its revision.

## Keep floating-point data between passes

For signed values or values above 1, check `device.float_color` and use `try device.render_target(w, h, float_color: true)`. This requests **RGBA32F** (four `f32` channels, 16 bytes per texel) instead of the default RGBA8. An unavailable format returns `unsupported`, never a lower-precision substitute. The device checks GLES 3.2 or `GL_EXT_color_buffer_float`, desktop GL support on WGL, or Vulkan support for a sampled color attachment.

Draw without blending, then sample on a different target with `sample(slot, u, v)` or a GLSL `highp sampler2D`. Filtering is nearest only, with clamp-to-edge addressing. `clear` still takes `0xAARRGGBB` and converts each channel to 0–1. Depth testing, depth writes and `sample_depth: true` work as usual. `resize` preserves the format; `texture.float_color` reports the owning target's color format even on a borrowed depth view, which still samples only depth.

Blending into the target, `linear(true)`, `upload`, `upload_at`, `capture`, `copy_from` in either direction and `present` return `usage`. To display the result, sample it in a draw into an RGBA8 target and present that target.

## Draw many copies of one mesh

Put attributes that change per **vertex** first and attributes that change per **copy** last. Here three corners form a triangle. Two instance records each supply a translation and a color, so one GPU draw places a red triangle on the left and a green one on the right.

```y,check
import std.gfx;
import std.img;

type Pair = value { x: f32, y: f32 }
type Four = value { x: f32, y: f32, z: f32, w: f32 }
type Input = value { corner: Pair, offset: Pair, color: Four }
type Output = value { position: Four, color: Four }

def vertex(v: Input) -> Output {
    let position: Four = { x: v.corner.x + v.offset.x, y: v.corner.y + v.offset.y, z: 0f, w: 1f }
    { position, color: v.color }
}
def pixel(v: Output) -> Four { v.color }

def draw_pair() -> Result<void, gfx.Error> {
    let device = try gfx.open(require: "instancing")
    defer device.close()
    let program = gpu_raster(vertex, pixel)
    assert program.layout == [2, 2, 4]
    let pipeline = try device.raster(program)
    defer pipeline.close()
    let corners: [f32] = [-0.4, -0.5, 0.4, -0.5, 0, 0.5]
    let mesh = try device.mesh(corners, [0, 1, 2], [2])
    defer mesh.close()
    let copies = try device.instances([2, 4])
    defer copies.close()
    try copies.update([
        -0.5, 0,  1, 0, 0, 1,
         0.5, 0,  0, 1, 0, 1
    ])
    let target = try device.render_target(96, 48)
    defer target.close()
    try target.draw_instanced(pipeline, mesh, copies)
    assert device.draws == 1 && device.readbacks == 0
    let image = try target.capture()
    assert image.pixel(24, 24) == 0xffff0000
    assert image.pixel(72, 24) == 0xff00ff00
}
if let { error: e } = draw_pair() { eprintln(e.message); exit(1) }
```

The pipeline layout is the mesh layout followed by the instance layout. For GLSL, assign consecutive locations in that same order. Here location 0 advances per vertex, and locations 1 and 2 advance together once per copy. The combined number of locations cannot exceed `device.max_attributes`.

Keep `copies` across frames. `update` replaces its records, not the mesh or pipeline. `copies.count` and `copies.capacity` count records, not floats. Shorter updates reuse the allocation; an incomplete record returns an error without replacing the previous data. `update([])` keeps the storage but sets the count to zero. An empty draw still checks the layout, device, uniforms and textures, then leaves the target unchanged. As with `draw`, optional uniform data and sampled textures follow the required arguments.

## Choose a device

- `gfx.open()` uses `backend: "auto"`. `GFX_BACKEND=gles` or `GFX_BACKEND=vulkan` pins the backend for auto callers. Otherwise it tries accelerated EGL/GLES 3, then Vulkan before accepting software GLES. This is a preference, not a timed benchmark. Inspect `device.backend`, `driver`, `version` and `software`.
- On Linux x86-64, `gfx.open(backend: "gles")` requires EGL and GLES 3. `gfx.open(backend: "vulkan")` requires a Vulkan 1.1 driver, loader and `libshaderc_shared.so.1`. The Y backend compiles GLSL to SPIR-V at pipeline creation. Select a specific Vulkan loader index with `adapter: 0`; explicit choices never fall back.
- On Windows x86-64, `auto` and `gles` use WGL with OpenGL 4.3 or `GL_ARB_ES3_compatibility`. The same GLSL ES stages work there.
- In a page (`--target=web`), `auto` and `gles` use WebGL 2. `device.version` says so; `backend` stays `"gles"` because the stages and features are the same. Vulkan, adapter selection, native GLES names and workload calibration are unavailable. Float targets need `EXT_color_buffer_float`: check `device.float_color`.
- Use `require: "hardware"` to reject software drivers. For presentation pass a live [X11 window](std-window.md) to `gfx.open(w, require: "present")` and call `device.present(target, w)`. A headless window is not a display. An unavailable requirement is an error.

Use the opening thread and one device for all objects in a draw. Targets are single-sample with at least 24 bits of depth. Color defaults to RGBA8. Check `device.max_size` before allocating large targets. A resize to a different size clears the texture and may replace its native name. Closing a handle invalidates all aliases; close the device last.

## Control VSync per window

X11 presentation requests VSync by default. Use `let actual = try device.set_vsync(w, false)` to request unsynchronized swaps, or pass `true` to restore VSync. The setter creates the window's surface if needed, without presenting a frame. **Check the returned boolean**: `true` means synchronized, even when you asked for off. Unsupported modes fall back; closed or incompatible windows, headless devices and driver errors return an error.

`device.vsync(w)` reports the configured state, or `none` without an active surface. Settings apply to that window only and survive resizing and fullscreen transitions. With [std.viewport](std-viewport.md), use `stage.device` and `stage.window`. This does not change animation wakeups, simulation timing or offscreen calibration.

A browser always synchronizes presentation. It can also take the graphics device back, for example after a driver reset. Calls then fail with code `"lost"` and the device is closed. A page can't draw to that canvas again, so save and ask the user to reload.

- GLES requests EGL swap interval 1 or 0 on the window surface, limited by the selected EGL configuration.
- Vulkan uses FIFO for on and requests IMMEDIATE for off. Without IMMEDIATE it keeps FIFO; MAILBOX still displays at vertical blank. A mode change can wait for the queue and rebuild the swapchain.

These are driver settings, not a measurement of display timing. An X server, compositor or driver override can still affect pacing. Unsynchronized presentation can tear.

To benchmark a batch of offscreen frames, call `try device.finish()` before starting the clock and once more before stopping it. This waits for submitted work without copying an image to the CPU. It does not time display scanout. Do not wait after every draw or frame in a game loop; commands on one device are already ordered.

## Compare devices with a workload

For a settings screen or an explicit calibration run, pass a `gfx.Profile` to `open`. Use a short, repeatable slice of your own rendering. Here moving the box makes each `update()` draw a frame rather than reuse a clean view.

```y,check
import std.gfx;
import std.scene;

def workload(probe: gfx.Probe) -> Result<void, gfx.Error> {
    let renderer = try scene.renderer(probe.device)
    defer renderer.close()
    let world = new scene.World()
    let cube = world.mesh(scene.box())
    let camera = world.add(new scene.Camera())
    camera.position.z = 3
    let view = try renderer.view(camera, 640, 360)
    defer view.close()
    def frame(i: long) -> Result<void, gfx.Error> {
        cube.position.x = 0.05 * (i as float)
        let _ = try view.update();
    }
    try probe.measure(frame)
}

let profile = new gfx.Profile("box-640x360-v1", "renderer-1", workload)
match gfx.open(profile: profile) {
    { value: device } => { println(profile.report); device.close() },
    { error: e } => { eprintln(e.message); exit(1) }
}
```

Only unpinned auto selection runs the workload. A backend, `GFX_BACKEND` override or Vulkan adapter pin skips profiling. Requirements still apply. Candidates open one at a time on the calling thread. Use `probe.device` only inside the callback. Draw offscreen, without presenting, reading back pixels or advancing the live game. `measure` warms up with frame 0 and takes the median wall time of frames 1–3, waiting for GPU completion each time.

The fastest successful candidate reopens as a fresh device. A failed open or workload excludes that candidate; if reopening fails or the device identity changes, selection tries the next result. Check `profile.report` for timings, cache hits and rejection reasons. If none succeeds, `open` returns an error.

To reuse timings, save `profile.cache` as opaque text and pass it back as `cache: text` to `new gfx.Profile`. Change the workload label when the scene, resolution or quality changes and the renderer label when rendering code changes. A cache hit still opens the candidate to check the device and requirements but skips the callback. Headless and X11 results are separate. Keys include backend, adapter index, vendor, model (`driver`), API `version` and `driver_version`. For GLES the vendor and version come from GL strings; for Vulkan `vendor` and `driver_version` are decimal strings of the raw IDs and `device_id` is the numeric model ID.
