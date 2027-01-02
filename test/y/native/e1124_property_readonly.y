// expect-error: property 'position' is read-only
type Point = value { x: long, y: long }
type Node = { local: Point }
def (n: Node) get position() -> Point { n.local }
let p: Point = { x: 1, y: 2 }
let n: Node = { local: p }
n.position.x++
