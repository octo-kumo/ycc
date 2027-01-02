// expect-error: property 'size' is write-only
type Box = { width: long }
def (b: Box) set size(w: long) -> void { b.width = w }
let b: Box = { width: 2 }
println(b.size)
