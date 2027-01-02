// expect-error: fragment uniforms must match vertex uniform field names, order and widths: field 1 expects 'offset' (vec4), got 'tint' (vec4)
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Link = value { position: V4 }
type A = value { offset: V4, tint: V4 }
type B = value { tint: V4, offset: V4 }
def vertex(v: Link, u: A) -> Link { { position: u.offset } }
def fragment(v: Link, u: B) -> V4 { u.tint }
let p = gpu_raster(vertex, fragment)
