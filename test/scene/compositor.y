// One replay path, no native context or borrowed backend-specific names.
import std.gfx;
import std.ui;
import std.img;

const RED = 0xffd41826
const BLUE = 0xff0b5577
const GREEN = 0xff19ed38

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let r = try ui.compositor(d)
    defer r.close()
    let a = try d.render_target(16, 16)
    defer a.close()
    let b = try d.render_target(16, 16)
    defer b.close()
    let target = try d.render_target(256, 144, sample_depth: true)
    defer target.close()
    try a.clear(RED)
    try b.clear(GREEN)
    let icon = img.create(12, 12)
    icon.fill(GREEN)
    for y in 6..12 { for x in 0..12 { icon.set_pixel(x, y, BLUE) } }
    let calls = 0
    let p = ui.surface(() => {
        calls++
        ui.reduce_motion()
        ui.texture(a, 64, 36, key: 1).at(0, 0)
        ui.texture(a, 32, 36, key: 2, flip_y: false).at(64, 0)
        ui.texture(b, key: 3).round(5).at(101, 4)
        ui.space(8).w(8).at(6, 6).bg(BLUE)
        ui.texture(a, 12, 12, key: 4).at(40, 10)
        ui.text("Harbour").serif().at(0, 42)
        ui.stack(() => {}).w(10).h(9).at(88, 45).backdrop(c => { c.blit(icon, 0, 0) })
        ui.bitmap(icon, 12, 12).at(112, 45)
    }, 128, 72, pad: 0, gap: 0)
    defer p.close()
    assert p.render_into(r, target) is Err<gfx.Error>
    assert p.update() && !p.render_gles(256, 144)
    let before = a.revision
    assert p.render_into(r, a) is Err<gfx.Error> && a.revision == before
    assert p.render_into(r, try target.depth_view()) is Err<gfx.Error>
    assert d.readbacks == 0 && r.draws == 0 && !r.uploads
    try p.render_into(r, target)
    assert p.accepts(1, 2, 2) && p.accepts(4, 46, 15) && p.bounds(3)!.w == 16
    assert d.draws == 3 && r.draws == 3 && r.uploads == 2 && d.uploads == r.uploads && !d.readbacks
    let frame = try target.capture()
    assert frame.pixel(14, 14) == BLUE && frame.pixel(40, 14) == RED
    assert frame.pixel(216, 23) == GREEN && frame.pixel(202, 8) != GREEN
    assert frame.pixel(234, 96) == GREEN && frame.pixel(234, 110) == BLUE
    assert frame.pixel(184, 96) == GREEN && frame.pixel(184, 106) == BLUE && frame.pixel(184, 108) != BLUE
    // Resize a borrowed input without rerunning layout. The next replay must
    // use the replacement storage and keep the recorded logical size.
    let count = calls
    try a.resize(5, 8)
    try a.clear(BLUE)
    let band = img.create(5, 4)
    band.fill(RED)
    try a.upload_at(0, 0, band)
    try p.render_into(r, target)
    let changed = try target.capture()
    assert calls == count && r.draws == 6 && r.uploads == 2 && d.copies == 0
    assert changed.pixel(40, 6) == RED && changed.pixel(40, 60) == BLUE
    assert changed.pixel(150, 6) == BLUE && changed.pixel(150, 60) == RED
    assert changed.pixel(86, 40) == BLUE && changed.pixel(86, 24) == RED
    // Closing a source, even if its backend reuses the name for another
    // allocation, rejects replay before any pixel or revision can change.
    let revision = target.revision
    b.close()
    let replacement = try d.render_target(16, 16)
    assert p.render_into(r, target) is Err<gfx.Error> && target.revision == revision
    replacement.close()
    let other = try gfx.open()
    defer other.close()
    let alien = try other.render_target(4, 4)
    p.body = () => { ui.texture(alien) }
    p.redraw()
    assert p.update() && p.render_into(r, target) is Err<gfx.Error> && target.revision == revision
    p.body = () => { ui.text("Harbour"); ui.bitmap(icon, 12, 12) }
    p.redraw()
    assert p.update()
    try p.render_into(r, target)
    let mirror = try ui.compositor(other)
    defer mirror.close()
    try alien.resize(target.w, target.h)
    try p.render_into(mirror, alien)
    assert mirror.uploads == 2 && (try target.capture()).px == (try alien.capture()).px
    r.close()
    assert p.render_into(r, target) is Err<gfx.Error>
    p.close()
    assert p.render_into(mirror, alien) is Err<gfx.Error>
    println(d.backend, ": cross-device UI, live texture resize and ordered batches ok")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
