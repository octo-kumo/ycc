// Drive a single simulation independently of two views and UI re-layout.
import std.scene;
import std.viewport;
import std.ui;
import std.window;
import std.game;

def exercise() -> Result<void, viewport.Error> {
    let stage = try viewport.headless(400, 240, scale: 128)
    defer stage.close()
    let w = new scene.World()
    let c = w.add(new scene.Camera())
    let box = w.mesh(scene.box())
    stage.orbit(c, try c.fit(aspect: 5.0 / 3.0))
    let clock = new game.Clock(20)
    let steps = 0
    let frames = 0
    let events = 0
    let ui_clicks = 0
    let hits = 0
    stage.layout(() => {
        stage.viewport(c, key: 1, forward: false)
        stage.viewport(c, 80, 80, key: 2).at(316, 4)
        ui.column(() => { ui.text("Overlay").w(80).h(40) }).at(160, 100).pass_through()
        if ui.button("Action").w(104).h(52).at(8, 8).clicked() { ui_clicks++ }
    })
    stage.on_event(e => {
        if e.kind == window.BUTTON && e.d != 0 {
            events++
            if let some(p) = stage.viewport_point(e.a, e.b) {
                let t = stage.view()!.texture
                if let some(hit) = c.pick(p.x, p.y, t.w, t.h) {
                    assert hit.mesh == box && hit.instance == -1
                    hits++
                }
            }
        }
    })
    stage.animate(us => {
        frames++
        clock.advance(us, () => { steps++; box.euler.y += 0.1; })
    })
    for down in [1, 0] { assert stage.window.send(window.BUTTON, 400, 240, window.LEFT, down) }
    assert try stage.step(125000)
    assert hits == 1 && events == 1 && frames == 1 && steps == 2 && clock.alpha == 0.5
    assert stage.view(1)!.frames == 1 && stage.view(2)!.frames == 1
    assert !stage.viewport_point(740, 45) && stage.viewport_point(740, 45, key: 2) != none
    for down in [1, 0] { assert stage.window.send(window.BUTTON, 50, 45, window.LEFT, down) }
    assert try stage.step(25000)
    assert hits == 1 && events == 2 && ui_clicks == 1 && frames == 2 && steps == 3
    clock.paused = true
    assert stage.window.send(window.RESIZE, 480, 360, 96)
    assert try stage.step(100000)
    assert frames == 3 && steps == 3 && stage.view(1)!.texture.w == 480
    stage.stop_animation()
    let _ = try stage.step(100000)
    assert frames == 3 && !stage.device.readbacks
    let shortcuts = 0
    stage.on_key(e => {
        assert e.kind == window.KEY
        if e.a != 32 { return false }
        if e.b { shortcuts++ }
        true
    })
    for key in [32, 13] {
        for down in [1, 0] { assert stage.window.send(window.KEY, key, down) }
        let _ = try stage.step()
        assert shortcuts == 1 && ui_clicks == (key == 32 ? 1 : 2)
    }
    println("event routing and fixed updates independent of views ok")
}
if let { error: e } = exercise() { eprintln(e.message); exit(1) }
