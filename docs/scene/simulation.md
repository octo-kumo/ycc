# Simulation, animation and sound

[Design index](README.md) · Proposed contracts and syntax, not current APIs.

`std.game` is a convenient host, not the definition of a scene. A product viewer may need a single tween and no fixed ticks. A headless server may need fixed ticks, physics and gameplay with no scene. A game may present the same simulation in five windows. These are all normal uses.

## Time and entities

### D45. Hybrid clocks

Use a configurable fixed simulation step (proposed default 60 Hz) plus variable-rate application and presentation updates. Provide manual stepping, pause, time scaling, bounded catch-up, interpolation and independent real-time clocks for tools and UI. An input edge belongs to one tick, even if multiple ticks are due. A presentation turn may contain zero, one or several ticks. Adding a view or repeating a UI layout must never add a tick.

A proposed turn, with explicit synchronization points:

```text
collect input and completions once
for each due fixed tick:
    sample tick input; establish authoritative region readiness
    run ordered gameplay and animation intent; apply structural barrier
    resolve movement targets and solver coupling; step physics
    publish authoritative poses and events; apply structural barrier
update variable-rate application and cosmetic work once
interpolate presentation poses; update audio listeners; render due views
```

Specify which clock drives an animation or timer. On a long stall, expose backlog and the chosen catch-up policy. Do not silently discard authoritative ticks in a deterministic mode. A paused game can still operate a menu or an editor. `render()` never calls `step()`.

### D46. Determinism is optional and scoped

For the same build, platform, enabled deterministic solvers, settings, seed, initial state and tick-indexed inputs, replay should reproduce authoritative state. Do not promise cross-platform floating-point bit identity. Use stable iteration and merge order, controlled random streams, fixed time and explicit availability barriers. Wall-clock timing, visual LOD, asynchronous completion order, render jitter and adaptive quality must not determine gameplay. Reject an incompatible authoritative solver or move it to cosmetic work.

Replay the same input trace headless and with several views at different refresh rates. Compare authoritative state per tick, including after a slow frame, a region transition and a pause. Compare state, not screenshots or physical audio timing.

### D47. Optional ECS with an object interface

Offer familiar object methods and typed component iteration over the same data, not two competing sources of truth. An entity may have no scene node, one node or several visuals. A node need not be an entity. Keep entity identity stable while component storage moves. Make links, ownership and teardown explicit; removing a decorative mesh does not implicitly destroy its gameplay owner. `std.game` must be usable without initializing graphics.

### D50. Structural changes are deferred during iteration

Immediate value writes through permitted [mutable access](language.md) are visible according to system ordering. Spawn, destroy, add and remove operations requested during iteration go to a command buffer. Do not relocate components or invalidate an active iterator. Publish at declared barriers, not at unpredictable worker-completion times.

A proposed rule: the current query retains its original membership. A pending spawn yields a handle for queued initialization but does not join the query until publication. Destruction invalidates the handle at the barrier. Define ordering for duplicate commands, destroy-then-write and spawn-then-destroy; diagnose invalid sequences. A query that spawns one child per original member must terminate after visiting the originals exactly once.

### D51. Parallelize registered systems conservatively

Keep ordinary `each()` sequential and predictable. A registered system declares or exposes component and resource reads/writes, dependencies and phases. Permit automatic parallel execution only when access sets, captures and side effects are proven compatible. Two readers may run together; a writer and a reader of overlapping data need ordering. Serialize unknown aliases, opaque callbacks and thread-affine operations. Respect explicit ordering and diagnose cycles. Merge deferred commands in stable logical order in deterministic mode. Compare serial and scheduled runs on the same workload.

## Physics

### D52. Choose the solvers, not an all-or-nothing engine

Build a native multiphysics path in stages. Start with spatial queries, collision shapes, sweeps and a character controller; add rigid bodies, sleeping, constraints, contacts, triggers and continuous collision detection. Later offer vehicles, cloth, soft bodies, fluids, fracture and destruction as selectable capabilities. A game that only needs ray queries should not pay for rigid simulation or a fluid solver. No physics engine is required for [accurate UI picking](ui.md).

### D53. Coupling is explicit

Support two-way coupling, one-way influence and cosmetic-only simulation. A crate can push another crate; a coat can follow a character without moving it; sparks may have no authoritative effect. Specify the synchronization point, time step, substeps, shared quantities and direction of each exchange. Two-way exchange needs an agreed solve order or joint iteration, not two independent writers of the same transform. Cosmetic results cannot feed deterministic state.

### D54. Transform authority depends on the body

| Mode | Authoritative motion | Meaning of a direct pose edit |
|---|---|---|
| No body | Scene, animation or application | Normal immediate transform edit. |
| Static | Authored pose | Relocate explicitly and refresh affected spatial/contact data. Not a moving platform. |
| Kinematic | Gameplay or animation target | Submit a target for the next physics step so contacts observe the motion. |
| Dynamic | Solver in world space | Teleport, not sustained velocity. Preserve velocity by default, reset interpolation and offer explicit velocity/reset options. |

For normal dynamic motion use forces, impulses, velocities or constraints. Publish solver poses to presentation without feeding interpolated positions back as fresh commands. Discontinuous moves invalidate relevant motion history. Expose explicit operations when the caller needs a target, immediate teleport or different velocity policy.

### D55. Scene parenting is not a physical joint

Dynamic bodies remain in world space even under a visual parent. Derive local presentation from the solved pose when possible. Moving a group must not silently teleport, scale or inject velocity into its dynamic children. Distinguish a visual attachment, a kinematic follower, an articulated constraint and a compound collider sharing one body. Reject or clearly diagnose singular transforms, shear and unsupported scaling before creating inconsistent collision geometry.

### D56. Opt in per object

A plain mesh does not collide by default. Adding a body can choose an authored shape, automatically derive a suitable primitive, convex proxy or static mesh, or accept a manual override. Surface the chosen approximation and unsupported cases. Render LOD and material changes must not silently replace collision geometry. Collision layers, trigger groups, query masks and visual input blocking are independent.

### D57. Physics needs its own streaming policy

Predict required regions from active bodies, speed, stopping distance, planned movement and teleports, not only camera visibility. Keep supporting surfaces, nearby contacts and authoritative collision data resident. Provide explicit region preparation and a readiness barrier. If a fast vehicle outruns road data, wait, constrain entry or use an explicitly valid conservative proxy; do not simulate an absent road and repair the fall later. Deterministic sessions must make the same readiness decision independently of disk timing.

### D58. Native Y, extensible at the boundary

`std.physics` should work standalone in Y. `sim.add_solver(...)` can register built-in, custom Y or external solvers. Define owned data, declared inputs/outputs, ordering, resource lifetimes, events, error handling, thread safety and determinism capabilities. Keep foreign handles out of ordinary scene APIs. A custom solver must not require forking the renderer or game host.

## Animation and characters

### D59. Shared animation foundation

Put clocks, easing, curves, springs, tweens, timelines, sequencing, cancellation and completion in `std.anim`. Use it for a UI transition, a camera property or a gameplay value. Layer scene-specific clip tracks, skeletons, poses, morphs and blending on top. Share clip data, not playback state. A timeline can be sampled or manually stepped without a window. Bind targets through [typed bindings](language.md); do not keep a dead node alive by accident.

### D61. Retargeting and conflicts are visible

Proposed default: a new imperative animation replaces the conflicting one on the same target and channel. Offer queue, blend, additive, ignore and smooth spring retargeting. Distinguish starting a one-shot tween from declaratively following a target. Repeating a description with the same target must not restart a tween every pass. Define interruption, target death, completion delivery and competing writers. Respect reduced-motion preferences for UI without changing authoritative gameplay time.

### D62. Character animation beyond clip playback

Plan layers and masks, cross-fades, skeletal and morph animation, retargeting, procedural motion, inverse kinematics, foot placement and ragdoll blending. Separate simulation pose, rendered pose and any coarse deformation used by GI or collision. Make the order of solving and overrides inspectable. Motion matching is **not** a first-class goal. None of this should gate static model rendering.

### D63. Gameplay-led movement with optional root motion

Default to gameplay-controlled movement, ignoring clip translation for locomotion. Allow applying or extracting root motion, selecting axes and blending by state. Route desired motion through the active controller or body, then reconcile the animation with actual displacement. Support collision-aware warping and foot placement. Do not add a clip's translation a second time to a character already moved by gameplay. Test a walk into a wall and a transition from gameplay to an animation-driven action.

## Sound

### D67. Environment-aware spatial audio

Extend [current `std.audio`](../../src/y/std/audio.y) with a nonblocking mixer, sources, buses, streaming and spatial playback. Do not use a blocking `play` call in a frame callback. Support distance and directional response, stereo positioning, optional HRTF, occlusion, room/reverb zones and environmental transitions. Budget geometry queries and interpolate results outside the real-time mixing path. Advanced acoustic ray tracing is planned **later**, not required for the initial environmental path.

### D68. Listeners are not render passes

Offer a primary-camera listener by default when spatial audio is enabled, an independent listener pose, and explicit multiple listeners with weights or separate output routing. A thumbnail, mirror or second view must not multiply the mix. A remote camera feed carries no sound unless routed intentionally. Prevent unintended feedback on monitor feeds. A headless simulation need not open an output device. Verify listener changes, weighted split-screen, focus changes and scene teardown during playback.
