# Rendering and light transport

[Design index](README.md) · Targets and proposed techniques, not benchmark results.

Aim for convincing light on simple forms. A sunlit red wall should tint a nearby white wall. Moving a bright screen out of the camera's field of view should not switch off its light. Neither effect should require authored light probes, baked maps, hardware ray tracing or a film-quality renderer.

## Hardware and backend selection

### D36. Capabilities before quality labels

Describe real features and limits: renderable/filterable formats, depth precision, texture sizes, sample counts, storage access, compute, synchronization, timestamps and presentation support. Derive rendering tiers from these, not the API name or vendor. A requested **requirement** must succeed or return a typed diagnostic listing the missing capability and rejected candidates. A preference can degrade and should report what was chosen.

Illustrative tiers, not final hardware thresholds:

| Path | Example capability | Consequence |
|---|---|---|
| Portable raster | GLES 3-class or WebGL 2, no general compute assumed | Depth-tested geometry, physical UI, direct lights, shadows where available, environment and cheaper indirect approximations. |
| Dynamic lighting | Suitable formats, compute or equivalent update path, adequate memory and bandwidth | Progressive world-space GI, better reflections and temporal reconstruction. |
| Enhanced | Higher budgets or optional acceleration features | More coverage, lower latency, denser sampling, optional traced effects. |

Fallback may lower fidelity; it must not change input blocking, remove required content or silently claim a disabled feature. For example, a sky term is not dynamic color bleeding. A program requiring that effect must be able to reject the sky-only path. Ordinary UI can still run in software if 3D initialization fails.

### D37. Hybrid adapter and backend selection

1. Enumerate usable backend/adapter pairs for the host and presentation surfaces. Filter by required features, limits and compatibility with an existing shared device.
2. Respect explicit backend/device selection and power preferences. Rank automatic candidates using platform knowledge, device class, available memory, driver behavior and workload. Preserve a reason for every rejection.
3. Use cached measurements when valid. Offer an **opt-in** short representative benchmark; do not block every startup on a benchmark. Key results by adapter, driver, backend, workload profile and renderer version.
4. On initialization failure try the next allowed pair, not a forbidden fallback. Expose the selection and the actual tier. Observe frame timing for adaptation and future selection. Do not migrate live resources between GPUs on a timing spike.

“Automatic” cannot guarantee the fastest backend for an unknown scene. Test manual overrides, an unsupported required feature, a failing first adapter and stale cached results. On device loss invalidate dependent GPU state and histories, recover reloadable resources where possible and explicitly report unrecoverable outputs. Keep logical UI and world state independent of the lost device.

## Image formation

### D70. Natural and sharp by default

Use stable, initially fixed exposure, sensible tone mapping, legible edges and restrained effects. Make auto exposure, bloom, color grading, depth of field, motion blur, film grain and stylization explicit options or presets, not requirements for a pleasing result. Camera defaults can be changed with named post options; view histories stay independent. Tone mapping is a display transform, not input to the light solver.

### D71. Configurable daylight in a new world

Start with an inspectable sky, sun and indirect illumination on capable hardware. Changing the sun should affect the sky and incoming light coherently. Users may replace the environment, disable daylight or ask for an empty world. Do not invent a floor, hidden geometry or a second invisible studio rig. Adding a lamp must not remove the sun. Preview framing is a camera convenience, not an effect of creating a world.

### D73. Physical relationships, artistic controls

Use linear HDR lighting, distance falloff, directional shadows and plausible diffuse/specular energy sharing. Support familiar relative controls and optional physical quantities such as lumens for a source, lux for an illuminance and color temperature for a tint. Make the conversion and units explicit. Provide artistic multipliers for direct, indirect and emissive contributions without requiring the user to understand photometry. Do not make a camera exposure adjustment increase the energy seen by neighboring objects.

### D74. One composable material model

Use a metallic/roughness PBR material with base color, normal, roughness, metallic, occlusion, emissive, alpha mode and optional features. Provide presets such as matte, metal, glass, unlit and display, rather than unrelated material hierarchies. Support texture slots, typed parameters, instance overrides and material slots per primitive. Interpret color textures as color and normal/roughness data as data. Preserve imported alpha, sidedness and sampler choices.

A [surface shader](language.md) computes material inputs and participates in engine lighting. A fully custom shader controls its output and must opt into or supply the auxiliary passes it needs. Do not silently assume that a custom transparent or displaced surface casts a correct shadow or contributes a usable GI proxy. Cache variants by features and layout, not by every numeric parameter.

### D75. Respect the geometry

Preserve valid authored normals, tangents, seams and hard edges. When normals are missing, follow format semantics first (including flat normals for glTF triangle primitives without normals); otherwise choose geometry-aware flat, smooth or angle-limited generation. Allow explicit overrides and regenerate tangents when necessary for normal mapping. Transform normals correctly under nonuniform scale. Low polygon count is not a request for vertex-only lighting, forced faceting or discarding detailed normal maps.

### D76. Geometry can change

Support vertex displacement, CPU- and GPU-generated procedural meshes, streamed vertex/index data and topology replacement. Optional implicit/SDF geometry is an advanced path. Each producer supplies bounds or a conservative expansion, an update/version contract and, where possible, previous positions or motion. Updating topology invalidates dependent acceleration data, picks, shadow caches and affected lighting. A changed silhouette without valid motion needs temporal rejection, not a guessed velocity. See [picking](ui.md) and [physics](simulation.md) for consumers that cannot necessarily use the same GPU representation.

## Dynamic global illumination

### D14. A measurable integrated-GPU goal

**Target:** 1920 × 1080 output at 60 FPS on Intel Iris Xe for a representative low-poly scene with convincing indirect light. That is about **16.67 ms per displayed frame**. **Initial estimate:** reserve 3–5 ms of GPU time for indirect lighting; revise from captures. The CPU and GPU overlap, so adding unrelated per-pass averages is not a valid frame-time measurement. This is not a promise for arbitrary Iris Xe configurations, scene complexity or every backend.

Use a room with a window, white receiver, red wall or sofa, moving character, glowing blue cube and a door to a dark corridor. Include a detailed normal-mapped prop and an interactive monitor. Record the exact GPU, memory configuration, driver, power mode, backend, native and internal resolutions, triangle/light counts, warm-up, run duration, time percentiles, memory and quality settings. Compare both fixed internal resolution and adaptive operation. Report shader compilation and cold streaming hitches separately. A desktop GPU screenshot cannot establish this target.

### D15. Immediate direct light, progressive indirect light

Apply direct-light edits to the next rendered frame. Aim for a visible indirect response within **1–2 frames** and a stable result in roughly **100–300 ms** after a local change under the target workload. These are tuning targets, not guaranteed deadlines. Expose automatic and explicit quality, update budget, responsiveness and off controls. Stop scheduling refinement when converged; resume for relevant changes. An offscreen render or capture should have an explicit choice between current accumulation and a bounded refinement request.

The algorithm is **not selected**. Test this approach first:

1. Keep a sparse world-space representation of important surfaces, occupancy, incoming light and emission. Compare probes, surface samples and coarse voxel structures against the room, not against a feature checklist.
2. Invalidate the old and new affected regions on edits. Include shadows, changes in what light can reach, and emitters outside the view. Prioritize newly exposed or changed cells and bound update work.
3. Estimate diffuse bounce and visibility; filter in space and time while rejecting samples across walls and disocclusions. Keep energy bounded so feedback cannot brighten a static room indefinitely.
4. Reuse world-space results across views. Add screen-space detail if helpful, never as the sole source of indirect illumination. Keep temporal reconstruction for each view separate.

Compare GI on/off with exposure and bloom locked. A white receiver near the red surface must gain red relative to a neutral control. Rotating away from the source must not erase that tint. Opening the door must admit light; closing it must remove stale illumination without leaking straight through the wall. Measure change over time and residual noise, not only a converged still.

### D16. Rigid motion is first-class

Handle creation, movement, removal and material changes of rigid objects without manual rebakes. Cache steady regions automatically. Deforming meshes may use updated coarse proxies, bounds or reduced-rate samples, while still receiving light at the rendered surface. Offer per-object policies such as automatic, full, approximate, receive-only and excluded. Define and report the selected interpretation when a tier lacks a requested representation.

### D17. Emission actually illuminates

By default on the dynamic path, bright emissive materials contribute indirect light, including animated textures, video and in-world `std.ui`. Support world defaults and object overrides for participation, strength and update budget. Separate albedo, visible radiance, indirect contribution and optical bloom. A decorative screen can glow without illuminating a room; a HUD never injects light. A shared UI texture is generated once, but **each physical placement** emits at its own location.

Track content revisions and estimate flux from linear radiance and emitting area, not texture resolution. Downsample or gather on the GPU where possible. Limit updates for video without freezing the last color forever. Test a blue-to-red screen transition with bloom off, two placements, one override and an unchanged logical UI rendered at two raster sizes.

### D18. Reflections are hybrid

Combine environment maps and local probes for coverage, screen-space reflections for visible detail and explicitly requested planar mirrors for accurate reflected views. Higher tiers may add traced detail. When a hit leaves the screen, fall back smoothly rather than turning black. Account for roughness, mirror clipping, visibility masks, recursion and resolution costs. A mirror is a render dependency, not an implicit way to operate the reflected UI.

## Keeping the frame responsive

### D78. Preserve light before native 3D resolution

Enable adaptive quality by default with a user-selected frame-time goal, bounds and a fixed-quality escape hatch. Under GPU pressure reduce internal 3D resolution and reconstruct before sacrificing the lighting that gives the scene its character. Bound secondary views and expensive effects. Use hysteresis and a recovery window to prevent oscillation. A CPU bottleneck needs different action, not endless resolution cuts. Expose timings and effective settings. Preserve native output UI, logical hit coordinates, simulation rate and required features.

### D79. Native temporal reconstruction with fallback

Build a Y temporal path using jitter, motion vectors, depth, exposure compensation, history rejection and disocclusion handling. Test thin edges, fast silhouettes, skinned meshes, scrolling text, changed video and camera cuts. Treat animated displays as changing content, not just moving rectangles. Reconstruct the scene before drawing the native HUD. Use spatial AA/upscaling or native rendering when history or capabilities are insufficient. Offer explicit quality, sharpness, AA and scale choices. Reset or reproject history deliberately when origin or resolution changes; never reuse unrelated view history.
