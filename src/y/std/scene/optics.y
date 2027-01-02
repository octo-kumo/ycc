import std.gfx;
import std.spatial as s;
import std.math;

embed YSH_ATMOSPHERE from "atmosphere.frag";
embed YSH_METER from "meter.frag";
embed YSH_CLOUDS from "clouds.glsl";
embed YSH_LATTICE from "lattice.glsl";
let ATMOSPHERE = stage_text(YSH_ATMOSPHERE)
let METER = stage_text(YSH_METER)
let CLOUDS = stage_text(YSH_CLOUDS)
let LATTICE = stage_text(YSH_LATTICE)
const POST_VERTEX = "#version 300 es\nlayout(location=0) in vec2 point; void main(){ gl_Position=vec4(point,0.,1.); }"

// The two half-resolution terms share the same projection and depth taps.
// Only the pipeline and uniform staging are shared; an image belongs to its
// post slot and survives other views being rendered or resized.
type Atmosphere = { pipeline: gfx.Pipeline, inputs: [gfx.Texture], data: [f32] }

def check_optics(c: Camera) -> Result<void, Error> {
    if !(c.adaptation >= 0 && c.adaptation <= 1) { fail err("optics", "expected adaptation in [0,1]") }
    if !(c.vignette >= 0 && c.vignette <= 1 && c.bloom >= 0 && c.bloom <= 1 &&
        c.saturation >= 0 && c.saturation <= 2 && c.contrast >= 0 && c.contrast <= 2) {
        fail err("optics", "expected vignette and bloom in [0,1] and saturation and contrast in [0,2]")
    }
    if !(c.occlusion >= 0 && c.occlusion <= 1 && c.shafts >= 0 && c.shafts <= 1 && c.defocus >= 0 && c.defocus <= 1) {
        fail err("optics", "expected occlusion, shafts and defocus in [0,1]")
    }
    if !(c.focus > 0 && math.is_finite(c.focus) && c.focus_range >= 0 && math.is_finite(c.focus_range) &&
        c.occlusion_radius > 0 && math.is_finite(c.occlusion_radius)) {
        fail err("optics", "expected finite positive focus and occlusion_radius and nonnegative focus_range")
    }
}

// Swap two single-pixel buffers. No CPU readback; no feedback between
// views, even for cameras sharing the same lens or using the still slot.
type ExposureHistory = { inputs: [gfx.Texture], next: gfx.Texture, time: float?, live: bool }

def prepare_meter(p: PostPass, input: PostInput, live: bool) -> Result<void, Error> {
    if input.history { return }
    let source = input.textures[0]
    let d = source.device
    if !p.meter { p.meter = some(try d.pipeline(POST_VERTEX, METER, [2], depth: false)) }
    let a = try d.render_target(1, 1)
    let b = try d.render_target(1, 1) catch { Error e => { a.close(); fail e } }
    input.history = some({ inputs: [source, a], next: b, time: none, live });
}

def release_meter(input: PostInput) -> void {
    if let some(h) = input.history {
        h.inputs[1].close()
        h.next.close()
        input.textures[4] = input.textures[0]
        input.history = none
    }
}

def meter_scene(p: PostPass, input: PostInput, time: float) -> Result<void, Error> {
    let h = input.history!
    let elapsed = time - (h.time ?? time)
    p.axis[0] = max(0.0, elapsed) as f32
    try h.next.draw(p.meter!, p.triangle, p.axis, h.inputs)
    input.textures[4] = h.next
    h.next = h.inputs[1]
    h.inputs[1] = input.textures[4]
    if h.live { h.time = some(time) }
}

def release_air(input: PostInput) -> void {
    if input.textures[3] != input.textures[0] {
        input.textures[3].close()
        input.textures[3] = input.textures[0]
    }
}

def prepare_air(r: Renderer, input: PostInput) -> Result<void, Error> {
    if !r.active.air {
        let pipeline = try r.device.pipeline(POST_VERTEX, ATMOSPHERE.replace("// CLOUD_FUNCTION", LATTICE + r.active.clouds), [2], depth: false)
        let data: [f32] = [0.0f; 44]
        r.active.air = some({ pipeline, inputs: [r.white, r.white], data })
    }
    let t = input.textures[0]
    let w = (t.w + 1) / 2
    let h = (t.h + 1) / 2
    if input.textures[3] == t { input.textures[3] = try r.device.render_target(w, h) }
    else { try input.textures[3].resize(w, h) }
}

def draw_air(r: Renderer, p: PostPass, input: PostInput, camera: CameraNode, l: Lens,
             sun: SunMap?, exposure: float) -> Result<void, Error> {
    let a = r.active.air!
    let c = camera.camera
    let w = camera.node.world
    let color = s.vec3(0, 0, 0)
    light_vector(a.data, 0, s.vec3(l.near, l.far, 1.0 / l.projection.c0.x), 1.0 / l.projection.c1.y)
    a.data[4] = c.occlusion > 0 ? c.occlusion_radius as f32 : 0.0f
    a.data[5] = 0.0f
    a.data[6] = w.fog_start as f32
    a.data[7] = w.fog_density as f32
    a.inputs[0] = input.textures[2]
    a.inputs[1] = r.white
    if c.shafts > 0 && w.sunlight > 0 && sun {
        // Map eye-relative positions straight into sun space. Subtract the
        // shadow centre in binary64 before uploading even the altitude.
        let axes = s.trs(s.vec3(0, 0, 0), l.rotation, s.vec3(1, 1, 1))
        let up = s.vec3(axes.c0.y, axes.c1.y, axes.c2.y)
        a.data[5] = (w.shadow_span * 0.094) as f32;
        (sun!.clip * axes).write_f32(a.data, 8)
        light_vector(a.data, 6, up, l.eye.y - w.shadow_center.y)
        a.data[40] = w.cloud_shadows as f32
        if w.cloud_shadows > 0 { cloud_planes(a.data, 7, w, l.eye, l.rotation.inverse()) }
        a.inputs[1] = r.outdoor_samplers[1]
        let power = w.sunlight * exposure
        // The resolve screens this term into display RGB, like bloom.
        color = display_rgb(w.sun_color) * (c.shafts * power / (1.0 + power))
    }
    light_vector(p.data, 3, color, 1)
    try input.textures[3].draw(a.pipeline, p.triangle, a.data, a.inputs)
}

def finish_image(r: Renderer, input: PostInput, target: gfx.Texture, camera: CameraNode,
                 l: Lens, sun: SunMap?, exposure: float) -> Result<void, Error> {
    let p = r.post!
    let c = camera.camera
    p.data[16] = c.adaptation as f32
    if input.history { try meter_scene(p, input, camera.node.world.time) }
    if let some(b) = input.bloom { try draw_bloom(p, b) }
    light_vector(p.data, 0, s.vec3(c.antialias ? 1.0 : 0.0, c.vignette, c.saturation), c.contrast)
    light_vector(p.data, 1, s.vec3(c.bloom, c.focus, c.focus_range), c.defocus * 0.032 * (target.h as float))
    light_vector(p.data, 2, s.vec3(l.near, l.far, c.occlusion), c.occlusion_radius)
    if input.textures[3] != input.textures[0] { try draw_air(r, p, input, camera, l, sun, exposure) }
    else { light_vector(p.data, 3, s.vec3(0, 0, 0), 0) }
    try target.draw(c.opaque_output ? p.rgb! : p.rgba!, p.triangle, p.data, input.textures)
}
