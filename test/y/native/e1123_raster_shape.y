// expect-error: vertex attribute field 'uv' must be f32 or a value vector of 2-4 f32 components (x, y, z, w)
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type UV = value { u: f32, v: f32 }
type Attributes = value { position: V4, uv: UV }
type Link = value { position: V4 }
def vertex(v: Attributes) -> Link { { position: v.position } }
def fragment(v: Link) -> V4 { v.position }
let p = gpu_raster(vertex, fragment)
