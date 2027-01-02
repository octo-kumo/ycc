// An inherent overload set uses the same ranking as a free function.
type World = { count: long }
type Mesh = { name: str }
type Light = { intensity: float }
def (w: World) add(mesh: Mesh, copies = 1) -> str { w.count += copies; mesh.name }
def (w: World) add(light: Light) -> float { w.count++; light.intensity }
def (w: World) add() -> long { ++w.count }
let w: World = { count: 0 }
let lamp: Light = { intensity: 4.5 }
let desk: Mesh = { name: "desk" }
assert w.add(lamp) == 4.5
assert w.add(desk) == "desk"
assert w.add(copies: 2, mesh: desk) == "desk"
assert w.add() == 5
let calls = 0
def world() -> World { calls++; w }
assert world().add(light: lamp) == 4.5 && calls == 1
println(w.count)
