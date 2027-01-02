# std.scene — Place objects and use a camera

A `Mesh` describes what to draw. A `MeshNode` is one placement of that mesh in a `World`. Add the same mesh twice and move one copy without duplicating its geometry. You can position objects and pick triangles without a window or graphics device.

## Find the front object

```y,runnable
import std.scene;
import std.spatial;

let world = new scene.World()
let tile = new scene.Mesh(scene.plane(2, 1))
let back = world.add(tile)
let front = world.add(tile)
front.position.z = 1
front.tint = 0xff4488cc
let camera = world.add(new scene.Camera())
camera.position = spatial.vec3(0, 0, 3)
if let some(hit) = camera.pick(200, 150, 400, 300) {
    println(hit.mesh == front)
}
front.blocks = false
if let some(hit) = camera.pick(200, 150, 400, 300) {
    println(hit.mesh == back)
}
```

```output
true
true
```

The camera looks along local `-Z`. Both tiles cover the center. `pick(x, y, width, height)` returns the closest visible blocking triangle within the camera's depth range, or `none`. Setting `blocks` to false changes picking, not drawing. Pixel coordinates start at the top left; `hit.uv` on this plane starts at the bottom left. Move the test point outside the rectangle and neither call finds a hit.

`front.tint` overrides the mesh tint for just this placement. `front.reset_tint()` resumes following the shared value. Changing a shared material's `color` affects every placement still using it. Assign a different `front.material` for an independent finish.

`camera.project(point, width, height)` goes the other way. Check X and Y yourself: a point within the depth range can still project outside the rectangle. For a custom ray, call `world.pick_ray(ray, near, far)`. With a non-unit direction the limits and `hit.distance` are ray parameters, not distances in world units. Use `hit.drag_uv(ray)` to continue a drag on the triangle's plane beyond its edges.

To place many labels or choose a level of detail, take one snapshot per view: `let frame = try camera.frustum(width, height)`. `frame.project(point)` uses the same pixel coordinates as the camera. `frame.intersects(center, radius)` tests a world-space sphere, or a point if the radius is omitted. `frame.screen_scale(center, radius)` returns zero for an excluded sphere and otherwise the number of pixels per world unit parallel to the image plane at the center's depth, clamped to the near plane.

This is a conservative plane test, not an occlusion query. Allow for moving parts and shadows that may enter the frame. The snapshot does not follow a moving camera; refresh it after changing the lens, pose or view size.

## Move a group

Use `world.group()` for a parent and `try front.node.reparent(parent)` in a function returning a `Result`. Positions, orientations and scales are local. Change them through properties such as `front.position.x` so the world can invalidate descendant matrices. Read `front.node.world_position` for the resulting location. `visible` is local; `node.active()` also considers ancestors and removal.

Pass `keep_world: true` to preserve a world transform when changing parents. Cycles and cross-world parents are errors. Keeping the transform can also fail if the new local transform would be singular or sheared. The old link remains intact. `node.remove()` removes the subtree, not its shared resources. See [std.spatial](std-spatial.md) for angle units and transform order.

## Frame a row of cones

Use a `Batch` for many copies of one shape and material. Here the camera fits the whole row, but picking still identifies the middle cone.

```y,runnable
import std.scene;
import std.spatial as s;

def row() -> Result<void, scene.Error> {
    let world = new scene.World()
    let cones = world.batch(scene.cylinder(top_radius: 0.0))
    cones.mesh.position.x = 1e9
    for i in 0..3 {
        cones.place(s.vec3(i as float * 2, 0, 0), tint: 0xffff8833)
    }
    let camera = world.add(new scene.Camera())
    let center = try camera.fit(cones.mesh.node, aspect: 2.0)
    assert center.x == 1e9 + 2
    let frame = try camera.frustum(400, 200)
    assert frame.intersects(center, 0.5) && frame.screen_scale(center) > 0
    let hit = camera.pick(200, 100, 400, 200)!
    assert hit.mesh == cones.mesh && hit.instance == 1
}
if let { error: e } = row() { eprintln(e.message); exit(1) }
```

`camera.fit()` moves the camera without turning it and returns a world-space target for [orbit controls](std-viewport.md). Set the orientation first. Pass the view's width divided by height as `aspect` (default 1) and `padding` of at least 1 (default 1.1). It fits active mesh bounds in the world or a specified subtree, using a unit box for an empty or point subject. It fails for a removed or foreign subject, geometry parented to the camera or a subject too deep for the lens. It doesn't track later changes.

- `scene.cylinder()` is centered along Y, with equal end radii. Set `top_radius` to taper it, `segments` to 3–1024 and `smooth: true` for smooth sides. For custom geometry, `try scene.triangles(vertices, indices)` copies interleaved `f32` position XYZ, normal XYZ and UV plus zero-based triangle indices. For a hierarchy of different shapes, [load a model](std-assets.md) instead.
- `scene.ring(inner: 0.4, outer: 0.5, segments: 48)` is a flat band facing +Y. Use positive radii with a gap of at least one millionth of the outer radius and 3–1024 segments. U wraps from +Z toward +X; V goes from the inner to the outer edge. Rays pass through the hole. For a selection marker, set `batch.mesh.blocks = false` and `batch.mesh.shadows = false`.
- `place(at, size, tint, orientation)` takes a local position and optional scale vector, tint and quaternion. `append(matrix, tint)` accepts an affine transform. Keep offsets small: the batch node uses binary64, but local transforms are stored as `f32`. Move the node to move all copies. `hit.instance` is zero-based (−1 for ordinary meshes). `clear()` empties the batch and invalidates old instance hits for dragging.
- Split a large landscape into regional batches. The renderer culls each batch as a whole, separately for the camera and the sun, and issues one instanced draw per surviving pass. Unchanged instance buffers can be reused. `renderer.trim(keep)` drops cached buffers unused for more than `keep` submitted frames.
- For mostly static outdoor scenery, `world.batch(shape, material, combine: true)` merges consecutive compatible survivors into one draw per pass. Share the same geometry, material, placement transform, sway and overrides. Append nearby copies together: within each batch the eye and sun can independently skip clusters outside the view, without changing picking indices. The renderer keeps a small margin for camera and sun motion and reuses the upload while all omitted clusters remain outside. Cutaways can split the camera run without splitting the sun run. Changing a member or the visible set replaces the entire combined stream, so leave this off for frequently rebuilt batches. Indoor and transparent draws remain independent.
- For views with lots of overlapping, expensive surfaces, try `world.depth_prefill = true`. This draws solid geometry once more with a cheap depth shader before shading the visible surfaces. It shares the eye pass’s culling, wind and instance buffers. Blended, fading, cutout and depth-writing shaders never supply this preliminary depth. Leave it off (the default) if geometry costs more than hidden shading.
- For layered procedural cutouts such as leaves, use `new scene.Material(coverage_pass: true)`. All participating draws resolve their discard masks before any colour draw, then shade at matching depth. This also works for dithered batches while they fade. It is independent of `depth_prefill`, and off by default. Use deterministic coverage and avoid coincident surfaces (exact depth ties can be shaded again). Materials with textures, maps, transparency or custom depth writes stay on their ordinary path.
- Set `cones.sway` to a nonnegative amplitude for wind. The vertex shader moves the tops in X and Z according to UV height and `world.time`, including in the shadow pass. CPU picking uses the undeformed triangles. Set `cones.mesh.blocks = false` for scenery you don't want to pick.

## Bake a reusable pose

For many copies of the same arrangement, build it once near the origin. Here two batches supply the parts of a tree. The forest needs one instance transform per tree instead of one per part.

```y,runnable
import std.scene;
import std.spatial as s;

def forest() -> Result<void, scene.Error> {
    let parts = new scene.World()
    let trunk = parts.batch(scene.box(0.3, 1, 0.3))
    let crown = parts.batch(scene.sphere(0.7))
    trunk.place(s.vec3(0, 0.5, 0), tint: 0xff834c25)
    crown.place(s.vec3(0, 1.4, 0), tint: 0xff548b30)
    let tree = try scene.bake([trunk, crown])
    let world = new scene.World()
    let trees = world.batch(tree)
    for i in 0..200 { trees.place(s.vec3(i as float * 2, 0, 0)) }
    assert trees.count() == 200 && tree.colors[0] == 0xff834c25
}
if let { error: e } = forest() { eprintln(e.message); exit(1) }
```

`scene.bake` snapshots the **local** transforms and instance tints in batch then instance order. It preserves UVs, transforms normals by the inverse transpose and reverses winding for reflections. You can clear or reuse the source batches immediately. Empty batches are skipped. No instances, noninvertible transforms, oversized buffers and triangles that collapse at `f32` precision are errors.

The result is one `Geometry`, not a hierarchy. Node transforms, visibility, placement overrides, materials and wind aren't included. Bake separate groups for different materials or independently moving parts. Cache a few poses rather than baking every frame: this reduces the number of transforms you update, not the number of triangles drawn.

For gradients, pass `try scene.triangles(vertices, indices, colors)` a separate array of straight `0xAARRGGBB` colors, one per vertex. It copies the array. An empty or omitted array means white. Baking multiplies source colors by instance tints in display RGBA, rounding to bytes. At draw time, lit surfaces convert RGB to linear light before interpolation; unlit surfaces use display RGB. These colors multiply the material, texture and any new placement and instance tints.

## Keep a view or take a picture

Rendering uses [std.gfx](std-gfx.md#choose-a-device), currently Linux x86-64 with OpenGL ES 3 or Vulkan. This offscreen example holds one frame still while the live view changes. An unlit material makes the color check independent of the lights.

```y,check
import std.scene;
import std.gfx;
import std.img;

def picture() -> Result<void, scene.Error> {
    let device = try gfx.open()
    defer device.close()
    let renderer = try scene.renderer(device)
    defer renderer.close()
    let world = new scene.World()
    let paint = new scene.Material(color: 0xffff0000, unlit: true)
    world.mesh(scene.box(), paint)
    let camera = world.add(new scene.Camera())
    camera.position.z = 3
    let view = try renderer.view(camera, 96, 96)
    defer view.close()
    let still = try view.snapshot()
    defer still.close()
    assert !(try view.update())
    paint.color = 0xff0000ff
    let now: img.Image = try view.capture()
    assert now.pixel(48, 48) == 0xff0000ff
    assert (try still.capture()).pixel(48, 48) == 0xffff0000
}
if let { error: e } = picture() { eprintln(e.message); exit(1) }
```

- `view.update()` draws only when needed. Each view tracks changes independently, even if two views share a camera. Rendering never advances your simulation.
- `view.live()` refreshes and lends you its changing GPU texture. `view.snapshot()` refreshes and copies it to a texture **you close**. `view.capture()` reads pixels back to the CPU. A material borrows its texture; never render into a texture the same draw samples.
- For one frame, `camera.render(renderer, w, h)` returns an owned texture. Use `renderer.render_into(camera, target)` to reuse your own storage. For live presentation and input see [std.viewport](std-viewport.md).

## Layer translucent surfaces

For smoke or tinted glass, use `new scene.Material(color: 0x60fff2de, transparent: true)`. Supply straight (not premultiplied) colors. Opacity is the product of the material, texture, vertex color, placement tint and per-instance tint alphas. By default `transparent` is false: even `0x00ff0000` writes red with zero alpha and writes depth, without blending.

The renderer draws opaque surfaces first, then blends translucent surfaces in display RGB before camera effects. They test against opaque depth without changing it. Use an opaque background for ordinary scenes. Lit translucent surfaces receive lighting and shadows but don't cast shadows or contribute indirect light, even when emissive. Picking is independent: set `mesh.blocks = false` or `batch.mesh.blocks = false` to pick through smoke.

Meshes and batches draw farthest first by the camera depth of their transformed bounds centers. Ties keep world insertion order. A batch stays one draw in **instance insertion order**. Neither triangles nor intersecting surfaces are sorted individually. Both sides of a closed sphere contribute, so start with a low alpha for smoke.

## Smooth edges and grade a camera

`new scene.Camera(antialias: true, vignette: 0.12)` smooths stair steps and darkens the corners slightly. Set `saturation: 0.0` for grayscale. `vignette` ranges from 0 to 1; `saturation` and `contrast` range from 0 to 2, neutral at 1. These settings belong to the **shared** camera resource. All views of its placements update when you change them.

For a soft glow around lanterns or fire, try `new scene.Camera(bloom: 0.4)` or adjust `camera.camera.bloom` on a placement. Strength ranges from 0 (off) to 1. Bloom selects bright **display RGB** after tone mapping and fog, not HDR radiance or just emissive materials. Any bright pixel can contribute, including the sky or an unlit sign. Increasing emission past clipping won't strengthen the halo. It doesn't light objects or use depth to stop glow at silhouettes. The renderer screens the blurred highlights into the sharp image before grading, without changing alpha. Fully transparent pixels neither contribute nor receive glow.

Use `post` to change several settings without replacing the shared lens. It preserves omitted values and returns the camera resource:

```y,check
import std.scene;

let world = new scene.World(sky: new scene.Sky())
world.shadow_map = 1024
world.sun_softness = 0.04
let lens = new scene.Camera(antialias: true)
let camera = world.add(lens)
camera.position.z = 5
lens.post(exposure: 1.1, focus: 5.0, focus_range: 0.6, defocus: 0.4,
    occlusion: 0.65, occlusion_radius: 0.5, shafts: 0.35)
assert lens.antialias && camera.camera == lens
```

- `exposure` multiplies the view or render call's gain **before** tone mapping. Both default to 1 and must be finite and nonnegative. This needs no post pass.
- Set `opaque_output: true` only when the image entering post always has alpha one. Then antialiasing and defocus can filter RGB alone. Transparent layers blended over an opaque scene are fine. Leave it off for cutout images with transparent backgrounds, or if an unblended surface writes partial alpha. It does not enable effects or change blending.
- `focus` is a positive distance along the optical axis. `focus_range` keeps that many world units sharp on **each** side of the plane. `defocus` (0–1) softens nearer and farther detail with a depth-aware disk, capped at 10 pixels.
- `occlusion` (0–1) darkens contacts. `occlusion_radius` is the positive world-space reach. It estimates nearby horizons from visible depth, not hidden geometry or light transport.
- `shafts` (0–1) integrates light along each viewing ray up to the first opaque surface. It requires an active outdoor sun shadow map. The mist is concentrated near `shadow_center.y`, thinning to zero at about 19% of `shadow_span` above and below. An off-camera roof can block the light. It is independent of distance fog.

All post effects default off. Together they need one full-size scratch target and one full-screen resolve per view. Occlusion and shafts share a half-size target and one additional draw. Bloom uses two quarter-size targets and three small draws. Sizes round up. `render_into` uses a GPU copy (including depth for depth effects) to keep caller depth intact. These are spatial effects, not temporal reconstruction. They affect the rendered image, including in-world screens, **not** the UI surrounding the view. Depth effects use opaque geometry: a translucent pane doesn't stop a shaft or set focus depth.

## Budget the lighting

A world starts with sky and sun. To light a dark room yourself, use `new scene.World(daylight: false)` and place a `new scene.PointLight()` away from the object. `roughness` and `metallic` affect lit materials. `unlit` bypasses shading on the object; `emission` can still light its surroundings.

`world.emission_gain` (default 1) scales **only the light emitted onto other surfaces**. To keep a bright marker from lighting the floor, set `marker.emission_gain = 0` on its mesh placement. A placement overrides the world value rather than multiplying it; `marker.reset_emission_gain()` restores inheritance. Negative gains act like zero. This changes neither the visible surface nor ordinary reflected sunlight. Both reflected and emitted light need `world.indirect > 0`.

`world.sun` points **toward** the sun. `world.sunlight` controls its strength; `world.ambient` controls sky fill. `world.sky_color` (default white) tints that fill. The renderer converts its RGB channels to linear light before multiplying.

Use `new scene.World(sky: new scene.Sky())` for a distant sky following the sun and fill. Without a sky the background is a solid `world.background` color. A sky is one depth-tested draw between opaque and transparent geometry; it neither writes depth nor adds another light. It rotates with the view but has no parallax. `new scene.Sky(source)` accepts trusted GLSL ES 3 defining `vec3 sky(vec3 ray, vec3 sun, vec3 sunlight, vec3 ambient, float seconds)`. `ray` is the unit world direction **away from** the eye. `sun` is the unit direction toward the source (zero when off); `sunlight` and `ambient` include strength. Return linear RGB radiance; exposure and tone mapping follow.

Set `world.fog_density` above zero to fade lit surfaces toward `world.fog_color` after tone mapping. Beyond `world.fog_start` units from the camera, the fraction of the original display RGB remaining is `exp(-density * (distance - start))`. Start and density default to zero (no fog). Fog color starts at the world's initial background color. Unlit markers and panels bypass both fog and sky tint.

Both lighting modes use at most eight active point lights. Choose a mode according to what should cast shadows:

- **Room** (default, `world.shadow_map = 0`): up to 30 simplified shadow shapes and 24 samples for diffuse bounce and emission. Batches receive light but do not supply these shapes or samples.
- **Outdoor**: set `world.shadow_map = 512` for a 512 by 512 filtered sun shadow map. Choose a size within `device.max_size`. Set `world.shadow_center` near the action and `world.shadow_span` to the full side length in world units (default 32). A smaller span resolves finer shadows but covers less ground. The center snaps to texels. Use a nonzero sun direction even for an emission-only scene. Point lights are unshadowed in this mode.

If a continuous opaque floor bounds all visible surfaces **and light shafts** from below, set `world.receiver_floor = some(y)` to its lowest world-space Y. With the sun above the horizon the outdoor renderer can then reject entire batches whose shadows cannot reach the view. It still includes offscreen casters, wind, the filter footprint and nearby diffuse sources. Leave this `none` (the default) over holes or open space.

Closed solids with outward-facing triangles can set `meshNode.cull_back = true` (or `batch.mesh.cull_back = true`). Rasterization then keeps only counterclockwise fronts in eye, depth and shadow passes. Mirrored transforms reverse winding. Use the default, two-sided rendering, for sheets, cutouts and views from inside a surface. This doesn't change geometric picking.

Outdoor shadows include batches and off-camera casters inside the light's view. Set `meshNode.shadows = false` to leave a caster out. With shadows enabled and `world.indirect > 0`, nearby surfaces also receive one approximate diffuse bounce from the first layer visible to the sun. A red wall can tint a white floor; an emitting screen can contribute even with `sunlight = 0`. Small sources and hidden layers can be missed. Set `world.indirect = 0` for shadows alone. `world.shadows = false` disables the outdoor bounce as well as shadows.

For a sparse lattice on a large map the renderer expands the reflective records once on the GPU into a reusable RGBA32F texture (at most 2048×1024). One texel holds the unit normal and depth, its neighbour radiance and edge fade. This adds one draw, not a readback. A large front-lit, map-free `scene.plane` can use its exact normal instead of a quantized one. For that plane the renderer also skips self-reflections and disks facing away from a whole lattice cell. At the map edge it retains the full stencil. Devices without floating-point color targets, small maps and lattices over the scratch budget decode directly. Both paths use the same disk neighbourhood and midpoint visibility tests.

`world.sun_softness` (0–1) adds a distance-dependent penumbra outdoors. Zero keeps the base filtered shadow. Try 0.04: contacts stay tight while tree crowns cast softer shadows. The search is bounded in shadow texels. It cannot resolve arbitrary area lights.

`world.cloud_shadows` (0–1, default off) attenuates outdoor sunlight independently of solid casters. Set `world.cloud_scale` to the cell width (positive, default 12) and `world.cloud_height` to the projection altitude (default zero). Advance `world.time` in seconds. To share moving weather between the host, lighting and cloud geometry, use [a checked cloud field](std-shader.md#shape-the-weather).

With cloud shadows and `shadow_map >= 256`, a renderer on a float-color device computes the repeating cloud lattice once in one half of a 512×256 RGBA32F target. The other half holds `g.lattice` cells from −128 through 127 on each axis for non-instanced surfaces. Only clouds wrap. Solid surfaces can fetch four exact corner values together. Textured draws, shafts, reflected light and smaller maps evaluate the same integers directly. Wind, interpolation and the custom weather field remain live in both paths.

## Add relief without changing geometry

`new scene.Material(texture: paint, normal_map: normals, orm_map: packed, roughness: 1, metallic: 1)` borrows three textures using the same UVs. Use either map independently. The base paint is display RGB; **don't gamma-correct the maps**.

- RGB normals encode −1 to +1 in tangent space. +X follows U, +Y follows V, +Z points out. The shader derives a frame per triangle, handles mirrored UVs and falls back to the mesh normal on a collapsed UV chart. Relief changes lighting, not the silhouette, shadow geometry or picking.
- Packed ORM: **R** attenuates ambient and indirect light, **G** multiplies roughness, **B** multiplies metallic. Set both material factors to 1 to use the map directly. Map alpha is ignored.
- Unlit surfaces ignore both maps. Lit surfaces use them before custom shading. Outdoor bounce sources use mapped normals and metallic; indoor source proxies use mesh normals and scalar metallic. Neither evaluates the custom shader for bounce. Keep textures open while in use. GPU writes to a map invalidate views just like a paint change.

## Customize a lit surface

A `Shader` supplies a trusted GLSL ES 3 function, not a complete program. This one makes a panel glow green as time advances. The dark world makes the effect easy to see.

```y,check
import std.gfx;
import std.scene;
import std.color;

const STYLE = "void shade(vec3 offset, vec2 uv, float seconds, " +
    "inout vec3 albedo, inout vec3 normal, inout vec3 glow, inout float roughness) " +
    "{ glow = vec3(0.0, seconds, 0.0); }"

def panel() -> Result<void, scene.Error> {
    let device = try gfx.open()
    defer device.close()
    let renderer = try scene.renderer(device)
    defer renderer.close()
    let world = new scene.World(daylight: false)
    world.shadow_map = 128
    let paint = new scene.Material(shader: new scene.Shader(STYLE))
    world.mesh(scene.plane(), paint)
    let camera = world.add(new scene.Camera())
    camera.position.z = 2
    let view = try renderer.view(camera, 64, 64)
    defer view.close()
    assert color.green((try view.capture()).pixel(32, 32)) == 0
    world.time = 1.0
    assert color.green((try view.capture()).pixel(32, 32)) > 0
}
if let { error: e } = panel() { eprintln(e.message); exit(1) }
```

`offset` is relative to the mesh node origin in world axes, not to each instance. `normal` is in world space. `albedo` and `glow` are linear RGB; `glow` starts with the material's emitted light. The function changes visible shading, not the material used to estimate bounce. Use material `emission` to light other objects.

Inside `shade`, `sceneView()` points toward the eye and `sceneSun()` toward the sun. `sceneSky()` and `sceneSunlight()` return linear RGB **including** ambient gain or solar strength. `sceneSunVisibility(unitNormal)` returns the shadow fraction visible to a sun-facing surface, zero for a back-facing one. This is an extra shadow lookup; the regular lighting pass already accounts for shadows. Use it for additional effects, not to darken the albedo a second time.

Share a shader instead of rebuilding it each frame. Invalid source and combining a shader with `unlit` cause render errors. Set `paint.shader = none` to restore the built-in shading. `world.time` starts at zero; advance it yourself in seconds, for example from a [fixed tick](std-game.md).
