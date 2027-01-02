// Replay the actual canvas queue into shader inputs without a graphics device.
import std.ui;
import { activate, current, count } from "../std/ui/ui_paint.y";
import { encode } from "../std/ui/ui_raster.y";

test canvas_replay {
    let clicks = 0
    let hovered = false
    let opacity = 50
    let panel = ui.surface(() => {
        ui.reduce_motion()
        let target = ui.texture(w: 120, h: 80, key: 35)
        if target.clicked() { clicks++ }
        hovered = target.hovered()
        ui.canvas(70, c => {
            // Force growth of both the recording and paint buffers.
            for i in 0..2048 {
                let color = (((i + 211) & 255) << 24) | 0x2d2035
                c.rect((i % 100) as float - 1.2, 4, 33.4, 5, color, 2.1)
            }
            c.ring(12, 12, 5, 0xff223344, width: 2, from: 0.25, turn: 0.75)
        }, wide: 110).at(5, 3).opacity(opacity).pass_through()
    }, 120, 80, pad: 0, gap: 0)
    defer panel.close()
    assert panel.update() && panel.accepts(35, 12, 9)
    let previous = current()
    defer activate(previous)
    activate(panel.context!.quads)
    assert count() == 2049
    let data: [f32] = []
    encode(data, 0, count())
    assert data.length == 2049 * 33
    // Translated 26.6 geometry, whole-pixel clip, two equal RGBA fills,
    // zero border, all four radii and no stale parameters.
    let fill = [45f / 255f, 32f / 255f, 53f / 255f, 105f / 255f]
    assert data[:12] == [243f, 448f, 2138f, 320f, 5f, 3f, 115f, 73f, 0f, 0f, 0f, 0f]
    assert data[12:20] == fill + fill
    assert data[20:33] == [0f, 0f, 0f, 0f, 134f, 134f, 134f, 134f, 0f, 0f, 0f, 0f, 0f]
    for i in 0..2048 { assert data[i * 33] == (243 + (i % 100) * 64) as f32 }
    encode(data, 2048, 2049)
    assert data.length == 33 && data[29:] == [5f, 128f, 16384f, 49152f]

    opacity = 100
    panel.send_move(12, 9)
    panel.send_press(12, 9)
    panel.send_release(12, 9)
    assert panel.update() && clicks == 1 && hovered
    activate(panel.context!.quads)
    encode(data, 0, 256)
    for i in 0..256 {
        let alpha = ((i + 211) & 255) as f32 / 255f
        assert data[i * 33 + 15] == alpha && data[i * 33 + 19] == alpha
    }
}
