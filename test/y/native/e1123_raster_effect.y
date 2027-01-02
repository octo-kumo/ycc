// expect-error: raster stages allow only local bindings and a final result; side effects are not supported
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Link = value { position: V4 }
def vertex(v: Link) -> Link {
    println(v.position.x)
    v
}
def fragment(v: Link) -> V4 { v.position }
let p = gpu_raster(vertex, fragment)
