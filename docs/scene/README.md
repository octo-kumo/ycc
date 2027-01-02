# std.scene design

The renderer should be useful for one interactive model in an ordinary application as well as a large, streamed game world. Neither drawing nor embedding a model should start a game engine. The first proof is a [room inside a UI, with a working UI inside the room](../../examples/scene/main.y).

The numbered decisions record the direction, **not a list of implemented features**. Except for the preview below, examples in this directory illustrate proposed contracts. Performance numbers are targets, not measurements. See [prototype status and tests](prototype.md) for the boundaries and the Handbook for current APIs: [scene](../book/std-scene.md), [viewport](../book/std-viewport.md), [graphics](../book/std-gfx.md) and [assets](../book/std-assets.md).

| Read next | Question it answers |
|---|---|
| [Prototype and delivery plan](prototype.md) | What do we build first, and how do we know it works? |
| [World and views](world.md) | What do I place, mutate, render and own? |
| [Windows, UI and input](ui.md) | Which pixels and which widget does a click reach? |
| [Rendering and lighting](rendering.md) | What should the scene look like, at what cost, on which hardware? |
| [Assets and authoring](assets.md) | How do glTF, typed handles, streaming, live edits and prefabs interact? |
| [Simulation, animation and sound](simulation.md) | What runs without a camera, and who can move an object? |
| [Y language support](language.md) | Which compiler changes pay for themselves, and when? |

## A first program

On Linux x86-64 with X11, `preview` fits the camera, opens a window, enables orbit controls and runs the event loop. Drag to turn, scroll to zoom and close the window to return.

```y
import std.scene;
import std.viewport;

let world = new scene.World()
let clay = new scene.Material(color: 0xffc47656)
let sphere = world.add(new scene.Mesh(scene.sphere(), clay))
let camera = world.add(new scene.Camera(antialias: true))
if let { error: e } = viewport.preview(camera) { eprintln(e.message); exit(1) }
```

Keep `world`, `sphere` and `camera`. For a custom application, use `camera.fit()` or set the pose yourself, then show the camera inside `std.ui` or render offscreen. The world owns placements, not the window, device or event loop.

## What changes from the original sketch?

| Keep | Change | Why |
|---|---|---|
| `new World()` and `world.add(...)` | Accept supported resource types and return typed placements. Don't require `T extends Y3DObj`. | [Y record extension](../book/05-records-and-maps.md) merges fields; it does not establish subtype polymorphism. A reusable mesh also has no single parent or position. |
| `Mesh(geometry, material)` | Share geometry, material and shader programs; keep overrides on placements. | Tinting one chair must not recolor a thousand instances or duplicate a thousand meshes. |
| Camera settings and named post options | Put the transform on a placed camera and temporal state on a view. | The same lens can drive two windows at different sizes, frame rates and exposure histories. |
| Easy `render()` | Don't pass the world again to a placed camera. Distinguish a viewport, GPU snapshot, live texture, target write and CPU capture. | Returning “a frame” hides synchronization, ownership and whether the image can change under the caller. |
| A convenient default loop | Never advance simulation from drawing, layout or picking. | A second viewport, shadow pass or UI redraw must not advance the game. |

## Product boundaries

### D01. One product, optional game facilities

`std.scene` can render once, run a preview, embed in another host or run continuously. `std.game` adds time, entities and coordination through the same public interfaces available to an application. It must not be the only way to drive input, animation, physics or audio. A server can simulate without initializing a GPU; a thumbnail job need not link an ECS, physics solver, mixer or UI.

### D02. Share graphics, not application state

Extract `std.gfx` below both renderers. Keep `std.ui` usable on its own, including the current software and headless paths. Share GPU textures and synchronization on a compatible device, not CPU images or backend-specific texture IDs. A practical dependency split is:

| Module | Owns | Does not own |
|---|---|---|
| `std.window` | Native windows, event pump, DPI, cursor, platform services | GPU selection, widget state |
| `std.gfx` | Adapters, devices, queues, buffers, textures, pipelines, render targets, presentation and completion | Windows' event loops, scene objects |
| `std.ui` | Widget identity, layout, focus, accessibility, paint lists and UI surfaces | Scene traversal, simulation |
| `std.scene` | Hierarchy, cameras, lights, materials, picking, views and render scheduling | A mandatory UI, window or game loop |
| `std.input`, `std.anim`, `std.physics`, `std.audio` | Independently usable services | Implicit ownership of a world |
| `std.game` | Optional orchestration, fixed ticks, gameplay entities and systems | Private renderer privileges |

Use a narrow producer/consumer interface for a drawable surface, its invalidations, input routing and lifetime. A UI viewport consumes a view; a scene material consumes a UI surface. Put the glue where both are used, not in mutually importing modules. Rendering dependencies can form cycles even though module imports cannot. See [UI composition](ui.md).

### D03. Native Y graphics backends

Target Vulkan, Direct3D 12, Metal, WebGPU and OpenGL ES, including a WebGL 2-compatible path. Implement the backends in Y against the platform APIs, with small host bridges where required. Do not depend on a mandatory third-party translation runtime. This is a target list, not a claim that every [compiler target](../TARGETS.md) already hosts these APIs.

[Current `std.gpu`](../../src/y/std/gpu/gpu.y) provides compute, not a render API. Reuse compatible device, submission and shader machinery below both APIs as it becomes available. Do not open a second implicit device to run a compute pass on a render target. Sharing requires compatible device identity, resource usage and synchronization; otherwise request an explicit transfer or report an error. Keep existing compute programs working.

[Current UI presentation](../../src/y/std/ui/ui_sys.y) includes GLES, D3D11, Metal, WebGL and software paths. Migrate by platform, preserving existing behavior until there is parity. D3D11 compatibility for UI does not make D3D11 a new scene backend. Software UI is not a promise of a software 3D renderer.

### D39. First-class standard library design

Use `std.scene`, not `y3d`, `std.3d` or an experimental namespace. Design for the flat `std` API from the start. Use `new` for pure construction, methods for stateful operations, module verbs for fallible I/O, typed `Result<T, Error>` for failures and `T?` for ordinary absence. Keep shared `Color` conventions. Publish Handbook entries, runnable examples, editor support and target availability **as slices ship**, not as if this design were already implemented.

## Decisions still to prove

The architecture does not decide the exact language grammar or ABI, the winning GI representation, tier thresholds, a portable shader toolchain, the prefab file syntax or bit-for-bit behavior across different machines. Each needs an experiment or a narrower specification at its first consumer. The [delivery plan](prototype.md) separates those experiments from requirements for the first interactive room.
