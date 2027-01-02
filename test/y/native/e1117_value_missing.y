// expect-error: missing value field 'y'
type Point = value { x: long, y: long }
let p: Point = { x: 1 }
