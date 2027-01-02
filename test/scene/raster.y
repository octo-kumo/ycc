// End-to-end: typed Y stages, reflected layout and live GPU execution.
import std.gfx;
import std.img;

type UV = value { x: f32, y: f32 }
type Four = value { x: f32, y: f32, z: f32, w: f32 }
type Input = value { xy: UV, uv: UV }
type Varying = value { position: Four, uv: UV }
type Frame = value { depth: f32, tint: Four }

def vertex(v: Input, f: Frame) -> Varying {
    let position: Four = { x: v.xy.x, y: v.xy.y, z: f.depth, w: 1f }
    { position, uv: v.uv }
}

def pixel(v: Varying, f: Frame, sample: (long, f32, f32) -> Four) -> Four {
    let t = sample(0, v.uv.x, v.uv.y)
    { x: t.x * f.tint.x, y: t.y * f.tint.y, z: v.position.x / 64.0f, w: 1f }
}

// An unused local lets GL remove the first sampler. The second is
// still bound at slot one, not at slot zero.
def second(v: Varying, f: Frame, sample: (long, f32, f32) -> Four) -> Four {
    let _ = sample(0, v.uv.x, v.uv.y)
    sample(1, v.uv.x, v.uv.y)
}

def stages() -> gfx.Program { gpu_raster(vertex, pixel) }

def exercise() -> Result<void, gfx.Error> {
    let program = stages()
    assert program.layout == [2, 2] && program.vectors == 2 && program.samplers == 1
    let d = try gfx.open()
    defer d.close()
    let p = try d.raster(program)
    defer p.close()
    let t = try d.render_target(64, 64)
    defer t.close()
    let im = img.create(1, 2)
    im.set_pixel(0, 0, 0xffffffff)
    im.set_pixel(0, 1, 0xff404040)
    let source = try d.texture(im)
    defer source.close()
    let vs: [f32] = [-1, -1, 0, 0, 1, -1, 1, 0, 0, 1, 0.5, 1]
    let m = try d.mesh(vs, [0, 1, 2], program.layout)
    let near: [f32] = [-0.5, 0, 0, 0, 1, 0, 0, 1]
    let far: [f32] = [0.5, 0, 0, 0, 0, 1, 0, 1]
    let snapshot = try d.render_target(64, 64)
    defer snapshot.close()
    for i in 0..2 {
        try t.clear(0xff010203)
        try t.draw(p, m, i == 0 ? near : far, [source])
        try t.draw(p, m, i == 0 ? far : near, [source])
        if !i { try snapshot.copy_from(t) }
    }
    assert d.readbacks == 0 && d.draws == 4
    let pair = gpu_raster(vertex, second)
    assert pair.samplers == 2 && d.raster({ ...pair, samplers: 1 }) is Err<gfx.Error>
    let declared = try d.raster(pair)
    defer declared.close()
    assert declared.samplers == 2
    assert snapshot.draw(declared, m, near, [source]) is Err<gfx.Error>
    let scratch = try d.render_target(16, 16)
    defer scratch.close()
    try scratch.clear(0xff010203)
    try scratch.draw(declared, m, near, [t, source])
    m.close()
    p.close()
    source.close()
    let a = try snapshot.capture()
    let b = try t.capture()
    assert a.px == b.px && a.pixel(2, 2) == 0xff010203
    assert (a.pixel(32, 16) & 0xffffff00) == 0xffff0000
    assert (a.pixel(32, 48) & 0xffffff00) == 0xff400000
    assert abs((a.pixel(32, 16) & 255) - 129) <= 1
    println(d.driver, ": typed stages ok")
}

if let { error: e } = exercise() { eprintln(e.message); exit(1) }
