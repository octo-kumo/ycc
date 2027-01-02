// expect-error: raster texture sampling is only available in the fragment stage
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Link = value { position: V4 }
def vertex(v: Link, fetch: (long, f32, f32) -> V4) -> Link {
    { position: fetch(0, v.position.x, v.position.y) }
}
def fragment(v: Link) -> V4 { v.position }
let p = gpu_raster(vertex, fragment)
