// expect-error: raster stage cannot capture 'brightness'; pass it as a uniform
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Link = value { position: V4 }
let brightness = 0.75f
def vertex(v: Link) -> Link { v }
def fragment(v: Link) -> V4 {
    { x: v.position.x * brightness, y: 1f, z: 1f, w: 1f }
}
let p = gpu_raster(vertex, fragment)
