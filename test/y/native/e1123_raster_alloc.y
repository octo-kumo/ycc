// expect-error: raster stages cannot allocate; use f32, bool or plain values
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Link = value { position: V4 }
def vertex(v: Link) -> Link { v }
def fragment(v: Link) -> V4 {
    let colors = [v.position]
    colors[0]
}
let p = gpu_raster(vertex, fragment)
