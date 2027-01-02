import std.scene;
import std.ui;
import std.window;
import std.utf8;
import std.math;
import std.spatial as s;

/** Enable an orbit controller for background drags and the wheel. A control
on a physical screen gets first refusal. No camera moves by default. */
def (stage: Stage) orbit(camera: scene.CameraNode, target: s.Vec3, min_radius = 0.15, max_radius = 1000.0) -> void {
    assert min_radius > 0 && max_radius >= min_radius, "invalid orbit range"
    let controller: Orbit = { camera, target, min_radius, max_radius }
    for i in 0..stage.controls.length {
        if stage.controls[i].camera == camera { stage.controls[i] = controller; return }
    }
    stage.controls += controller
}

def adjust(ctrl: Orbit, dx: float, dy: float, zoom: float) -> Result<void, Error> {
    let v = ctrl.camera.node.world_position - ctrl.target
    let d = v.length()
    if d <= 0 { fail err("orbit", "orbit target coincides with camera") }
    let radius = clamp(d * math.exp(zoom), ctrl.min_radius, ctrl.max_radius)
    let pitch = clamp(math.asin(clamp(v.y / d, -1.0, 1.0)) + dy * 0.006, -1.52, 1.52)
    let yaw = math.atan2(v.x, v.z) - dx * 0.006
    let offset = s.vec3(math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch))
    try ctrl.camera.node.move_to(ctrl.target + offset * radius)
    try ctrl.camera.look_at(ctrl.target)
}

/** UI destination of keyboard and committed text input. */
def (stage: Stage) focus() -> ui.Surface? {
    if let some(layer) = stage.pointer.focus { return some(layer.surface) }
    none
}
/** Pointer stream is reserved for one UI path or an active orbit gesture. */
def (stage: Stage) captured() -> bool { stage.pointer.button != 0 }

def focus_layer(ptr: Pointer, layer: Layer) -> void {
    if let some(old) = ptr.focus {
        if old == layer { return }
        old.surface.send_focus(false)
    }
    ptr.focus = some(layer)
    ptr.focus_path = []
    layer.surface.send_focus(true)
}
def hover_layer(ptr: Pointer, layer: Layer) -> void {
    if let some(old) = ptr.hover {
        if old == layer { return }
        old.surface.send_move(-1, -1)
    }
    ptr.hover = some(layer)
}
def release_pointer(ptr: Pointer) -> void {
    ptr.path = []
    ptr.button = 0
    ptr.orbit = none
    ptr.pressed = none
}
def cancel_pointer(stage: Stage) -> void {
    let ptr = stage.pointer
    if let some(layer) = ptr.focus { layer.surface.send_focus(false) }
    if let some(layer) = ptr.hover { layer.surface.send_move(-1, -1) }
    ptr.focus = none
    ptr.focus_path = []
    ptr.hover = none
    release_pointer(ptr)
}

// The layout rectangle is NOT the clipped rectangle. Use the clip only to
// decide acceptance; stretching the UV mapping into the clip distorts picks.
def port_point(port: Port, point: s.Vec2) -> s.Vec2 {
    let b = port.bounds!
    let t = port.view!.texture
    s.vec2((point.x - (b.x as float)) * (t.w as float) / (b.w as float),
           (point.y - (b.y as float)) * (t.h as float) / (b.h as float))
}

def logical_point(stage: Stage, x: long, y: long) -> s.Vec2 {
    let w = stage.window
    let ui_root = stage.root.surface
    s.vec2(((x as float) + 0.5) * (ui_root.width() as float) / (w.width() as float),
           ((y as float) + 0.5) * (ui_root.height() as float) / (w.height() as float))
}

/** Map a drawable pixel to the last laid-out outer viewport's texture.
Returns none when outside, occluded by a UI control, or not yet laid out. */
def (stage: Stage) viewport_point(x: long, y: long, key = 1) -> s.Vec2? {
    if stage.closed { return none }
    let port = find_port(stage.root, key)
    if !port || !port!.view || !port!.bounds { return none }
    let p = logical_point(stage, x, y)
    if !stage.root.surface.accepts(key, math.floor(p.x) as long, math.floor(p.y) as long) { return none }
    some(port_point(port!, p))
}

def ui_point(layer: Layer, uv: s.Vec2, clamp_edges: bool) -> s.Vec2 {
    let w = layer.surface.width() as float
    let h = layer.surface.height() as float
    let x = uv.x * w
    let y = (1 - uv.y) * h
    if !clamp_edges { return s.vec2(x, y) }
    s.vec2(clamp(x, 0.0, w - 0.001), clamp(y, 0.0, h - 0.001))
}
type Route = { layer: Layer, point: s.Vec2, path: [Link], orbit: Orbit? }

def screen_for(stage: Stage, hit: scene.Hit) -> Layer? {
    for scr in stage.panels {
        if scr.mesh == hit.mesh && scr.mesh.material == scr.applied { return some(scr.layer) }
    }
    none
}

// Keep the keyboard route after pointer-up, but never send text through
// a detached, hidden or repurposed viewport. Captures survive occlusion.
def validate_pointer(stage: Stage) -> void {
    let ptr = stage.pointer
    if ptr.focus_path.length > clamp(stage.depth, 0, 32) { cancel_pointer(stage); return }
    for link in ptr.focus_path {
        let p = link.port
        let m = link.hit.mesh
        if !p.view || !p.bounds || !p.forward || !p.camera.node.alive || p.camera.node.world != m.node.world ||
           !m.node.active() || !m.blocks || m.mesh.geometry != link.hit.geometry || !screen_for(stage, link.hit) {
            cancel_pointer(stage)
            return
        }
    }
}

def route(stage: Stage, point: s.Vec2) -> Route {
    let layer = stage.root
    let seen = [layer]
    let path: [Link] = []
    let orbit: Orbit? = none
    while true {
        let next: Link? = none
        for port in layer.ports {
            if !port.view || !port.bounds || !port.forward { continue }
            if !layer.surface.accepts(port.key, math.floor(point.x) as long, math.floor(point.y) as long) { continue }
            let p = port_point(port, point)
            let t = port.view!.texture
            let hit = port.camera.pick(p.x, p.y, t.w, t.h)
            if let some(h) = hit {
                if let some(dest) = screen_for(stage, h) {
                    if !(dest in seen) && path.length < clamp(stage.depth, 0, 32) {
                        let link: Link = { port, hit: h, layer: dest }
                        next = some(link)
                    }
                    break
                }
            }
            for ctrl in stage.controls { if ctrl.camera == port.camera { orbit = some(ctrl); break } }
            break
        }
        if !next { break }
        let link = next!
        path += link
        layer = link.layer
        seen += layer
        point = ui_point(layer, link.hit.uv, true)
    }
    { layer, point, path, orbit }
}

// Captured moves and release must not get re-routed to the frontmost object
// or a different viewport, even outside the original clip and UV rectangle.
def follow(stage: Stage, point: s.Vec2) -> s.Vec2? {
    for link in stage.pointer.path {
        let p = link.port
        if !p.view || !p.bounds || !p.forward || screen_for(stage, link.hit) == none { return none }
        let t = p.view!.texture
        let q = port_point(p, point)
        let ray = p.camera.ray(q.x, q.y, t.w, t.h)
        if !ray { return none }
        let uv = link.hit.drag_uv(ray!)
        if !uv { return none }
        point = ui_point(link.layer, uv!, false)
    }
    some(point)
}

def coordinate(x: float) -> long { math.floor(clamp(x, -1000000.0, 1000000.0)) as long }

def pointer_event(stage: Stage, event: window.Event) -> Result<void, Error> {
    let ptr = stage.pointer
    let point = logical_point(stage, event.a, event.b)
    let down = event.kind == window.BUTTON && event.d != 0
    let up = event.kind == window.BUTTON && event.d == 0
    if ptr.button != 0 {
        if down || (up && ptr.button != event.c) { return; }
        if let some(ctrl) = ptr.orbit {
            if event.kind == window.MOVE { try adjust(ctrl, point.x - ptr.x, point.y - ptr.y, 0) }
            ptr.x = point.x
            ptr.y = point.y
        } else if let some(layer) = ptr.pressed {
            let q = follow(stage, point)
            if !q { cancel_pointer(stage); return; }
            let x = coordinate(q!.x)
            let y = coordinate(q!.y)
            if up { layer.surface.send_release(x, y, event.c == window.RIGHT) }
            else if event.kind == window.MOVE { layer.surface.send_move(x, y) }
        }
        if up { release_pointer(ptr) }
        return;
    }
    if up { return; }
    let target = route(stage, point)
    let x = coordinate(target.point.x)
    let y = coordinate(target.point.y)
    let surface = target.layer.surface
    hover_layer(ptr, target.layer)
    if down {
        focus_layer(ptr, target.layer)
        ptr.focus_path = target.path
        ptr.path = target.path
        ptr.button = event.c
        if target.orbit != none {
            ptr.orbit = target.orbit
            ptr.x = point.x
            ptr.y = point.y
        } else {
            ptr.pressed = some(target.layer)
            surface.send_press(x, y, event.c == window.RIGHT)
        }
    } else if event.kind == window.WHEEL {
        if let some(ctrl) = target.orbit { try adjust(ctrl, 0, 0, -(event.d as float) / 24000.0) }
        else { surface.send_scroll(x, y, event.c / 64, event.d / 64) }
    } else { surface.send_move(x, y) }
}

def dispatch(stage: Stage, e: window.Event) -> Result<void, Error> {
    if e.kind in [window.MOVE, window.BUTTON, window.WHEEL] { try pointer_event(stage, e) }
    else if e.kind == window.FOCUS {
        if !e.a { cancel_pointer(stage) } else { focus_layer(stage.pointer, stage.root) }
    } else if e.kind == window.CLOSE || (e.kind == window.SUSPEND && e.a != 0) { cancel_pointer(stage) }
    else if let some(layer) = stage.pointer.focus {
        if e.kind == window.KEY { layer.surface.send_vk(e.a, e.b != 0, e.c, e.d != 0) }
        else if e.kind == window.TEXT { layer.surface.send_text(utf8.chr(e.a)) }
    }
}
