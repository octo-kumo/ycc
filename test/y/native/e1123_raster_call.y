// expect-error: unsupported call in raster stage; only f32 intrinsics and fragment sampling are allowed
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Link = value { position: V4 }
// An ordinary function with a builtin's spelling is still a host call.
def sqrtf(x: f32) -> f32 { println(x); x }
def vertex(v: Link) -> Link { v }
def fragment(v: Link) -> V4 { { x: sqrtf(v.position.x), y: 0f, z: 0f, w: 1f } }
let p = gpu_raster(vertex, fragment)
