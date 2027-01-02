// expect-error: too many vertex attribute fields (maximum 16)
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Attributes = value {
    point: V4, a: f32, b: f32, c: f32, d: f32, e: f32, f: f32, g: f32, h: f32,
    i: f32, j: f32, k: f32, l: f32, m: f32, n: f32, o: f32, p: f32
}
type Link = value { position: V4 }
def vertex(v: Attributes) -> Link { { position: v.point } }
def fragment(v: Link) -> V4 { v.position }
let p = gpu_raster(vertex, fragment)
