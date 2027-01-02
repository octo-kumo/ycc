// Computed fields are calls, including when writing through a returned value.
type Point = value { x: float, y: float }
type Transform = value { p: Point, z: float }
type Node = { local: Transform, count: long }
let trace = ""
def (p: Point) get sum() -> float { p.x + p.y }
def (n: Node) get position() -> Transform { trace += "G"; n.local }
def (n: Node) set position(t: Transform) -> void { trace += "S"; n.local = t }
def (n: Node) get hits() -> long { trace += "g"; n.count }
def (n: Node) set hits(x: long) -> void { trace += "s"; n.count = x }
def (n: Node) set reset(x: long) -> void { n.count = x }
def index() -> long { trace += "I"; 0 }
def delta() -> float { trace += "D"; 3.5 }
def update(n: Node) -> Transform { n.position.p.y = 9; n.position }

let pt: Point = { x: 2, y: 3 }
let start: Transform = { p: pt, z: 4 }
let node: Node = { local: start, count: 0 }
let nodes = [node]
nodes[index()].position.p.x += delta()
assert trace == "IGDS" && node.local.p.x == 5.5 && start.p.x == 2
let p = node.position
p.p.x++
assert p.p.sum == 9.5 && node.local.p.x == 5.5 && trace == "IGDSG"
trace = ""
assert nodes[index()].position.p.x++ == 5.5
assert trace == "IGS" && node.local.p.x == 6.5
trace = ""
nodes[index()].position.p = pt
assert trace == "IGS" && node.local == start
trace = ""
nodes[index()].position = { p: pt, z: delta() }
assert trace == "IDS" && node.local.z == 3.5
assert update(node).p.y == 9 && trace == "IDSGSG"
trace = ""
node.hits = 4
assert trace == "s"
assert nodes[index()].hits++ == 4 && node.count == 5
assert ++node.hits == 6 && trace == "sIgsgs"
trace = ""
nodes[index()].hits *= 3
assert trace == "Igs" && node.hits == 18
node.reset = 0
assert node.count == 0
println("properties ok")
