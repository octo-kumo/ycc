# std.physics — Find neighbors and move a crowd

Use a `Grid` for short-range queries on a plane. Add a snapshot of the moving objects, decide where each wants to go, then resolve contacts. The grid knows nothing about your renderer, clock, teams or movement rules. For a ground plane in a [3D scene](std-scene.md), use `spatial.vec2(position.x, position.z)`.

## Find the nearest target

```y,runnable
import std.physics;
import std.spatial as s;

let grid = new physics.Grid(s.vec2(-20, -20), s.vec2(20, 20), cell: 2.0)
let origin = s.vec2(0, 0)
let scout = grid.add(origin, layer: 1)
let beacon = grid.add(s.vec2(3, 4), layer: 2)
assert grid.nearest(origin, 5, mask: 2)! == beacon
assert grid.nearest(origin, 5, skip: scout)! == beacon
grid.remove(beacon)
assert !grid.nearest(origin, 5, mask: 2)
```

- A slot is a zero-based index, not a persistent ID. Keep your own objects in insertion order so a hit indexes that array. `grid.position(slot)` returns a value copy. `remove` makes a slot invisible immediately without renumbering other slots.
- A layer is a nonzero bit set (default `1`). `nearest` accepts any layer sharing a bit with `mask` (default all). It includes the radius itself and breaks ties by lowest slot. A miss is `none`. To exclude just yourself, use `skip`.
- The rectangle is inclusive. Queries use actual positions even outside it; those entries share edge cells. Use ordinary finite game coordinates where squared distances fit in a float. Choose a positive cell width close to a common search distance. The grid reserves one head per cell, up to 16,777,216 cells. Very large radii and crowded bins cost more to search.

## Let two bodies pass

The two walkers below have radius `0.5` each. Ask them to keep a little extra space if possible. The hard limit is a center-to-center distance of `1`.

```y,runnable
import std.physics;
import std.spatial as s;

let grid = new physics.Grid(s.vec2(-8, -8), s.vec2(8, 8))
let a = grid.add(s.vec2(-0.6, 0))
let b = grid.add(s.vec2(0.6, 0))
let goals = [s.vec2(-0.4, 0), s.vec2(0.4, 0)]
grid.separate(goals, spacing: 1.1, sidestep: 0.5)
assert goals[0].y < 0 && goals[1].y > 0
assert grid.position(a).x == -0.6
for i in 0..goals.length { assert grid.slide(i, goals[i], spacing: 1) != none }
assert (grid.position(b) - grid.position(a)).length() >= 1

// A fixed post of radius 1, plus the walker's own radius.
grid.exclude(s.vec2(3, 0), 1.5)
let end = grid.slide(b, s.vec2(1.6, 0), 1)!
assert end.x <= 1.5
grid.clear()
assert !grid.nearest(end, 10)
```

1. For each [fixed step](std-game.md), `clear()` and refill the same grid. This resets slots and static exclusions but retains the buffers. Keep one grid per independent simulation. Finish all snapshot queries before committing any movement.
2. Optionally call `separate` with one proposed endpoint per slot, including placeholders for removed slots. It updates the array, not the grid. One pass shares overlap corrections between active neighbors across all layers; this is a steering aid, not a guarantee. `sidestep` in `[-1, 1]` adds a tangential component to help break head-on ties. The default `0` pushes only along the contact normal.
3. Add circular exclusions with `exclude(center, radius)`. These constrain `slide` but don't appear in `nearest`. Set bounds and exclusion radii for the moving **center**. For a single circle without a grid, `physics.outside(point, center, radius)` projects an interior point onto the rim, choosing positive Y at the exact center.
4. Call `slide(slot, target, spacing, mask: ...)` in a stable order. Each successful endpoint becomes visible immediately. The solver clamps to the rectangle and retries contacts against exclusions and matching neighbors. If wedged, it tries to stay put. `none` means it found no valid placement and left the slot unchanged, for example when a new obstacle covers an occupied spawn. Try an alternate position. Spacing `0` disables point contacts, not static obstacles.

This is discrete endpoint resolution, not a swept collision test or a pathfinder. Use steps small compared with body diameters. Your simulation still chooses destinations and how to steer around a large obstacle.
