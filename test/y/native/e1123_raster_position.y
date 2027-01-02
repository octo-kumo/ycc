// expect-error: vertex output requires a 'position' field with four f32 components (x, y, z, w)
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Link = value { position: f32, tint: V4 }
def vertex(v: Link) -> Link { v }
def fragment(v: Link) -> V4 { v.tint }
let p = gpu_raster(vertex, fragment)
