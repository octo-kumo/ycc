// The bridge: neither scene nor ui imports the other. One ordered draw
// queue per stage. A surface owns widget state; a layer owns its GPU pixels.
import std.ui;
import std.scene;
import std.spatial as s;
import std.gfx;
import std.window;
import quality;
import composition from "./composition.y";
import input from "./input.y";

export {
    Error, Stage, open, headless, attach, close, layout, viewport, feed, view,
    panel, unpanel, orbit, focus, captured, redraw, step, run,
    animate, stop_animation, on_event, on_key, viewport_point, preview,
    resolution, adaptive, render_scale, render_us
};

type Error = gfx.Error
def err(code: str, message: str) -> Error { { code, message } }

type Port = {
    camera: scene.CameraNode, key: long, view: scene.View?, implicit: bool, forward: bool,
    bounds: ui.Bounds?, revision: long
}
type Layer = {
    surface: ui.Surface, texture: gfx.Texture, ports: [Port], adaptive: bool,
    frame: long, revision: long, visiting: bool, done: bool
}
type Screen = { mesh: scene.MeshNode, layer: Layer, previous: scene.Material?, applied: scene.Material }
type Orbit = { camera: scene.CameraNode, target: s.Vec3, min_radius: float, max_radius: float }
type Link = { port: Port, hit: scene.Hit, layer: Layer }
type Pointer = {
    focus: Layer?, focus_path: [Link], hover: Layer?, pressed: Layer?, path: [Link], button: long,
    orbit: Orbit?, x: float, y: float
}

/** A composited window. Set `depth` to bound nested forwarding and view
production. `output` is borrowed and changes on successful redraws. */
type Stage = {
    window: window.Window, device: gfx.Device, renderer: scene.Renderer, compositor: ui.Compositor, output: gfx.Texture,
    root: Layer, panels: [Screen], layers: [Layer], controls: [Orbit], pointer: Pointer,
    active: Layer?, depth: long, frames: long, panel_draws: long, feedbacks: long,
    last_time: long, owned: bool, closed: bool, busy: bool,
    quality: quality.Controller, scene_scale: float,
    period: long, frame_fn: (long) -> void, observe: (window.Event) -> void, shortcut: (window.Event) -> bool
}
let stages: [Stage] = []

def bound_elsewhere(stage: Stage, mesh: scene.MeshNode, surface: ui.Surface) -> bool {
    for other in stages {
        if other == stage { continue }
        if surface == other.root.surface || other.panels.some(p => p.layer.surface == surface || p.mesh == mesh) { return true }
    }
    false
}

/** Attach a borrowed window and device. They must be presentation-compatible
unless the window is headless. Close the stage before closing either owner. */
def attach(win: window.Window, device: gfx.Device) -> Result<Stage, Error> {
    if !win.alive() { fail err("closed", "window closed") }
    if !win.is_headless() {
        // GLX/EGL and Xlib surfaces share a display and visual. WGL owns
        // a DC per HWND and checks the pixel format at first presentation.
        // A page has one window, so its handle alone identifies the canvas.
        let compatible = target.os == "windows" || target.os == "web" ? win.native_handle() != 0
            : device.native == win.x_display() && device.visual == win.visual_id()
        if !device.native || !compatible { fail err("device", "window is not compatible with this device") }
    }
    let shared: ui.Compositor? = none
    for other in stages {
        if other.window == win { fail err("window", "window already has a stage") }
        if other.owned && other.device == device { fail err("device", "share a caller-owned device between stages") }
        if other.device == device { shared = some(other.compositor) }
    }
    let r = try scene.renderer(device)
    let target = try device.render_target(win.width(), win.height()) catch { Error e => { r.close(); fail e } }
    if !shared {
        let fresh = try ui.compositor(device) catch { Error e => { target.close(); r.close(); fail e } }
        shared = some(fresh)
    }
    let surface = ui.surface(() => {}, win.logical_width(), win.logical_height(), pad: 0, gap: 0)
    let root: Layer = { surface, texture: target, ports: [], adaptive: false, frame: 0, revision: 0, visiting: false, done: false }
    let pointer: Pointer = { focus: some(root), focus_path: [], hover: none, pressed: none, path: [], button: 0, orbit: none, x: 0, y: 0 }
    let stage: Stage = { window: win, device, renderer: r, compositor: shared!, output: target, root, pointer,
        panels: [], layers: [], controls: [], active: none, depth: 8, frames: 0, panel_draws: 0, feedbacks: 0,
        last_time: clock_us(), owned: false, closed: false, busy: false,
        quality: quality.controller(!win.is_headless()), scene_scale: 1.0,
        period: 0, frame_fn: elapsed => {}, observe: event => {}, shortcut: event => false }
    stages += stage
    win.invalidate()
    stage
}

def own(result: Result<window.Window, window.Error>, backend: str, adapter: long, profile: gfx.Profile?) -> Result<Stage, Error> {
    let win = try result catch { window.Error e => { fail err("window", e.message) } }
    let require = win.is_headless() ? "" : "present"
    let device = try (profile ? gfx.open(win, backend, require, adapter, profile!) : gfx.open(win, backend, require, adapter))
        catch { Error e => { win.close(); fail e } }
    let stage = try attach(win, device) catch { Error e => { device.close(); win.close(); fail e } }
    stage.owned = true
    stage
}

/** Open a native presentation window. Scale uses 64 units per logical pixel;
zero selects desktop DPI. */
def open(title: str, width: long, height: long, scale = 0, backend = "auto", adapter = -1, profile?: gfx.Profile) -> Result<Stage, Error> {
    own(window.open(title, width, height, scale), backend, adapter, profile)
}
/** A real offscreen GPU target with an injectable, simulated window. */
def headless(width: long, height: long, scale = 64, backend = "auto", adapter = -1, profile?: gfx.Profile) -> Result<Stage, Error> {
    own(window.headless(width, height, scale), backend, adapter, profile)
}

/** Set the outer immediate-mode description. Use stage.viewport inside it. */
def (stage: Stage) layout(body: () -> void) -> void {
    stage.root.surface.body = body
    stage.redraw()
}

/** Set the starting and maximum scale of outer implicit camera views.
Adapt to the animation period between minimum and scale (fractions in
(0, 1]); pass adaptive: false to lock the scale. UI and feeds stay native. */
def (stage: Stage) resolution(scale = 1.0, adaptive = true, minimum = 0.60) -> void {
    stage.quality = quality.controller(adaptive, scale, minimum)
    stage.scene_scale = scale
    stage.redraw()
}

/** Enabled by default for real windows. Only acts during animation. */
def (stage: Stage) adaptive() -> bool { stage.quality.adaptive }
/** Linear resolution fraction applied at layout, before pixel rounding. */
def (stage: Stage) render_scale() -> float { stage.scene_scale }
/** Last paint's wall microseconds, zero without a fresh outer implicit
camera frame. Excludes simulation, layout, presentation and idle time. */
def (stage: Stage) render_us() -> long { stage.quality.render_us }

/** Schedule an application update each live turn, after input and before
composition. Unlike a layout, this runs once even with several cameras or
a resize. The argument is elapsed microseconds. `fps` sets an idle wakeup
cadence; input and platform presentation can change the actual frame rate. */
def (stage: Stage) animate(frame: (long) -> void, fps = 60) -> void {
    assert fps > 0 && fps <= 1000, "invalid presentation rate"
    stage.period = 1000000 / fps
    stage.quality.reset()
    stage.frame_fn = frame
    stage.last_time = clock_us()
    stage.window.invalidate()
}

/** Return to rendering on demand. Does not affect UI timers or input. */
def (stage: Stage) stop_animation() -> void {
    stage.period = 0
    stage.frame_fn = elapsed => {}
    stage.quality.scale = stage.quality.ceiling
    if stage.scene_scale != stage.quality.ceiling { stage.redraw() }
}

/** Observe each raw window event before normal input routing. For pointer
events, viewport_point accounts for scale, clipping and overlaid controls. */
def (stage: Stage) on_event(handler: (window.Event) -> void) -> void {
    stage.observe = handler
}

/** Handle key edges after on_event. Return true to withhold this edge from
the focused widget, e.g. reserve Space for pause instead of also pressing
the last button. Text commits are separate; check focus().typing_text()
when an application shortcut should yield to a text field. */
def (stage: Stage) on_key(handler: (window.Event) -> bool) -> void {
    stage.shortcut = handler
}

/** Wake this window after changing state from outside its UI. */
def (stage: Stage) redraw() -> void {
    if stage.closed { return }
    stage.root.surface.redraw()
    stage.window.invalidate()
}

def (stage: Stage) close() -> void {
    if stage.closed { return }
    stage.closed = true
    for i in 0..stages.length { if stages[i] == stage { stages.remove(i); break } }
    cancel_pointer(stage)
    while stage.panels.length { stage.unpanel(stage.panels[0].mesh) }
    stage.stop_animation()
    stage.observe = event => {}
    stage.shortcut = event => false
    stage.root.surface.close()
    stage.root.ports = []
    stage.controls = []
    stage.output.close()
    stage.renderer.close()
    let d = stage.device
    if !stages.some(other => other.device == d) { stage.compositor.close() }
    if stage.owned { d.close(); stage.window.close(); }
}

// A pending animation gets another frame; a timer need not keep the GPU up.
def schedule(win: window.Window, surface: ui.Surface) -> void {
    let delay = surface.wake_in()
    if delay >= 0 { win.invalidate_after(delay == 0 ? 16 : (delay + 999) / 1000) }
}

/** Consume queued window events and update dependencies once, without
waiting. The managed loop calls this too. Returns true for a new output. */
def (stage: Stage) step(elapsed_us = 0) -> Result<bool, Error> {
    let w = stage.window
    if stage.closed || !w.alive() { fail err("closed", "stage or window closed") }
    if stage.busy { fail err("busy", "cannot reenter a stage") }
    stage.busy = true
    defer { stage.busy = false; }
    let started = clock_us()
    try stage.device.make_current()
    validate_pointer(stage)
    let expose = false
    let next = w.poll()
    while next != none {
        let e = next!
        if e.kind == window.EXPOSE { expose = true }
        if e.kind == window.RESIZE || e.kind == window.SUSPEND { stage.quality.reset() }
        // The first pointer event can be queued before the first paint.
        // Lay out the UI path without drawing or advancing any clocks.
        if !stage.frames && !stage.root.surface.frames_drawn() && e.kind in [window.MOVE, window.BUTTON, window.WHEEL] {
            try layout_layers(stage, 0)
        }
        stage.observe(e)
        if stage.closed || !w.alive() { return false }
        let handled = e.kind == window.KEY && stage.shortcut(e)
        if stage.closed || !w.alive() { return false }
        if !handled { try dispatch(stage, e) }
        next = w.poll()
    }
    if w.suspended || w.close_requested { return false }
    if stage.period > 0 {
        stage.frame_fn(max(0, elapsed_us))
        if stage.closed || !w.alive() || w.suspended { return false }
        stage.root.surface.redraw()
    }
    let changed = try compose(stage, max(0, elapsed_us))
    if changed { stage.frames++ }
    if !w.is_headless() && (changed || expose) { try stage.device.present(stage.output, w) }
    let cursor = (stage.pointer.hover ?? stage.root).surface.cursor()
    if cursor < window.ARROW || cursor > window.IBEAM { cursor = window.ARROW }
    if cursor != w.cursor {
        if let { error: e } = w.set_cursor(cursor) { fail err("window", e.message) }
    }
    schedule(w, stage.root.surface)
    for layer in stage.layers { schedule(w, layer.surface) }
    if stage.period > 0 {
        let remaining = stage.period - (clock_us() - started)
        w.invalidate_after(max(0, remaining + 500) / 1000)
    }
    changed
}

/** Open a fitted, orbitable scene. The caller keeps the world and camera.
For a custom layout, use camera.fit and stage.orbit separately. */
def preview(camera: scene.CameraNode, title = "Preview", width = 960, height = 600, backend = "auto", adapter = -1, profile?: gfx.Profile) -> Result<void, Error> {
    let stage = try own(window.open(title, width, height), backend, adapter, profile)
    defer stage.close()
    let center = try camera.fit(aspect: (width as float) / (height as float))
    stage.orbit(camera, center, max_radius: max(1000.0, camera.camera.far))
    stage.layout(() => { stage.viewport(camera) })
    try run()
}

/** Drive all registered stages on this window thread. For programs mixing
other window owners use window.run with stage.step instead. */
def run() -> Result<void, Error> {
    let error: Error? = none
    window.run(w => {
        for stage in stages {
            if stage.window != w { continue }
            let now = clock_us()
            if let { error: e } = stage.step(now - stage.last_time) {
                if !error { error = some(e) }
                w.close()
            }
            stage.last_time = now
            break
        }
    })
    if let some(e) = error { fail e }
}
