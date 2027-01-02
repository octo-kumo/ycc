# std.shader — Shade a surface or sky

A [scene](std-scene.md) already has geometry, a camera and lighting. Paint a material, return the light arriving along a sky ray, or shape the cloud cover that filters sunlight. `gpu_surface`, `gpu_sky` and `gpu_cloud` check those functions and their helpers at compile time without a device.

## Check the colors on the host

```y,runnable
import std.shader;

let cold = shader.vec3(0f, 0f, 1f)
let warm = shader.vec3(1f, 0.5f, 0f)
let halfway = shader.mix(cold, warm, 0.5f)
assert halfway == shader.vec3(0.5f, 0.25f, 0.5f)
```

`mix` interpolates each component. Change the weight to `1f` and check that the result is `warm`. These are single-precision values, just like the inputs to a shader.

`g.lattice(p)` takes a `Vec2` and returns four repeatable values in `[0,1)` at `floor(p)` and its neighbours to the right, above and diagonally above-right. Adjacent cells share their two edge values. For continuous noise, interpolate both rows by the fractional X coordinate, then interpolate the results by fractional Y. This works on the host and in all three scene hooks. Keep `floor(p)` in signed 32-bit range; single precision stops distinguishing adjacent cells beyond 2²⁴.

## Make a stripe glow

```y,native
import std.scene;
import std.shader as g;

def pulse(t: f32) -> f32 { 0.5f + 0.5f * g.sin(t) }

def panel(offset: g.Vec3, uv: g.Vec2, seconds: f32, m: g.Surface) -> g.Surface {
    let width = g.max(g.fwidth(uv.x), 0.001f)
    let distance = g.abs(uv.x - 0.5f)
    let stripe = 1f - g.smoothstep(0.1f, 0.1f + width, distance)
    m.glow += g.vec3(0.1f, 1f, 0.2f) * stripe * pulse(seconds)
    m
}

let paint = new scene.Shader(gpu_surface(panel, "compact"))
let material = new scene.Material(shader: paint)
assert material.shader != none
```

Without a second argument `gpu_surface(panel)` returns the generated driver source as a `str`. For a smaller executable use the **literal** `"compact"` as shown above. Treat the resulting string as opaque bytes and pass it straight to the constructor. The `Shader` expands it once, not on every draw; `paint.source` still holds the same text. The same option works with `gpu_sky` and `gpu_cloud` and their `Sky` and `Clouds` constructors. This saves space on disk, not shader instructions.

- `offset` is the position relative to the node's origin, in world axes. `uv` comes from the mesh. `seconds` is `world.time`.
- `Surface` is a copy. Return it with any changes to `albedo`, `normal`, `glow` (all `Vec3`) and `roughness` (`f32`). Colors are linear; the normal is in world space. Texture maps have already been applied. Only lit materials use the hook. Indirect light estimates use the base material, not the hook's changes.
- For a self-lit volume or display, `new scene.Shader(gpu_surface(paint), emission_only: true)` uses `glow` as the final linear radiance before fog, exposure and the lens. It skips the default lighting calculation. The base texture and opacity still apply, but don't combine this mode with normal or ORM maps.
- `g.view()` points toward the eye and `g.sun()` toward the sun. `g.sky()` and `g.sunlight()` give linear incident light including gain. `g.sun_visibility(unitNormal)` makes a separate shadow query. The renderer already shadows direct light. `g.discard()` drops the current fragment, including its depth write.
- `g.eye()` is the vector to the eye **before** normalization. `g.opacity(fraction)` sets an alpha multiplier clamped to 0–1. Use a transparent material for blending; changing alpha alone doesn't turn off depth writes.
- `g.coverage_only()` is true only during the preliminary draw of a [coverage pass](std-scene.md). Once a fragment is certain to survive, return its input material without computing colour. Both passes must make the same discard decision. The query is false in ordinary rendering, including when a coverage pass is unavailable.
- `g.cloud_cover(delta)` samples the outdoor cloud field at the fragment plus a world-space offset, before multiplying by `world.cloud_shadows`. Returns zero indoors or with cloud shadows disabled. Set `world.cloud_height` to a finite altitude (default zero) to keep the cloud layer fixed while the sun moves the shadows below it.
- `g.dx`, `g.dy` and `g.fwidth` estimate horizontal and vertical screen-space change and the sum of their absolute values. Use them before branching on values that vary between neighboring pixels. They operate on a scalar or a vector, component by component.

## Paint the sky

```y,native
import std.scene;
import std.shader as g;

def horizon(ray: g.Vec3, sun: g.Vec3, sunlight: g.Vec3, ambient: g.Vec3, seconds: f32) -> g.Vec3 {
    let height = g.smoothstep(0f, 0.6f, ray.y)
    let air = g.mix(ambient, g.vec3(0.08f, 0.2f, 0.7f), height)
    let disk = g.smoothstep(0.999f, 1f, g.dot(ray, sun))
    air + disk * sunlight
}

let world = new scene.World(sky: new scene.Sky(gpu_sky(horizon)))
assert world.sky != none
```

`ray` points **away from** the eye. The result is linear radiance before exposure and tone mapping. This background does not light objects. Use the four lighting and time arguments after `ray`; surface queries and `discard` aren't available here.

`g.sky_parameters()` supplies three application-defined values from `world.sky_parameters` (`std.spatial.Vec3`, initially zero). For example, animate rain and snow independently of ambient light without generating another shader. This query is sky-only.

## Shape the weather

```y,native
import std.scene;
import std.shader as g;

def bank(p: g.Vec2, seconds: f32, scattered: f32) -> f32 {
    let front = g.smoothstep(0f, 4f, p.x + seconds)
    g.mix(scattered, 1f, front)
}

let world = new scene.World()
world.shadow_map = 512
world.cloud_shadows = 0.75
world.cloud_height = 15
world.clouds = some(new scene.Clouds(gpu_cloud(bank)))
assert bank(g.vec2(3f, 0f), 1f, 0f) == 1f
```

`p` is the world XZ point where the direction toward the sun crosses `world.cloud_height` (the projection slope is bounded near the horizon). The third argument is the built-in drifting coverage. The result, clamped to 0–1, affects outdoor direct lighting, bounce sources, light shafts and `g.cloud_cover`. Use the same function for host-side weather. Derivatives and other fragment queries aren't available in this hook.

## What the compiler accepts

Use named top-level functions in the same compilation unit, including ordinary source imports. Give entries and helpers explicit return types. The compiler checks the reachable bodies, emits each used helper once and produces a `str` containing the renderer's GLSL ES function. The driver still compiles and links the complete program when the scene renders. Reuse the `Shader`, `Clouds` or `Sky` resource across frames.

- Use `f32` (`1f`, `0.5f`), `bool`, `Vec2`, `Vec3`, `Vec4`, or flat `value` records of scalars (`f32`) and vectors. [std.spatial](std-spatial.md) uses double precision and is for the host.
- `g.vec3(1f)` fills all three components. `g.vec3(uv, 0f)` appends a component. `+`, `-`, `*` and `/` work componentwise with like vectors or a scalar on either side. Read components with `.x`, `.y`, `.z`, `.w` and combinations with methods such as `.xz()`, `.yx()` and `.xyz()`. Assign individual components, not swizzles.
- Use local `let` or `const` bindings, field reads, value literals, assignments to local copies, arithmetic, comparisons, boolean logic, `?:`, `if`, early returns and a final value. Use the functions below for math. Pure math also runs on the host; accessing derivatives, discarding or reading surface lighting there stops the program with an error.
- No captures, allocation, loops, recursion, indirect calls or arbitrary host operations. Pass changing values through the entry arguments. For a complete custom vertex/fragment pair, see [typed raster stages](std-gpu.md).
