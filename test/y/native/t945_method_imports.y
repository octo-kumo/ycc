import method_boxes as boxes
import { scale as grow } from method_scale
let b = boxes.make(3)
let read = boxes.read
println(read(grow(b)))
println(boxes.read(b.scale(factor: 3)))
println(grow(factor: 2, b: b).read())
