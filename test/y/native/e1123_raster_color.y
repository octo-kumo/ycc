// expect-error: fragment stage must return a value vector of four f32 components (x, y, z, w)
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Link = value { position: V4 }
def vertex(v: Link) -> Link { v }
def fragment(v: Link) -> f32 { v.position.z }
let p = gpu_raster(vertex, fragment)
