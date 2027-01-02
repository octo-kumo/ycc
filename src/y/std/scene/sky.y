import std.gfx;
import std.spatial as s;

embed YSH_DAY from "day.glsl";
embed YSH_SCREEN from "sky.vert";
let DAY_SKY = stage_text(YSH_DAY)
let SKY_VERTEX = stage_text(YSH_SCREEN)
let next_sky = 1

/** An opaque distant background, attached to World.sky. The default
follows the world's daylight. Custom trusted GLSL ES 3 may define
`vec3 sky(vec3 ray, vec3 sun, vec3 sunlight, vec3 ambient, float seconds)`.
Return linear radiance. Ray points from the camera into the world. This
resource is shared and read-only; replace it to change the program. */
type Sky = { id: long, source: str }
def new Sky(source?: str) { { id: next_sky++, source: stage_text(source ?? DAY_SKY) } }

// Atmosphere and the lens share one large triangle. Its depth is supplied
// by the vertex stage, not the buffer. Compile before clearing the target.
def prepare_sky(r: Renderer, sky: Sky, fragment: str) -> Result<void, Error> {
    let _ = try r.screen_triangle()
    // Mesh shader variants occupy the positive keys.
    if r.active.variants[-sky.id] { return }
    let source = stage_source(fragment, "#define SKY_PASS\n").replace("// SKY_FUNCTION", sky.source)
    let program: gfx.Program = { vertex: SKY_VERTEX, fragment: source, layout: [2], vectors: 6, samplers: 0 }
    r.active.variants[-sky.id] = try r.device.raster(program, write_depth: false);
}

def draw_sky(r: Renderer, target: gfx.Texture, w: World, l: Lens, exposure: float) -> Result<void, Error> {
    let data = r.sky_data
    // Perspective rays rotate with the eye but never translate with it.
    light_vector(data, 0, l.rotation.rotate(s.vec3(1 / l.projection.c0.x, 0, 0)), w.sky_parameters.x)
    light_vector(data, 1, l.rotation.rotate(s.vec3(0, 1 / l.projection.c1.y, 0)), w.sky_parameters.y)
    light_vector(data, 2, l.rotation.rotate(s.vec3(0, 0, -1)), w.time)
    light_vector(data, 3, w.sunlight > 0 ? w.sun.unit() : s.vec3(0, 0, 0), w.sky_parameters.z)
    light_vector(data, 4, linear_rgb(w.sun_color) * max(w.sunlight, 0.0), exposure)
    light_vector(data, 5, linear_rgb(w.sky_color) * max(w.ambient, 0.0), 0)
    try target.draw(r.active.variants[-w.sky!.id]!, r.screen!, data)
}
