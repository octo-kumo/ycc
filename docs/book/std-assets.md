# std.assets — Load a static model

Use `assets.load("chair.glb")` for a local file or `assets.decode(bytes)` for a self-contained model in memory. Both return `Result<scene.Model, assets.Error>`. Neither needs a graphics device. Load once, then place the model in one or more [worlds](std-scene.md).

## Place two copies

Here the whole glTF file fits in a string. The base64 buffer holds three positions: the origin, one unit right and one unit up. Move the second triangle without changing the first.

```y,runnable
import std.assets;
import std.json;
import std.scene;

let source = json{
    asset: { version: "2.0" },
    nodes: [{ name: "Flag", mesh: 0 }],
    meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }],
    buffers: [{ byteLength: 36, uri: "data:application/octet-stream;base64,AAAAAAAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAgD8AAAAA" }],
    bufferViews: [{ buffer: 0, byteLength: 36 }],
    accessors: [{ bufferView: 0, componentType: 5126, count: 3, type: "VEC3", min: [0, 0, 0], max: [1, 1, 0] }]
}
if let { value: model } = assets.decode(json.stringify(source).bytes()) {
    let world = new scene.World()
    let first = world.add(model)
    let second = world.add(model)
    second.node.position.x = 2
    second.meshes[0].tint = 0xff66bbff
    assert first.meshes[0].mesh == second.meshes[0].mesh
    assert first.find_node("Flag")!.world_position.x == 0
    assert second.find_node("Flag")!.world_position.x == 2
} else { exit(1) }
```

`world.add(model)` returns a `ModelNode`. Its extra root `node` moves or removes the entire placement. `find_node` returns a live group only for a unique, nonempty name. For duplicates, match `model.parts[i]` to `first.nodes[i]`. Parts are in parent-before-child order; `parent` is a part index or −1, `source` the original file index. `first.meshes` follows part order, then primitive order.

Treat the model hierarchy as read-only. `model.materials` contains explicit materials in file order. Changing one changes every copy using it. Assign a placement's `material` or `tint` instead for a local change. To frame just that copy use `try camera.fit(second.node)`.

## Choose export settings

- Export static glTF 2.0 JSON or binary GLB. The loader selects the default scene, otherwise the first scene, or all root nodes if there are no scenes. Include at least one triangle mesh. Use nonsingular translation, rotation and scale, or a matrix that decomposes into them without shear.
- Use triangles with float positions, optional float normals and optional `TEXCOORD_0` (float or normalized unsigned byte/short). Unsigned indices are optional. Missing normals produce flat faces. The loader flips the V coordinate for the renderer.
- For vertex paint, export one `COLOR_0` per position as `VEC3` (RGB) or `VEC4` (RGBA). Use floats in `[0, 1]` or normalized unsigned bytes or shorts. Align each vertex attribute to four bytes, including padding between integer RGB triples. `COLOR_1` and higher sets are unsupported.
- Vertex colors multiply the material's base color. The loader converts linear RGB to display RGB in `geometry.colors` (`0xAARRGGBB`). It preserves straight alpha (opaque for RGB), but opaque materials ignore alpha. Missing colors leave the array empty, equivalent to white.
- Use opaque base color, roughness and metallic factors. Emission must be proportional to the base color, and vertex paint must not change any emitting channel. Omit textures, images, cameras, animations, skins, morph targets, extra vertex attributes, sparse accessors and extensions. This is a subset loader, not a general glTF validator.
- Prefer a GLB or embedded base64 buffers. Only `load` reads external buffers, on Linux with procfs. Use relative paths like `data/chair.bin` below the model directory, without symlinks, dot components, URL escapes or network URLs. Stick to ASCII letters, digits, underscores, hyphens and internal dots.

Report `e.message` on failure. `e.code` distinguishes `io`, `invalid`, `unsupported` and `limit`. Limits include 64 MiB for the source file, 8 MiB for JSON, two million vertices and six million indices. Generating flat normals can expand a shared vertex into several. For each primitive the vertex budget counts the larger of the expanded vertex count and the source color count.
