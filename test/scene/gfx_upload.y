// Keep this small: also exercises the no-collector temporary reclamation path.
import std.gfx;
import std.img;

def round_trip() -> Result<void, gfx.Error> {
    let d = try gfx.open();
    defer d.close();
    for w in [1, 3, 13, 64] {
        let im = img.create(w, 9);
        im.fill(0x80445566);
        im.set_pixel(0, 0, 0xff123456);
        im.set_pixel(w - 1, 8, 0xff876543);
        let t = try d.texture(im);
        assert (try t.capture()).px == im.px;
        im.set_pixel(0, 0, 0xffabcdef);
        try t.upload(im);
        assert (try t.capture()).px == im.px;
        t.close();
    }
    assert d.uploads == 8 && d.readbacks == 8;
    let t = try d.render_target(11, 7, sample_depth: true);
    defer t.close();
    let z = try t.depth_view();
    let depth = z.revision;
    let im = img.create(3, 2);
    im.fill(0xff121212);
    im.set_pixel(0, 1, 0xffbedeee);
    let start = t.revision;
    assert t.upload_at(-1, 0, im) is Err<gfx.Error>;
    assert t.upload_at(9, 5, im) is Err<gfx.Error>;
    assert t.upload_at(3, 0x7fffffffffffffff, im) is Err<gfx.Error>;
    assert z.upload_at(0, 0, im) is Err<gfx.Error>;
    let bad: img.Image = { w: 3, h: 1, px: [] };
    assert t.upload_at(0, 0, bad) is Err<gfx.Error>;
    assert start == t.revision && d.uploads == 8;
    try t.upload_at(8, 5, im);
    try t.upload_at(2, 0, im);
    assert start < t.revision && z.revision == depth && d.uploads == 10;
    let out = try t.capture();
    for y in 0..7 {
        for x in 0..11 {
            assert out.pixel(x, y) == (im.pixel(x - 2, y) | im.pixel(x - 8, y - 5));
        }
    }
}

if let { error: e } = round_trip() { eprintln(e.message); exit(1); }
