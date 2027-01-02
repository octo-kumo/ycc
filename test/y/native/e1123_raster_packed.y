// expect-error: vertex attribute must be a nonempty value record
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Vertex = packed { x: f32, y: f32 }
type Link = value { position: V4 }
def vertex(v: Vertex) -> Link { { position: { x: v.x, y: v.y, z: 0f, w: 1f } } }
def fragment(v: Link) -> V4 { v.position }
let p = gpu_raster(vertex, fragment)
