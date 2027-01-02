// expect-error: cannot modify a temporary value record
type Point = value { x: long, y: long }
def new Point() { { x: 0, y: 0 } }
let p = new Point()
new Point().x = 2
