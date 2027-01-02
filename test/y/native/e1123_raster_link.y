// expect-error: fragment input must match vertex output field names, order and widths: field 2 expects 'tint' (vec4), got 'tint' (f32)
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Out = value { position: V4, tint: V4 }
type In = value { position: V4, tint: f32 }
def vertex(v: Out) -> Out { v }
def fragment(v: In) -> V4 { v.position }
let p = gpu_raster(vertex, fragment)
