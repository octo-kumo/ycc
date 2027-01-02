# World, placements and views

[Design index](README.md) · Proposed contracts and syntax, not current APIs.

## Place a resource more than once

### D07. A resource describes; a node places

A `World` owns a forest of nodes. A reusable `Mesh` combines geometry with one or more materials, a `Camera` describes a lens and render preferences, and a light describes a source. Adding any of these creates a new typed node. The result exposes the common spatial operations and the properties appropriate to that resource. Empty nodes group children. Adding a model or prefab returns a group with access to its placed descendants, not an opaque flattened mesh.

```text
let bulb = new scene.PointLight(intensity: 10)
let kitchen = world.add(bulb)
let hall = world.add(bulb)
kitchen.position = vec3(2, 3, -1)
hall.position = vec3(6, 3, -1)
```

Adding `bulb` to another world is fine. Reparenting an existing node is a different operation. Moving a hierarchy between worlds needs explicit instantiation or transfer; a node cannot silently belong to both. Shorthands such as `world.mesh(geometry, material)` should create the same placement as the long form.

### D08. Inherit live defaults, override locally

An unset property reads through to the resource. Assigning to the node sets an override, even if the value currently equals the default. Resetting the override resumes inheritance. This is not copying all resource properties at insertion time.

| Operation, in order | Kitchen intensity | Hall intensity |
|---|---:|---:|
| Add both nodes | 10 | 10 |
| `bulb.intensity = 20` | 20 | 20 |
| `kitchen.intensity = 5` | 5 | 20 |
| `bulb.intensity = 30` | 5 | 30 |
| Reset kitchen's intensity override | 30 | 30 |

Apply the same distinction to a mesh's material slot, instance tint, camera settings and emission. Editing a shared material intentionally affects all its users; editing one node's tint must not mutate the material. Transforms, hierarchy, local visibility, active animation players and per-instance pose belong to the node. Geometry, textures, programs and clip data can be shared. Exposure and temporal history belong to a view. Render batching must preserve these distinctions.

## Spatial contract

### D10. Local by default

`position`, `scale`, `euler` and `orientation` are relative to one parent. Provide explicit world accessors such as `world_position` and `world_orientation`, point/direction conversions and reparenting that can preserve local or world space. Reject cycles. In column-vector notation `world = parent_world * local`. A world-space edit or keep-world reparent computes `inverse(new_parent_world) * desired_world` before committing the change.

A rotated child of a nonuniformly scaled parent may have shear. Translation, quaternion and diagonal scale cannot represent every such matrix. Preserve exact matrices where supported; a request that requires an unsupported decomposition or a singular inverse must fail explicitly and leave the hierarchy unchanged. Decide matrix-backed editing versus rejection before finalizing setters. Do not silently approximate physical shapes. Invalidate descendants and dependent bounds, not unrelated worlds.

### D11. Explicit rotation representations

`orientation` is the ordinary unit quaternion representation. `euler` is an alternate way to read and set that orientation, not a second independent state. Provide world counterparts, `rotate_y`, `look_at` and related helpers; avoid an ambiguous `rotation` field. Compare rotations by effect, not Euler component equality or quaternion sign. Near a singularity, an Euler read can choose a different equivalent triple. Specify and test axis order, multiplication order, handedness and degenerate look directions before shipping. See [angles](language.md).

### D13. Large worlds without a special mode

Store world positions and compose CPU transforms in double precision (Y `float`). Subtract the view origin **before** narrowing to GPU `f32`. Keep nearby geometry in local `f32` where appropriate. Suggested conventions: one unit is one metre, right-handed, +Y up, cameras look down local −Z, seconds and kilograms. Convert imported conventions at the boundary.

A camera at 1,000,000,000 m and a vertex 0.25 m farther away must not collapse to the same GPU point. Two distant cameras must work at once without moving the logical world. Apply the same origin convention to previous-frame transforms, culling, shadows, GI and picking. Partition spatial data; do not imply that a single giant `f32` physics island will be precise.

Use reversed-Z with floating-point depth where supported. Logarithmic depth is an optional depth encoding for difficult ranges, **not** a logarithmic coordinate system or different perspective. It cannot recover precision lost by subtracting two already-rounded positions. Nonlinear projections and planetary simulation are not prerequisites.

## Render without ticking

### D25. A view persists between frames

A camera node determines the world, pose, lens and inherited settings. A `View` combines it with a consumer's dimensions, quality settings, post-processing state, jitter, motion history and exposure. A UI viewport gets a persistent implicit view keyed by UI context and stable widget identity; provide an explicit key for repeated or reordered items. Expose explicit views for precise control. A one-shot call need not allocate history indefinitely.

Two views of one camera at different sizes do not share temporal buffers. Two consumers displaying **the same feed** do share its render. World-space light caches and immutable assets can be shared by many views. A camera cut, incompatible projection change, lost device or target replacement invalidates the affected history, not the user's world. Resizing one window must not reset the other.

### D26. Different outputs, different lifetimes

| Proposed operation | Result and cost |
|---|---|
| `ui.viewport(camera, key: "room")` | Layout element, persistent view, automatic redraw and input routing. No CPU image. |
| `new scene.View(camera)` | Explicit persistent consumer. Use distinct views when histories must be independent. |
| `try camera.render()` | Stable GPU snapshot. Later renders cannot overwrite these pixels while the result is held. |
| `camera.live(fps: 15)` | Demand-driven texture, optionally rate limited. Changes over time; not a snapshot. |
| `try camera.render_into(target)` | Write to a caller-owned compatible texture. Reuse it only in valid submission order. |
| `try camera.capture()` | Owned CPU `img.Image`. Explicit readback may wait; provide asynchronous completion where required. |
| `try camera.run()` | Preview with presentation and managed controls. Not a prerequisite for other outputs. |

For example, move the [preview sphere](README.md) between two snapshots without running a loop:

```text
camera.post(exposure: 1.0, bloom: false)
let before = try camera.render(width: 512, height: 512)
defer before.close()
sphere.position.x += 0.25
let after = try camera.render(width: 512, height: 512)
defer after.close()
// Both textures can be displayed together. Neither call advances simulation.
```

Specify dimensions for offscreen work when there is no desired presentation size. Expose lens, named post settings and render options separately from presentation. A GPU return need not block for device completion: subsequent reads must observe its producer through a dependency or a fence. Reject incompatible size, usage, format, device or simultaneous read/write before submission. Never hide a CPU round trip inside a viewport, feed or ordinary render. On hosts that cannot block, expose a genuinely asynchronous capture rather than blocking the event thread.

### D72. Preview controls are a convenience

Frame the subject with `fit`, using bounds from geometry or the [manifest](assets.md). Use a predictable fallback for empty or point bounds. Offer orbit controls by default in a preview. Outside previews, opt in to orbit, fly, first-person, third-person, follow, editor or custom controllers. Merely sampling a camera must not install controls or steal keys. An active widget gets its [input](ui.md) before navigation.

## Ownership and deletion

### D27. Explicit boundaries and automatic retention

Offer `Assets` scopes, `close` and `defer` for predictable teardown. Also design compiler-supported lifetime management for external resources so ordinary users need not manually balance every shared reference. [Y's collector](../book/09-memory-and-lifetimes.md) does not release GPU objects. The design must work without depending on a collector or finalizer timing, including with `--gc=never` where supported. The compiler mechanism is open; use explicit boundaries in early slices.

Proposed rule: releasing an asset scope drops its leases and cancels otherwise unowned requests. A live placement or snapshot retains what it needs independently. Deduplication tables are not permanent owners. Physical residency of reloadable data is separate from logical lifetime. Destroying an owning world or device is stronger than dropping an asset lease.

### D28. Dangling handles cannot silently retarget

| Relationship | On removal or close |
|---|---|
| World → hierarchy | World owns nodes. Removing a subtree invalidates its handles; closing a world invalidates all its nodes. |
| Handle, binding, parent lookup, view or live feed → node | Non-owning, validity checked. Report invalid use, cancel subscriptions and captures, and stop scheduling work. A displayed feed may use a documented fallback. |
| Placement → resource | Retain shared data while in use. Removing one placement must not break others. |
| GPU submission → referenced allocations | Keep them until completion, even after the last user handle closes. Only then recycle pooled storage. |
| Snapshot → rendered pixels | Independent of later scene edits or world teardown. Still subject to device loss. A completed CPU capture is independent of the device. |

A proposed implementation checks owner identity, slot and generation on access, including late asynchronous completions. Reuse of a slot must never make a stale node valid again. Normal absence, such as a missing optional child, is distinct from use after close. Define the diagnostic for invalid property syntax alongside the fallible method API. This does not require general-purpose weak references in Y.
