import std.ui;
import std.gfx;
import std.scene;
import std.spatial as s;
import std.math;
import quality;

// Render each surface at most once per turn, regardless of how many
// physical meshes display it. Widget layout always stays in logical units.
def new_layer(d: gfx.Device, surface: ui.Surface, adaptive: bool) -> Result<Layer, Error> {
    let texture = try d.render_target(surface.width(), surface.height())
    if let { error: e } = texture.linear() { texture.close(); fail e }
    let layer: Layer = { surface, texture, adaptive, ports: [], frame: 0, revision: 0, visiting: false, done: false }
    layer
}

/** Display an existing UI on any UV mesh. A second placement of the same
surface shares both the pixels and the state. Unlit preserves display RGB;
set unlit false for a printed or surface-lit material. */
def (stage: Stage) panel(mesh: scene.MeshNode, surface: ui.Surface, emission = 0.5, unlit = true, adaptive = true) -> Result<void, Error> {
    if stage.closed || !mesh.node.alive || surface.width() == 0 { fail err("closed", "cannot bind a closed screen") }
    if stage.busy { fail err("busy", "bind screens between frames") }
    if surface == stage.root.surface { fail err("feedback", "cannot bind the stage root as a panel") }
    if bound_elsewhere(stage, mesh, surface) { fail err("panel", "surface or mesh already bound to another stage") }
    let found: Layer? = none
    for scr in stage.panels {
        if scr.mesh == mesh { fail err("panel", "mesh already displays a surface; unpanel it first") }
        if scr.layer.surface == surface { found = some(scr.layer) }
    }
    if !found {
        let layer = try new_layer(stage.device, surface, adaptive)
        stage.layers += layer
        found = some(layer)
    }
    let layer = found!
    if adaptive != layer.adaptive { fail err("panel", "a shared surface has one raster policy") }
    let applied = new scene.Material(texture: layer.texture, emission: emission, unlit: unlit)
    stage.panels += { mesh, layer, previous: mesh.own_material, applied }
    mesh.material = applied
    stage.redraw()
}

def release_port(port: Port) -> void {
    if port.implicit && port.view != none { port.view!.close() }
    port.view = none
    port.bounds = none
    port.revision = 0
}
/** Stop displaying a panel, restoring its prior material override. The UI
itself belongs to the caller and can be placed again. */
def (stage: Stage) unpanel(mesh: scene.MeshNode) -> void {
    for i in 0..stage.panels.length {
        let scr = stage.panels[i]
        if scr.mesh != mesh { continue }
        let layer = scr.layer
        if mesh.material == scr.applied { mesh.own_material = scr.previous }
        stage.panels.remove(i)
        if stage.pointer.focus_path.some(link => link.hit.mesh == mesh) { cancel_pointer(stage) }
        if !stage.panels.some(p => p.layer == layer) {
            if let some(hover) = stage.pointer.hover {
                if hover == layer { hover.surface.send_move(-1, -1); stage.pointer.hover = none }
            }
            for port in layer.ports { release_port(port) }
            layer.texture.close()
            for j in 0..stage.layers.length { if stage.layers[j] == layer { stage.layers.remove(j); break } }
        }
        stage.redraw()
        return
    }
}

def find_port(layer: Layer, key: long) -> Port? {
    for p in layer.ports { if p.key == key { return some(p) } }
    none
}
def element(stage: Stage, c: scene.CameraNode, explicit: scene.View?, width: long, height: long, key: long, forward: bool) -> ui.El {
    assert stage.active != none, "viewport must be called inside a stage or panel description"
    let layer = stage.active!
    let item = find_port(layer, key)
    if !item {
        let p: Port = { camera: c, key, view: explicit, implicit: explicit == none, forward,
            bounds: none, revision: 0 }
        layer.ports += p
        item = some(p)
    }
    let p = item!
    if p.camera != c || p.implicit != (explicit == none) || (explicit != none && p.view != explicit) {
        release_port(p)
        p.camera = c
        p.implicit = explicit == none
        p.view = explicit
    }
    p.forward = forward
    let w = max(1, width)
    let h = max(1, height)
    let el = p.view ? ui.texture(p.view!.texture, w, h, key) : ui.texture(w: w, h: h, key: key)
    if width <= 0 { el.wide() }
    if height <= 0 { el.tall() }
    el
}

/** Place a camera inside the current layout. A key identifies a persistent
view in this UI context. Omit a dimension to grow into the available space. */
def (stage: Stage) viewport(camera: scene.CameraNode, width = 0, height = 0, key = 1, forward = true) -> ui.El {
    element(stage, camera, none, width, height, key, forward)
}
/** Display an explicit, caller-sized view. Feeds do not forward input by default. */
def (stage: Stage) feed(view: scene.View, width = 0, height = 0, key = 1, forward = false) -> ui.El {
    element(stage, view.camera, some(view), width, height, key, forward)
}
/** The last laid-out view in the outer UI, borrowed until its key disappears. */
def (stage: Stage) view(key = 1) -> scene.View? {
    if let some(p) = find_port(stage.root, key) { return p.view }
    none
}

// On first layout a viewport is a placeholder. Record again after creating
// its view. Subsequent resizes update the handle, not the widget description.
def describe(stage: Stage, layer: Layer, elapsed: long) -> Result<void, Error> {
    stage.active = some(layer)
    defer { stage.active = none; }
    let ui_root = layer.surface
    layer.done = false
    layer.visiting = false
    for pass in 0..4 {
        ui_root.update(pass == 0 ? elapsed : 0)
        if !ui_root.width() { fail err("closed", "UI surface closed") }
        if layer == stage.root { stage.scene_scale = stage.quality.scale }
        let replace = false
        let i = layer.ports.length
        while i > 0 {
            i--
            let p = layer.ports[i]
            p.bounds = ui_root.bounds(p.key)
            if !p.bounds {
                release_port(p)
                layer.ports.remove(i)
                continue
            }
            let b = p.bounds!
            let w = max(1, (b.w * layer.texture.w + ui_root.width() / 2) / ui_root.width())
            let h = max(1, (b.h * layer.texture.h + ui_root.height() / 2) / ui_root.height())
            // Panels already follow projected pixel coverage. Applying the
            // outer scale again at each nesting level would compound it.
            if layer == stage.root && p.implicit {
                w = max(1, ((w as float) * stage.scene_scale + 0.5) as long)
                h = max(1, ((h as float) * stage.scene_scale + 0.5) as long)
                if !p.view || p.view!.texture.w != w || p.view!.texture.h != h { stage.quality.settle() }
            }
            if !p.view {
                let v = try stage.renderer.view(p.camera, w, h)
                p.view = some(v)
                replace = true
            } else if p.implicit { try p.view!.resize(w, h) }
            let t = p.view!.texture
            if t.closed || t.device != stage.device { fail err("device", "viewport requires a live texture on this device") }
        }
        if !replace { return; }
        ui_root.redraw()
    }
    fail err("layout", "viewport did not stabilize; use unique, stable keys")
}

// Quantize the largest projected demand of every consumer. Hysteresis
// avoids oscillation near a step. Never change the widget coordinate system.
def coverage(port: Port, screen: Screen) -> float {
    let mesh = screen.mesh
    if port.camera.node.world != mesh.node.world || !mesh.node.active() || !port.view { return 0 }
    let v = port.view!.texture
    let g = mesh.mesh.geometry
    let model = mesh.node.matrix()
    let lo = s.vec2(1e20, 1e20)
    let hi = s.vec2(-1e20, -1e20)
    for i in 0..8 {
        let point = s.vec3((i & 1) == 0 ? g.lower.x : g.upper.x,
            (i & 2) == 0 ? g.lower.y : g.upper.y, (i & 4) == 0 ? g.lower.z : g.upper.z)
        if let some(q) = port.camera.project(model.point(point), v.w, v.h) {
            lo = s.vec2(min(lo.x, q.x), min(lo.y, q.y))
            hi = s.vec2(max(hi.x, q.x), max(hi.y, q.y))
        }
    }
    if hi.x < 0 || hi.y < 0 || lo.x > v.w as float || lo.y > v.h as float { return 0 }
    let panel = screen.layer.surface
    max((hi.x - lo.x) / (panel.width() as float), (hi.y - lo.y) / (panel.height() as float))
}

def raster_size(stage: Stage, layer: Layer) -> Result<void, Error> {
    let pixels = layer.texture
    let width = layer.surface.width()
    let height = layer.surface.height()
    if !width || !height { fail err("closed", "panel UI closed") }
    let scale = 64
    if layer.adaptive {
        let need = 0.0
        for screen in stage.panels {
            if screen.layer != layer { continue }
            for p in stage.root.ports { need = max(need, coverage(p, screen)) }
            for other in stage.layers {
                for p in other.ports { need = max(need, coverage(p, screen)) }
            }
        }
        let current = (pixels.w * 64 + width / 2) / width
        let desired = clamp((math.ceil(need * 2.4) as long) * 32, 32, 192)
        scale = desired
        if current in [32, 64, 96, 128, 160, 192] && abs(need * 76.8 - (current as float) + 16) < 20 { scale = current }
        scale = min(scale, stage.device.max_size * 64 / max(width, height))
    }
    try pixels.resize(max(1, width * scale / 64), max(1, height * scale / 64))
}

type Consumer = { view: scene.View, ready: bool, updated: bool }
type Feedback = { view: scene.View, input: gfx.Texture }
type Turn = { views: [Consumer], feedback: [Feedback], delayed: [Port], rendered: bool }

// UI and scene views are both producers. Resolve each once; a back edge
// uses the last completed texture (transparent initially). Record which
// late writes are feedback, so they don't make a static graph run forever.
def paint(stage: Stage, turn: Turn, layer: Layer, depth: long) -> Result<bool, Error> {
    if layer.done { return false }
    layer.visiting = true
    let changed = layer.frame != layer.surface.frames_drawn() || layer.revision != layer.texture.revision
    for p in layer.ports {
        if !p.view { continue }
        let v = p.view!
        let seen = false
        let updated = false
        for consumer in turn.views {
            if consumer.view != v { continue }
            seen = true
            updated = consumer.updated
            if !consumer.ready { turn.delayed += p; stage.feedbacks++ }
            break
        }
        if !seen {
            let consumer: Consumer = { view: v, ready: false, updated: false }
            turn.views += consumer
            for screen in stage.panels {
                if screen.mesh.node.world != v.camera.node.world || !screen.mesh.node.active() || screen.mesh.material != screen.applied { continue }
                let child = screen.layer
                if child.done { continue }
                if child.visiting || depth >= clamp(stage.depth, 0, 32) {
                    turn.feedback += { view: v, input: child.texture }
                    stage.feedbacks++
                } else {
                    let _ = try self(stage, turn, child, depth + 1)
                }
            }
            updated = try v.update()
            consumer.updated = updated
            consumer.ready = true
        }
        // A feed can have requested this same camera texture first.
        if updated && p.implicit && layer == stage.root { turn.rendered = true }
        if v.texture.revision != p.revision { p.revision = v.texture.revision; changed = true }
    }
    if changed {
        let t = layer.texture
        try layer.surface.render_into(stage.compositor, t)
        layer.frame = layer.surface.frames_drawn()
        layer.revision = t.revision
        if layer != stage.root { stage.panel_draws++ }
    }
    layer.visiting = false
    layer.done = true
    changed
}

def layout_layers(stage: Stage, elapsed: long) -> Result<void, Error> {
    let win = stage.window
    stage.root.surface.resize(win.logical_width(), win.logical_height())
    try stage.output.resize(win.width(), win.height())
    for layer in stage.layers {
        // A disconnected panel may go unpainted indefinitely. Wake the outer
        // UI on a new description, not on an outstanding texture write.
        let before = layer.surface.frames_drawn()
        try describe(stage, layer, elapsed)
        if before != layer.surface.frames_drawn() { stage.root.surface.redraw() }
    }
    try describe(stage, stage.root, elapsed)
    for layer in stage.layers {
        let prior = layer.texture.name
        try raster_size(stage, layer)
        if prior != layer.texture.name && layer.ports.length { try describe(stage, layer, 0) }
    }
    validate_pointer(stage)
}

def compose(stage: Stage, elapsed: long) -> Result<bool, Error> {
    try layout_layers(stage, elapsed)
    let turn: Turn = { views: [], feedback: [], delayed: [], rendered: false }
    let start = clock_us()
    let changed = try paint(stage, turn, stage.root, 0)
    // An asynchronous driver returns before the GPU has drawn. Adapt to the
    // slower of the two, and to no more frames than the display can show.
    let d = stage.device
    let period = stage.period ? max(stage.period, d.refresh_us) : 0
    stage.quality.sample(max(max(0, clock_us() - start), d.gpu_us), period, turn.rendered)
    for edge in turn.feedback { edge.view.accept_feedback(edge.input) }
    for p in turn.delayed { p.revision = p.view!.texture.revision }
    changed
}
