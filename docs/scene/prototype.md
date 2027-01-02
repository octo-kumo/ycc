# First prototype and delivery plan

[Design index](README.md) · The room is runnable. The acceptance checklist below describes the target, not a claim of full coverage on every device.

## Try it

From the compiler root, run `./ynew run examples/scene/main.y` on Linux x86-64 with X11. On the monitor, change the lamp, drag the slider and type a label. Stand the book up and check what it blocks. For a headless frame use `./ynew run examples/scene/main.y -- --capture study.png`. Run `make dev SUITES=scene` for repeatable input, image and lifetime checks. Set `GFX_BACKEND=gles` or `GFX_BACKEND=vulkan` to test a particular [driver path](../book/std-gfx.md#choose-a-device).

| Working slice | Evidence and limits |
|---|---|
| Values and raster stages | [Copy semantics](../../test/y/native/t1116_value_records.y), [inline storage](../../test/y/native/t1122_value_storage.y), [properties](../../test/y/native/t1124_properties.y) and [checked stages](../../test/y/native/t1123_raster_stages.y). Vertex and fragment functions use a restricted Y subset. |
| Devices and surfaces | [Multiple windows](../../test/scene/gfx_windows.y), [workload profiling](../../test/scene/gfx_profile.y), [windowed calibration](../../test/scene/gfx_profile_x11.y), [depth](../../test/scene/depth.y), [blending](../../test/scene/gfx_blend.y), [compositor](../../test/scene/compositor.y) and [independent contexts](../../test/y/native/t1120_ui_surfaces.y). Linux x86-64, offscreen or X11, GLES 3 and Vulkan. Explicit close, not automatic ownership. |
| World, lenses and views | [Placement and hierarchy](../../test/y/native/t1127_scene_world.y), [camera snapshots and picking](../../test/y/native/t1128_scene_picking.y), [persistent views](../../test/scene/views.y), [post effects](../../test/scene/post.y) and [adaptive resolution](../../test/scene/resolution.y). Spatial filtering, no temporal reconstruction. |
| Physical UI | [Room](../../test/scene/room.y), [composition](../../test/scene/composition.y) and [nested surfaces](../../test/scene/nesting.y). Picking uses CPU triangles, not arbitrary shader deformation. |
| Lighting | [Off-camera bounce](../../test/scene/bounce.y), [emission](../../test/scene/emission.y), [atmosphere](../../test/scene/lighting.y) and [translucency](../../test/scene/translucency.y). Bounded proxy lighting indoors or a single sun-view layer outdoors, not full scene tracing. Transparent draws are sorted by object or batch, not per triangle. |
| Materials and optics | [Normal and ORM maps](../../test/scene/maps.y), [surface light inputs](../../test/scene/surfaces.y), [sky](../../test/scene/sky.y), [soft sunlight](../../test/scene/sun.y), [depth-aware focus, contact shadows and sun shafts](../../test/scene/optics.y). Shafts sample real sun depth but resolve at half size. Post effects compose before the outer UI. |
| Resources and scale | [Static glTF/GLB](../../test/y/native/t1131_assets.y), [vertex colors](../../test/y/native/t1140_asset_colors.y), [instancing](../../test/scene/instancing.y) and [baked poses](../../test/scene/bake.y). Baking combines geometry and tints, not materials. No streaming asset compiler yet. |
| Beyond the room | [Fixed steps](../../test/y/native/t1132_clock.y), [actions](../../test/y/native/t1134_input.y), [animation](../../test/y/native/t1137_anim.y), [audio mixing](../../test/y/native/t1138_audio_mix.y) and [planar contacts](../../test/y/native/t1139_physics.y). These are foundations, not an ECS or general rigid-body solver. |

### D38. Prove both directions in one room

Open a normal `std.ui` application containing a 3D viewport. In the viewport, orbit a camera around a small furnished room. A physical monitor on the desk shows a real `std.ui` button, slider and text field. Use the button to switch a lamp, drag the slider to change its intensity and type a label. A moving object between the camera and monitor must hide the corresponding pixels **and** block new clicks. The room should show direct light, shadows and a visible change in diffuse bounce.

This tests one complete path, not two disconnected demos. It is a stronger first milestone than a scene viewer, a compiler feature list or an impressive static image. The prototype is not the Iris Xe performance sign-off or the full GI solution.

```text
window events -> outer UI -> viewport -> camera ray -> hit/UV -> monitor UI
                                                                  |
                                                             lamp edit
                                                                  |
monitor UI -> GPU texture -> room material + lighting -> view texture -> outer UI -> present
```

Use small procedural geometry, a single rigid monitor and CPU ray/triangle picking first. Place the monitor at an oblique angle and include a partly moving occluder so an incorrect rectangular overlay is easy to spot. A coarse, bounded one-bounce approximation is enough to test the lighting path if it actually responds to moving or changing a source. A fixed ambient tint or bloom is not a bounce.

**Proposed first host:** Linux with GLES and an offscreen test path. The existing [GLES UI backend](../../src/y/std/ui/ui_gles.y) already draws offscreen and the [parity test](../../test/ui/parity.y) compares it to software. Reuse that foothold, not its single-window assumptions. Allocate explicit color and depth attachments for the scene; do not depend on a window's default framebuffer having depth. This is a way to reduce the first bring-up, not a decision that GLES wins automatic backend selection.

### D83. Incremental vertical slices

Introduce language features when a real consumer can test them. Keep each step runnable and keep prior steps working. Do not land an entire compiler redesign, five graphics backends or a game framework before showing an interactive result.

| Slice | Smallest useful result | Acceptance before moving on |
|---|---|---|
| 1. Vertex data, window and device | Plain value elements and the vector/matrix operations needed to transform a small vertex buffer. Minimal `std.window` and `std.gfx` open, clear, resize, present and close. | Copies do not alias; indexed writes persist; reference fields fail to compile. Confirm host stride/offsets and transformed points. Clear two independent targets, resize one, close either first, and run headless. |
| 2. Y raster pipeline | A typed Y vertex/fragment pair draws indexed, depth-tested geometry into a GPU target. | Validate stage mismatches and incompatible layouts before drawing. Verify a nearer triangle wins in both draw orders, texture sampling, viewport coordinates and resource retirement after submission. Keep [compute dispatch](../../test/y/native/t1061_gpu_dispatch.y) working. |
| 3. UI contexts and textures | Render two independent UI contexts offscreen. Sample a UI texture in a draw and show a GPU texture inside the UI. | Same widget names do not share focus or state. Placing one shared surface twice does not double-render it. Preserve existing software/headless UI behavior and GPU parity. Count zero full-frame CPU transfers on the composition path. |
| 4. World and camera | Add computed accessors, shared resources, typed placements, local transforms, a lens, a persistent view and a simple material. Render the room in a viewport. | Exercise [live defaults and overrides](world.md), a nested component write with a side-effecting index, reparent failure without partial mutation, a distant camera, independent views and a snapshot that stays unchanged. |
| 5. Working physical monitor | Route events through the room, add controls, shadows, changing indirect light, invalidation and sleep. | Pass the room checks below on the real GPU path. Retain a repeatable headless input trace and diagnostic capture. Document the actual limitations of the first backend and lighting approximation. |
| 6. Expand from real uses | Introduce signals with invalidation, `bind` with animation, `inout` with mutable value consumers, automatic external-resource ownership with lifetime tests, and asset generation with the first compiled model. | Each addition must have a small non-engine example, positive and negative tests where applicable, and an engine consumer. No language feature is a prerequisite merely because it appears in the long-term plan. |

Use explicit scopes and `defer` before automatic external-resource handling is available. An event-driven prototype need not wait for reactive syntax. The first five rows collectively deliver the first end-to-end milestone; a standalone triangle is only a checkpoint.

## Adding another slice

For compiler changes follow the [pass map](../compiler/README.md), [test conventions](../../test/SUITES.md) and repository bootstrap workflow. Add positive and negative fixtures, check formatting, diagnostics, backend parity and editor behavior, and update public docs only for working behavior. For UI extraction keep [widget state](../../test/y/native/t746_ui_state.y) and [renderer parity](../../test/ui/parity.y) as regression anchors. A GPU test skipped for lack of hardware is a coverage gap, not a pass on that backend.

## Room acceptance checklist

| Exercise | Observable result |
|---|---|
| Orbit, move and resize | Monitor pixels follow the actual mesh and depth. Click all four corners and the center at oblique angles and two DPI scales. Hits match the rendered controls, including after a target resize. |
| Occlude half the screen | The exposed half remains interactive. New presses behind the occluder do nothing. A press on a disabled widget does not fall through the solid monitor. |
| Drag and type | An existing slider drag retains capture outside the panel. Release or loss of focus clears it. Text, including `W`, goes to the focused field, not navigation. One button press toggles once even after repeated UI descriptions. |
| Change the lighting | With exposure fixed and bloom off, direct light changes immediately. A neutral receiver changes color near a lit colored surface. Panning the source out of view while keeping the receiver visible does not delete valid offscreen bounce. Removing the source from the world does. |
| Add another consumer | Two views see the same lamp and model state without sharing history. No simulation or input event is doubled. Removing a view does not destroy the world. |
| Inspect frame data | Trace GPU producer/consumer ordering, draws, target allocations, readbacks and CPU waits. No CPU image copy between the two UIs and the scene. Explicit diagnostic capture is counted separately. |
| Leave it still, then resume | After illumination converges and timed work stops, rendering sleeps. Input wakes it. Repeated resize, teardown and re-open do not grow live allocations indefinitely or revive stale handles. |

Test visual behavior with fixed camera poses and image comparisons, and behavior with assertions on event counts, logical coordinates, state and timings. Capture the selected backend, device, driver and quality settings with results. Distinguish a software baseline, a hardware run and a measured [performance target](rendering.md).

## After the room

These are separate deliverables, not reasons to postpone slice 1. Their order can change with evidence.

- **Portability:** bring up each backend with the same target, depth, shader, color and presentation tests. Verify capability fallback, manual selection and device loss on actual hosts.
- **Lighting and throughput:** compare indirect techniques on the reference room and corridor, profile on Iris Xe, then add reconstruction, adaptation, reflections and larger scenes. Report quality and frame-time distributions together.
- **Composition:** exercise nested viewports, feedback cycles, independent/mirrored surfaces, changing topology, asynchronous picks, IME and custom interaction rays.
- **Content:** import a model, build a typed manifest, stream two instances under pressure and reload while preserving edits. Then scale to bulk instances and optional authoring tools.
- **Simulation:** replay the same game headless and with multiple views. Add physics, character animation and audio by working examples. Later solvers, advanced acoustics, scripting and modding do not gate the renderer.
