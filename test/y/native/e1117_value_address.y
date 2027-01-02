// expect-error: cannot take the address of a value record
type Point = value { x: long, y: long }
let p: Point = { x: 1, y: 2 }
let points = [p]
let a = &p
let b = &points[0]
let c = points.ptr
