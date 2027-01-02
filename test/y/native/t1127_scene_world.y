import std.scene;
import std.spatial as s;
import std.math;

// A recursive type from the std pack has to match both the constructor
// return and the same alias reached through a sibling in its graph.
type Rig = { world: scene.World, camera: scene.CameraNode }

def exercise() -> Result<void, scene.Error> {
    let w: scene.World = new scene.World()
    let other = new scene.World(daylight: false)
    assert w.sunlight > 0 && other.sunlight == 0 && other.ambient == 0
    let bulb = new scene.PointLight(intensity: 10)
    let a = w.add(bulb)
    let b = w.add(bulb)
    let c = other.add(bulb)
    bulb.intensity = 20
    assert a.intensity == 20 && b.intensity == 20
    a.intensity = 5
    c.intensity = 20
    bulb.intensity = 30
    assert a.intensity == 5 && b.intensity == 30 && c.intensity == 20
    a.reset_intensity()
    assert a.intensity == 30
    a.enabled = false
    assert !a.enabled && b.enabled
    a.reset_light()
    assert a.enabled

    let mat = new scene.Material(color: 0xffddccbb)
    let mesh = new scene.Mesh(scene.box(), mat)
    let m = w.add(mesh)
    let twin = w.add(mesh)
    m.tint = 0xff11ee33
    m.emission = 1
    mat.emission = 2
    assert twin.emission == 2 && m.emission == 1 && twin.tint == 0xffffffff
    assert twin.emission_gain == 1 && m.emission_gain == 1
    m.emission_gain = 0
    w.emission_gain = 0.5
    assert twin.emission_gain == 0.5 && m.emission_gain == 0
    m.reset_emission_gain()
    assert m.emission_gain == 0.5 && m.emission == 1
    m.material = new scene.Material(color: 0xffff0000)
    assert twin.material == mat && m.material != mat
    m.reset_emission()
    m.reset_material()
    assert m.emission == 2
    let p = w.group()
    p.position = s.vec3(1e9, 3, 0)
    try m.node.reparent(p)
    let nodes = [m, twin]
    let i = 0
    nodes[i++].position.x += 0.25
    assert i == 1 && m.node.world_position.x == 1e9 + 0.25
    p.rotate_y(s.deg(90))
    assert (m.node.world_position - s.vec3(1e9, 3, -0.25)).length() < 1e-8
    let old = m.node.matrix()
    let q = w.group()
    q.position = s.vec3(1e9, 0, -4)
    try m.node.reparent(q, keep_world: true)
    assert (m.node.world_position - old.position()).length() < 1e-8
    assert q.children.length == 1 && p.children.length == 0
    assert q.reparent(m.node) is Err<scene.Error>
    assert m.node.reparent(other.group()) is Err<scene.Error>
    p.scale.x = 0
    assert m.node.reparent(p, keep_world: true) is Err<scene.Error>
    p.scale.x = 2
    p.euler.y = math.pi / 4
    assert m.node.reparent(p, keep_world: true) is Err<scene.Error>
    assert m.node.parent! == q && q.children.length == 1 && p.children.length == 0
    assert (m.node.world_position - old.position()).length() < 1e-8
    try m.node.move_to(s.vec3(1e9 + 2, 0, 0))
    assert m.position == s.vec3(2, 0, 4)
    q.visible = false
    assert !m.node.active() && m.visible
    let camera = w.add(new scene.Camera())
    let rig: Rig = { world: camera.node.world, camera }
    assert rig.world == w && rig.camera == camera
    camera.position = s.vec3(1e9 + 5, 0, 0)
    try camera.look_at(m.node.world_position)
    assert (camera.orientation.rotate(s.vec3(0, 0, -1)) - s.vec3(-1, 0, 0)).length() < 1e-8
    q.remove()
    q.remove()
    assert !m.node.alive && twin.node.alive && w.meshes.length == 1 && w.meshes[0] == twin
    assert w.lights.length == 2 && other.lights.length == 1
    println("scene world ok")
}
if let { error: e } = exercise() { eprintln(e.message); exit(1) }
