import std.scene;
import std.ui;
import std.spatial as s;
import std.math;

export { Studio, build, block, label };

type Controls = { label: str }
type Studio = {
    world: scene.World, camera: scene.CameraNode, target: s.Vec3,
    monitor: scene.MeshNode, occluder: scene.MeshNode, lamp: scene.LightNode,
    surface: ui.Surface, controls: Controls
}

def (room: Studio) get label() -> str { room.controls.label }

// The little seascape on the display is also a light meter.
def horizon(c: ui.Canvas, power: long) -> void {
    let sky = ui.lerp(0xff26395f, 0xffff845d, power)
    let sun = ui.lerp(0xffb9e6ff, 0xffffdd88, power)
    c.gradient(0, 0, 284, 152, 0xff263450, sky)
    c.circle(142, 132, 106, 0x12fff2b5)
    c.circle(142, 132, 82, 0x22fff2b5)
    c.gradient(82, 72, 120, 120, 0xfffff8db, sun, 60)
    if !power { c.circle(163, 109, 49, 0xff364769) }
    c.gradient(0, 152, 284, 88, 0xff255268, 0xff112437)
    for i in 0..7 {
        let w = (56 - i * 7) as float
        let x = i % 2 == 0 ? 138.0 : 150.0
        c.rect(x - w, (154 + i * 10) as float, 2.0 * w, 5, ui.opacity(sun, 94 - 10 * i), 3)
    }
}

const FULL_POWER = 0.96

def panel(state: Controls, lamp: scene.LightNode, diffuser: scene.MeshNode) -> void {
    ui.dark(true)
    ui.accent(0xffffbd72)
    let theme = ui.theme
    theme.size = 28
    theme.bg = 0xff112437
    theme.border = 0xff506980
    theme.edge = 0xff506980
    theme.text = 0xfff4f7fe
    let power = (lamp.intensity * 100.0 / FULL_POWER + 0.5) as long
    let button = ui.button(lamp.enabled ? "Turn off" : "Turn on").primary().bold().size(30)
    if button.at(42, 245).w(200).h(70).round(35).clicked() {
        lamp.enabled = !lamp.enabled
    }
    let level = ui.slider(power, 0, 100)
    ui.last().at(306, 136).w(294).accessible("Brightness")
    if level != power { lamp.intensity = FULL_POWER * level as float / 100.0 }
    ui.canvas(240, c => horizon(c, lamp.enabled ? level : 0), 284).at(0, 0)
    ui.text("Brightness").medium().at(310, 63)
    ui.text(f"{level}%").bold().size(36).color(theme.accent).at(484, 57).w(112).items(ui.END)
    ui.row(() => {
        state.label = ui.input(state.label, hint: "Lamp name")
        ui.last().h(70).round(12).accessible("Label").border(theme.edge, 2)
    }).at(310, 240).w(286).h(70)
    ui.text("Label").medium().at(310, 191)
    diffuser.emission = lamp.enabled ? lamp.intensity * 6.0 : 0.0;
}

// Dimensions in metres. One cube supplies the joinery and the small details.
type Parts = { world: scene.World, cube: scene.Geometry }

def (p: Parts) board(color: long, x: float, y: float, z: float, w: float, h: float, d: float) -> scene.MeshNode {
    let m = p.world.mesh(p.cube, new scene.Material(color))
    m.position = s.vec3(x, y, z)
    m.scale = s.vec3(w, h, d)
    m
}

// Repeated details sharing a finish (keys, wooden slats) need only one draw.
type Batch = { vertices: [f32], indices: [long] }
def new Batch() { { vertices: [], indices: [] } }

def (b: Batch) append(cube: scene.Geometry, at: s.Vec3, size: s.Vec3) -> void {
    let start = len(b.vertices) / 8
    let data = cube.vertices
    for i in 0..len(data) / 8 {
        let v = i * 8
        let pos = s.vec3(data[v] as float, data[v + 1] as float, data[v + 2] as float) * size + at
        b.vertices += [pos.x as f32, pos.y as f32, pos.z as f32]
        b.vertices += data[v + 3:v + 8]
    }
    for index in cube.indices { b.indices += start + index }
}

def (p: Parts) details(b: Batch, color: long) -> Result<scene.MeshNode, scene.Error> {
    let shape = try scene.triangles(b.vertices, b.indices)
    let m = p.world.mesh(shape, new scene.Material(color))
    m.shadows = false
    m
}

// Turn a radius/height profile about Y, preserving a flat normal per facet.
def turned(profile: [s.Vec2], sides = 24) -> Result<scene.Geometry, scene.Error> {
    let vertices: [f32] = []
    let indices: [long] = []
    for i in 0..sides {
        let a = math.tau * i as float / sides as float
        let b = math.tau * (i + 1) as float / sides as float
        let u = s.vec3(math.cos(a), 0, math.sin(a))
        let v = s.vec3(math.cos(b), 0, math.sin(b))
        for j in 1..len(profile) {
            let low = profile[j - 1]
            let high = profile[j]
            let l = s.vec3(0, low.y, 0)
            let h = s.vec3(0, high.y, 0)
            let n = ((u + v).unit() * (high.y - low.y) + s.vec3(0, low.x - high.x, 0)).unit()
            let k = len(vertices) / 8
            for pos in [l + low.x * u, h + high.x * u, h + high.x * v, l + low.x * v] {
                vertices += [pos.x as f32, pos.y as f32, pos.z as f32, n.x as f32, n.y as f32, n.z as f32, 0.0f, 0.0f]
            }
            if high.x > 0 { indices += [k, k + 1, k + 2] }
            if low.x > 0 { indices += [k, k + 2, k + 3] }
        }
    }
    try scene.triangles(vertices, indices)
}

const INK = 0xff1c2735
const OAK = 0xffb6734c
const BRASS = 0xffd49a50
const CREAM = 0xffffdfac
const CLAY = 0xffdf542d

def furniture(p: Parts) -> Result<void, scene.Error> {
    p.board(0xff764538, 0, -0.03, 1, 6, 0.06, 6)
    p.board(0xff6888a1, 0, 1.5, -0.59, 6, 3, 0.10)
    p.board(0xff799199, 1.43, 1.5, 1.46, 0.10, 3, 4)
    p.board(0xff799199, -2.40, 1.5, 1.46, 0.10, 3, 4)
    for side in [-1.0, 1.0] {
        p.board(0xff523634, 1.08 * side, 0.33, 0, 0.12, 0.66, 0.92)
    }
    p.board(OAK, 0, 0.69, 0.065, 2.48, 0.06, 1.15)
    p.board(0xff593b35, 0, 0.61, 0.035, 2.20, 0.10, 0.94)
    p.board(OAK, -0.60, 1.69, -0.42, 1.95, 0.06, 0.24)
    let slats = new Batch()
    for i in 0..9 {
        slats.append(p.cube, s.vec3(-1.525 + i as float * 0.088, 1.5, -0.520), s.vec3(0.058, 3, 0.04))
    }
    try p.details(slats, 0xff995e3e)
    let colors = [CLAY, BRASS, CREAM, 0xff367d87, INK, CLAY]
    let bands = new Batch()
    for i in 0..len(colors) {
        let h = (24 + (i * 7) % 12) as float / 100.0
        let x = -0.82 + i as float * 0.07
        p.board(colors[i], x, 1.72 + h / 2, -0.411, 0.068, h, 0.21)
        if i == 0 || i == 4 {
            for y in [1.754, 1.772] {
                bands.append(p.cube, s.vec3(x, y, -0.305), s.vec3(0.068, 0.008, 0.003))
            }
        }
    }
    try p.details(bands, BRASS)
    p.board(0xff18475d, 0.12, 1.755, -0.411, 0.38, 0.07, 0.216)
    p.board(CREAM, 0.10, 1.815, -0.411, 0.36, 0.05, 0.204)
    p.board(CLAY, 0.15, 1.87, -0.411, 0.37, 0.06, 0.21)
    // A framed print above the light.
    p.board(0xff5e3729, 0.895, 1.75, -0.513, 0.74, 0.66, 0.05)
    p.board(0xffffdbac, 0.895, 1.75, -0.481, 0.69, 0.61, 0.018).shadows = false
    let disc = p.world.mesh(scene.sphere(0.5, 36, 18), new scene.Material(CLAY))
    disc.position = s.vec3(0.942, 1.715, -0.468)
    disc.scale = s.vec3(0.212, 0.212, 0.012)
    disc.shadows = false
    let waves = new Batch()
    for i in 0..4 {
        waves.append(p.cube, s.vec3(0.895, 1.638 - i as float * 0.042, -0.460),
            s.vec3(0.58, 0.012 + 0.005 * i as float, 0.006))
    }
    try p.details(waves, 0xff164866);
}

def desk(p: Parts) -> Result<scene.MeshNode, scene.Error> {
    p.board(INK, 0, 1.23, -0.037, 1.18, 0.695, 0.07)
    p.board(0xff485669, 0, 0.865, -0.081, 0.095, 0.25, 0.055)
    p.board(INK, 0, 0.732, -0.034, 0.42, 0.024, 0.27)
    let monitor = p.world.mesh(scene.plane(1.12, 0.63))
    monitor.position = s.vec3(0, 1.235, 0)
    monitor.shadows = false
    let led = p.board(0xff97ffea, 0.52, 0.901, -0.001, 0.023, 0.004, 0.001)
    led.emission = 1.0
    led.shadows = false
    p.board(0xff214557, 0.06, 0.723, 0.408, 1.04, 0.006, 0.365).shadows = false
    p.board(INK, -0.045, 0.738, 0.408, 0.664, 0.024, 0.225)
    let keys = new Batch()
    for row in 0..5 {
        for column in 0..15 {
            if row == 4 && column > 3 && column < 11 { continue }
            let space = row == 4 && column == 3
            let x = space ? 6.5 : column as float
            let at = s.vec3((x - 7.0) * 0.043 - 0.045, 0.759, 0.322 + row as float * 0.043)
            let size = s.vec3(space ? 0.339 : 0.038, 0.018, 0.038)
            if !row && !column {
                p.board(CLAY, at.x, at.y, at.z, size.x, size.y, size.z).shadows = false
            } else {
                keys.append(p.cube, at, size)
            }
        }
    }
    try p.details(keys, 0xffdbd4bf)
    let mouse = p.world.mesh(scene.sphere(), new scene.Material(0xffd1cbc2))
    mouse.scale = s.vec3(0.11, 0.078, 0.168)
    mouse.position = s.vec3(0.415, 0.741, 0.398)
    p.board(INK, 0.415, 0.779, 0.371, 0.011, 0.009, 0.024).shadows = false
    monitor
}

def plant(p: Parts) -> Result<void, scene.Error> {
    let rim = try turned([s.vec2(0.132, 0.17), s.vec2(0.145, 0.176),
        s.vec2(0.145, 0.219), s.vec2(0.108, 0.219), s.vec2(0.108, 0.196)], 16)
    let base = s.vec3(-0.842, 0.72, 0.055)
    let terra = new scene.Material(0xffdc6238)
    let pot = p.world.mesh(scene.sphere(0.5, 16, 10), terra)
    pot.scale = s.vec3(0.33, 0.215, 0.33)
    pot.position = base + s.vec3(0, 0.096, 0)
    let lip = p.world.mesh(rim, terra)
    lip.position = base
    lip.shadows = false
    let soil = p.world.mesh(scene.sphere(), new scene.Material(0xff301e1b))
    soil.scale = s.vec3(0.25, 0.037, 0.25)
    soil.position = base + s.vec3(0, 0.196, 0)
    soil.shadows = false
    let leaf = scene.sphere(0.5, 7, 5)
    for i in 0..8 {
        let a = i as float * 2.4
        let r = 0.20 - i as float * 0.025
        let tip = s.vec3(r * math.cos(a), 0.225 + i as float * 0.033, r * math.sin(a))
        let m = p.world.mesh(leaf, new scene.Material(i % 2 == 0 ? 0xff438360 : 0xff79b671))
        m.scale = s.vec3(0.135, 0.051, tip.length())
        m.position = base + s.vec3(0, 0.21, 0) + tip * 0.5
        m.orientation = s.look(tip)!
        m.shadows = false
    }
}

def table_lamp(p: Parts, lamp: scene.LightNode) -> Result<scene.MeshNode, scene.Error> {
    let base = s.vec3(0.93, 0.72, -0.025)
    let cap = try turned([s.vec2(0, 0.49), s.vec2(0.235, 0.49), s.vec2(0.235, 0.53),
        s.vec2(0.218, 0.59), s.vec2(0.17, 0.649), s.vec2(0.093, 0.688), s.vec2(0, 0.702)])
    let shade = p.world.mesh(cap, new scene.Material(0xfff35e31, roughness: 0.46))
    shade.position = base
    let gold = new scene.Material(BRASS, metallic: 0.65, roughness: 0.32)
    let foot = p.world.mesh(scene.sphere(0.5, 24, 8), gold)
    foot.position = base + s.vec3(0, 0.022, 0)
    foot.scale = s.vec3(0.302, 0.074, 0.302)
    let tube = try turned([s.vec2(0.051, 0.054), s.vec2(0.022, 0.082), s.vec2(0.022, 0.48)], 12)
    let stem = p.world.mesh(tube, gold)
    stem.position = base
    // The stem's box would also enclose the light inside the diffuser.
    stem.shadows = false
    let diffuser = p.world.mesh(scene.sphere(), new scene.Material(CREAM, emission: lamp.intensity * 6.0))
    diffuser.scale = s.vec3(0.442, 0.158, 0.442)
    diffuser.position = base + s.vec3(0, 0.49, 0)
    diffuser.shadows = false
    lamp.position = base + s.vec3(-0.035, 0.434, 0.035)
    p.board(BRASS, 1.063, 1.062, 0.005, 0.006, 0.214, 0.006).shadows = false
    let pull = p.world.mesh(scene.sphere(0.019), new scene.Material(BRASS, metallic: 0.4))
    pull.position = s.vec3(1.063, 0.955, 0.005)
    pull.shadows = false
    diffuser
}

def coffee(p: Parts) -> Result<void, scene.Error> {
    let glaze = 0xffc8ddd4
    let mug = try turned([s.vec2(0.069, 0), s.vec2(0.091, 0.02), s.vec2(0.098, 0.184),
        s.vec2(0.086, 0.184), s.vec2(0.082, 0.126)], 16)
    let coaster = p.board(0xff764535, 0.929, 0.726, 0.395, 0.231, 0.012, 0.231)
    let cup = p.world.mesh(mug, new scene.Material(glaze, roughness: 0.36))
    cup.position = coaster.position + s.vec3(0, 0.006, 0)
    let drink = p.world.mesh(scene.sphere(), new scene.Material(0xff36221b))
    drink.position = cup.position + s.vec3(0, 0.153, 0)
    drink.scale = s.vec3(0.177, 0.007, 0.177)
    drink.shadows = false
    let handle = new Batch()
    for h in [0.048, 0.137] {
        handle.append(p.cube, s.vec3(0.12, h, 0), s.vec3(0.06, 0.019, 0.029))
    }
    handle.append(p.cube, s.vec3(0.145, 0.093, 0), s.vec3(0.02, 0.099, 0.029))
    let grip = try p.details(handle, glaze)
    grip.position = cup.position
    grip.node.rotate_y(s.deg(-40))
}

def sketchbook(p: Parts) -> Result<scene.MeshNode, scene.Error> {
    let cover = p.board(0xffc34c2d, 0, 0, 0, 0.48, 0.86, 0.075)
    let binding = p.board(0xff783521, -0.211, 0, 0, 0.06, 0.86, 0.081)
    let elastic = p.board(0xff152f39, 0.174, 0.001, 0, 0.027, 0.862, 0.081)
    let seal = p.world.mesh(scene.sphere(), new scene.Material(BRASS, metallic: 0.35))
    seal.scale = s.vec3(0.16, 0.16, 0.008)
    seal.position = s.vec3(0, 0.17, 0.038)
    for trim in [binding, elastic, seal] {
        trim.shadows = false
        try trim.node.reparent(cover.node, keep_world: true)
    }
    cover
}

// Stand a sketchbook on the desk between the keyboard and the monitor.
def (room: Studio) block(on: bool) -> void {
    room.occluder.position = s.vec3(on ? -0.365 : -1.62, 1.15, 0.17)
    room.occluder.visible = on;
}

def build() -> Result<Studio, scene.Error> {
    let world = new scene.World()
    world.ambient = 0.31
    world.indirect = 1.15
    world.sunlight = 0.21
    world.sun_color = 0xff96c6ff
    world.sun = s.vec3(-0.36, 0.68, 0.75)
    let window = world.add(new scene.PointLight(3.6, 0xff94beff, 0.64))
    window.position = s.vec3(-1.36, 2.15, 1.16)
    let camera = world.add(new scene.Camera(fov: s.deg(37.5)))
    let p: Parts = { world, cube: scene.box() }
    try furniture(p)
    let monitor = try desk(p)
    try plant(p)
    let lamp = world.add(new scene.PointLight(FULL_POWER * 0.72, 0xffffae62, 0.125))
    let diffuser = try table_lamp(p, lamp)
    try coffee(p)
    let occluder = try sketchbook(p)
    let target = s.vec3(0.027, 1.139, 0)
    camera.position = s.vec3(-0.71, 1.805, 1.95)
    try camera.look_at(target)
    let controls: Controls = { label: "Desk lamp" }
    let surface = ui.surface(() => panel(controls, lamp, diffuser), 640, 360, pad: 0, gap: 0)
    let room: Studio = { world, camera, target, monitor, occluder, lamp, surface, controls }
    room.block(false)
    room
}
