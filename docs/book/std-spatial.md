# std.spatial — Transform points and directions

A point has a location. A direction does not. Move a model three units to the right and turn it a quarter turn around the vertical axis. Where does its forward tip land?

## Apply a local transform

```y,runnable
import std.spatial;
let up = spatial.vec3(0, 1, 0)
let forward = spatial.vec3(0, 0, -1)
let turn = spatial.axis_angle(up, spatial.deg(90))
let at = spatial.vec3(3, 0, 0)
let model = spatial.trs(at, turn, spatial.vec3(1, 1, 1))
let tip = model.point(forward)
let facing = model.direction(forward)
assert (tip - spatial.vec3(2, 0, 0)).length() < 1e-9
assert (facing - spatial.vec3(-1, 0, 0)).length() < 1e-9
if let some(undo) = model.inverse() {
    assert (undo.point(tip) - forward).length() < 1e-9
}
```

[std.scene](std-scene.md) uses the same right-handed coordinates: `+Y` up and local `-Z` forward. Positive rotation about Y turns forward toward `-X`. Angles are radians; `deg` converts degrees to radians. Compare rotated results with a tolerance, not exact equality.

`trs` applies local scale, then rotation, then translation. Only `point` adds the translation. Change the last scale component to 2: the tip moves to x = 1 and the direction now has length 2. Use `.unit()` if you only need its orientation.

## Turn a scene node

`spatial.euler(x, y, z)` rotates about fixed axes X, then Y, then Z. A [scene node](std-scene.md) exposes this rotation as `euler` and the underlying quaternion as `orientation`. `q.to_euler()` returns an equivalent triple, not necessarily the numbers you entered. Y stays between −π/2 and π/2; at gimbal lock X is zero. To keep counting turns, track the angle yourself rather than reading it back from the node.

## Compose without losing precision

- Vectors, quaternions and matrices are value records. Assigning one copies its components. Vector multiplication is component by component; use `.dot()` or `.cross()` for those products.
- Matrices have four columns. `parent * child` applies the child first. `inverse()` handles invertible affine transforms, not perspective. `decompose()` also rejects shear, which can arise when rotating under a nonuniform scale.
- `perspective` takes vertical field of view, width divided by height, and positive near and far distances in increasing order. Multiply a four-component point by the projection and divide by its resulting `w`; `point()` alone does not do this.
- Keep world coordinates in binary64. For a distant object, use `model.relative(eye).to_f32()` to subtract the camera position **before** narrowing to the 16 column-major floats used for upload. Narrowing first can erase small offsets.
- To reuse a buffer, call `model.relative(eye).write_f32(dst, offset)` with room for 16 elements starting at `offset`. For a scene batch, put the distant origin on `batch.mesh.position` and pass small local offsets to `batch.place`.
