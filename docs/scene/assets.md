# Assets and authoring

[Design index](README.md) · Proposed contracts and syntax, not current APIs.

Keep three identities distinct: **the asset** (shared description), **the instance** (placed nodes and overrides) and **resident payloads** (replaceable geometry, textures and acceleration data). Closing a door changes an instance. Reimporting the door changes the asset. Evicting its high-detail mesh changes neither.

## Loading and compilation

### D29. Blocking, asynchronous and progressive loading

| Proposed operation | What the caller gets |
|---|---|
| `try assets.load(source)` | A usable resource or typed failure before return, where blocking is supported. |
| `assets.load_async(source)` | A cancellable asynchronous result with progress. Do not stall the window or simulation thread. |
| `assets.stream(source)` | A progressive resource that can be placed while finer data arrives. Expose readiness, errors and cancellation. |

All three share import, validation, deduplication and caching. Support raw glTF/GLB at runtime as well as compiled assets. Files, embedded data, memory and host-appropriate remote sources should feed the same importer. A memory buffer does not implicitly give permission or a base path to resolve arbitrary external files. Validate sizes, indices, counts, dependencies and supported extensions before allocation. Distinguish missing, invalid and unsupported data.

Share in-flight work; cancelling one request must not cancel other users' loads. Give decoding, GPU upload and publication separate budgets and progress. Publish coherent levels of detail at frame boundaries. A failure after partial success must be visible even if a placeholder remains drawable. On a host without synchronous I/O, use the asynchronous path rather than a fake blocking loop.

### D30. Incremental assets in `ycc`

Make asset declarations part of a `y.toml` project and incremental build, not a separate mandatory editor export. The exact configuration and command names remain open. Use a general mechanism with importers, not special cases for individual scene filenames in the type checker.

```text
source + transitive dependencies + import settings + tool version + target profile
    -> validated asset and stable public interface
    -> small manifest + independently addressable payload chunks
    -> embedded or external packaging
```

Track external buffers, referenced images and generated dependencies. Cache by content and the relevant options. Rebuilding after changing one albedo texture should not recompile unrelated models or invalidate Y callers whose typed interfaces are unchanged. A clean build must describe the same result as an incremental one. Keep output reproducible and diagnose the source location of import errors.

Possible build products include reordered mesh/index data, LODs, mip chains, target texture encodings, animation data, bounds, picking acceleration, GI proxies and collider descriptions. Only generate requested products. Preserve authored data and slot/primitive mappings needed by later interaction. Do not make a GPU-specific payload the only source of a server's collision data.

### D32. Typed interfaces for known assets

Expose generated, autocompletable nodes, material slots, clips and other exported members to Y and the language server. Bind to stable asset-local identifiers, not array offsets. A model resource can expose a clip or shared material; an instance exposes the particular placed door. A spelling sketch, assuming explicit exports named `door`, `paint` and `open`:

```text
let house = world.add(catalog.house)
house.nodes.door.visible = true
house.play(catalog.house.animations.open)
let paint = catalog.house.materials.paint
```

Diagnose removed exports, duplicate aliases, invalid identifiers and incompatible member kinds during development. glTF display names may be missing or duplicated. Allow explicit export mappings and supplied persistent IDs; do not silently pick the first `Door` after a reorder. Keep dynamic lookup and enumeration for runtime assets, including mods. No generated compile-time guarantees for an arbitrary URL.

### D33. Publish hierarchy before visual payloads

A compiled reference provides a lightweight manifest with hierarchy, stable IDs, local transforms, bounds, material and clip metadata, dependencies and chunk references. Placing it yields addressable nodes immediately, even when no detailed mesh is resident. Lazy internal storage is fine. A caller can override a transform, attach a behavior or select a clip without waiting for pixels. Payload arrival must not recreate those nodes or undo the edit.

Raw sources first need enough bytes to discover their structure. Expose that wait rather than promising instantaneous hierarchy for unknown data. Distinguish metadata available, minimum usable representation ready, requested detail complete, cancelled and failed. Completion of a request does not pin every byte forever.

### D31. Hot reload without losing the running scene

Watch development dependencies by default, allow manual reload, and omit mandatory watchers in production. Build and validate a replacement separately. On success, reconcile identities and publish atomically at a safe boundary; on failure retain the last working version and report the error. This is asset reload, not general Y code replacement.

Preserve compatible transforms, overrides, UI state, playback and physics state. Keep user edits separate from old imported defaults so unchanged defaults can update. Match stable IDs, not labels or positions. Where identity or type compatibility is ambiguous, diagnose and replace explicitly. Invalidate removed handles safely, cancel old work and ignore late chunks from a prior generation. Coordinate shape changes with the physics tick; a local watcher must not silently change a deterministic session.

## Residency and scale

### D34. Worlds may exceed memory

Manage continuous residency after the initial load. Track CPU bytes, GPU bytes, transient staging, pinned allocations and in-flight lifetimes. Prioritize projected coverage, expected motion, nearby regions, shadows, reflections, secondary views and indirect-light contributors. A main-camera frustum is not a complete demand signal. Use hysteresis near LOD and eviction thresholds.

Allow explicit budgets, priorities, pins, prefetch and region preparation. Drop reconstructible detail first, keep a coarse representation where appropriate and expose pressure when pins or minimum working sets exceed budget. Never claim that an impossible budget is satisfied by deleting logical nodes, gameplay, user state or collision data. Release GPU memory only after completion. [Physics residency](simulation.md) has a separate readiness barrier.

### D35. From ordinary nodes to bulk instances

Batch compatible placements automatically, including repeated imported meshes and lightweight per-instance properties. Do not merge draws across incompatible materials, ordering constraints, visibility policies or poses. Expose compact bulk storage for transforms and attributes, and GPU-generated instances where supported. Avoid an obligatory managed object per blade of grass.

An individual bulk item can become a regular node when its identity, resource and transform are available. Remove it from the batch exactly once, preserve its visible state and define what happens to its old handle. A procedural GPU-only population may need a supplied reconstruction function or explicit asynchronous extraction; report an unsupported request rather than inventing a transform or making an item disappear. Preserve per-instance picking IDs across compaction.

## Authoring

### D80. Code first, editor optional

Everything in the editor should be possible from Y. Build optional integrated previews, hierarchy and property inspectors, gizmos and asset diagnostics on public world, view, selection and override APIs. A code-only application runs without an editor process or editor serialization. Separate inspection of runtime state from deliberately saving authored changes.

### D81. Human-readable sources, optimized runtime representation

Support scenes, reusable prefabs, nested instances, inheritance and per-instance overrides. Store stable references, dependencies and intentional edits in reviewable text. Compile through the same asset pipeline as imported models. Reject dependency cycles and incompatible overrides. When a base prefab changes, inherit unmodified values and flag orphaned overrides. File syntax, version migrations and merge policy need a separate format decision; a `y.toml` build does not require TOML scene files.

### D82. Behavior is explicit

Allow both manual attachment from Y and compiler-validated Y components referenced by prefabs. Validate declared type, parameters, typed node references and dependencies before instantiation. Runtime asset data alone must not execute arbitrary code. Keep behavior ownership and destruction explicit, and keep render-only use free of gameplay registration. Runtime scripting and modding are later goals with separate trust, versioning and resource-limit decisions.

## Integration test to keep

Place the same compiled house twice before its textures arrive. Give one door an override. Stream detail in, edit one texture, reorder unnamed siblings, fail a reload, then load a valid replacement. Only matching identities survive; the override belongs to one house. Travel far enough to evict detail, return, and verify both doors still behave correctly. Repeat with one request cancelled, a delayed old upload and a pinned working set larger than the configured budget.
