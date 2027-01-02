// expect-error: raster texture slots must start at 0 without gaps
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Link = value { position: V4 }
def vertex(v: Link) -> Link { v }
def fragment(v: Link, sample: (long, f32, f32) -> V4) -> V4 {
    sample(1, v.position.x, v.position.y)
}
let p = gpu_raster(vertex, fragment)
