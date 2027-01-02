# std.gpu — Dispatch a compute kernel

There are three separate jobs: compile a computation, put data on a device, and submit work. Test those boundaries independently. An ordinary Y array is not a device buffer.

Drawing triangles instead? The last two sections cover typed raster stages. Those use `gpu_raster` and `std.gfx`, not a `std.gpu` compute device. To customize just the material or background of a scene, use [std.shader](std-shader.md).

## Ask what is available

```y,native
import std.gpu;
println(gpu.devices().length)
```

A count of zero is a valid outcome. `gpu.open(index)` selects an enumerated device and `gpu.default()` can return an error when no hardware device is available. The implementation targets Vulkan on supported desktops and WebGPU on the web. For parallel CPU computation use [std.par](std-par.md).

## Select a device

```y,check
import std.gpu;
if gpu.available() {
    for info in gpu.devices() {
        println(info.index, ": ", info.name)
    }
}
```

Use the index from an entry, not a guess based on a device name. Runtime availability, the number of devices and the success of **opening** a device are three different facts. A software Vulkan implementation can appear in this list too.

## Open one enumerated device

```y,check
import std.gpu;
let devices = gpu.devices()
if devices.length > 0 {
    match gpu.open(devices[0].index) {
        { value: dev } => {
            println(dev.info.name)
            dev.close()
        },
        { error: e } => eprintln(e.msg)
    }
}
```

The second listing opens and closes the first enumerated device only. A list can be empty, even when the program compiled successfully. The next examples deliberately choose a CPU buffer device to avoid requiring a particular adapter.

## Test the buffer path without a GPU

```y,native
import std.gpu;
def round_trip() -> Result<[f32], gpu.Error> {
    let device = gpu.cpu()
    defer device.close()
    let buf = try device.upload_f32([1.0f, 2.0f])
    defer buf.free()
    buf.read_f32()
}
match round_trip() {
    { value: values } => println(values.length),
    { error: e } => eprintln(e.msg)
}
```

```output
2
```

The CPU device supports buffers and dispatch. `gpu.cpu(1)` is useful for deterministic workgroup tests without a hardware adapter. `device.is_cpu()` distinguishes it. For unsigned elements, match `upload_u32` or `alloc_u32` with `read_u32`. Match the upload and read element types. A size passed to `alloc_f32` counts elements, not bytes. Free the buffer before closing its device. With the two defers above that order follows automatically.

## Copy between buffers

```y,native
import std.gpu;
def copy_pair() -> Result<[i32], gpu.Error> {
    let dev = gpu.cpu()
    defer dev.close()
    let xs: [i32] = [3, 5, 8]
    let src = try dev.upload_i32(xs)
    defer src.free()
    let dst = try dev.alloc_i32(2)
    defer dst.free()
    try src.copy_to(dst)
    dst.read_i32()
}
match copy_pair() {
    { value } => println(value),
    { error } => eprintln(error.msg)
}
```

```output
[3, 5]
```

The destination has room for two elements. `copy_to` copies as much as fits, without resizing either buffer. Use the same device and element kind on both sides. If truncation would be a mistake in your program, check the sizes before copying.

## Keep unsigned elements unsigned

```y,native
import std.gpu;
def copy_words() -> Result<[u32], gpu.Error> {
    let dev = gpu.cpu()
    defer dev.close()
    let words: [u32] = [1, 255]
    let src = try dev.upload_u32(words)
    defer src.free()
    let dst = try dev.alloc_u32(2)
    defer dst.free()
    try src.copy_to(dst)
    dst.read_u32()
}
match copy_words() {
    { value: xs } => println(xs),
    { error: e } => eprintln(e.msg)
}
```

```output
[1, 255]
```

The destination size is **two elements**, not eight bytes. The buffer remembers the element kind. Changing just the reader to `read_i32` would not request a numerical conversion.

## Describe a kernel

```y,native
import std.gpu;
def double(w: WorkItem, xs: [f32]) compute -> void {
    let i = w.global_x()
    if i < len(xs) { xs[i] *= 2.0f; }
}
match gpu.kernel(gpu_kernel(double)) {
    { value: _ } => println("kernel ready"),
    { error: e } => eprintln(e.msg)
}
```

```output
kernel ready
```

`gpu_kernel` pairs the shader descriptor with a compiler-generated CPU group function. `gpu.kernel` checks that description. Only the shader string (`program.raw`) is serializable. There is no process address in it. A kernel decoded from that string alone can run on a compatible shader backend, but CPU dispatch reports error -30.

The first argument of a compute entry is `WorkItem`. Do not pass it at dispatch, return it, or capture it. The methods replace the former free-standing ID, shared storage and barrier intrinsics. Scalar callbacks for map, filter and reduce still take only their element arguments. Explicit local sizes in `gpu_kernel(fn, lx, ly, lz)` must be positive constants; the default is `64, 1, 1`.

## Work together within one group

Here is a kernel for **one group of four invocations** and a buffer of **four** elements. Each invocation exchanges its value with a neighbor. This example constructs the kernel and inspects its layout without dispatching it.

```y,native
import std.gpu;
def swap_pairs(w: WorkItem, xs: [i32]) compute -> void {
    let i = w.local_x()
    let tile = w.shared_i32(4)
    tile[i] = xs[i]
    w.barrier()
    xs[i] = tile[i ^ 1]
}
match gpu.kernel(gpu_kernel(swap_pairs, 4, 1, 1)) {
    { value: k } => println(k.local_x),
    { error: e } => eprintln(e.msg)
}
```

```output
4
```

The local IDs are 0, 1, 2 and 3. Flipping the low bit pairs 0 with 1 and 2 with 3. Every invocation must reach the barrier: the neighboring write must finish before the read. A return from only some lanes before the barrier is not a valid bounds check.

Use `w.local_x()` for the lane coordinate within its group, `w.group_x()` for the group coordinate and `w.size_x()` for the local size. `w.global_x()` equals `w.group_x() * w.size_x() + w.local_x()`. The same methods exist for y and z. The x axis varies fastest: use `grid[y][x]` or `volume[z][y][x]` on the host.

Declare `w.shared_f32(N)`, `w.shared_i32(N)` or `w.shared_u32(N)` as a top-level local with a constant size. `w.barrier()` ends one group phase. On the CPU one worker executes a whole group, looping over lanes in each phase and keeping live lane values separate. No worker waits for another lane. Only unconditional barriers and uniform range loops are supported. In a synchronized kernel, avoid early returns, break and continue. Have **all** lanes reach the barriers, using neutral values for out-of-bounds loads and guarding only the final stores.

## Submit and wait

This example runs with a one-worker CPU pool. Replace `gpu.cpu(1)` with `try gpu.default()` to use a supported hardware device.

```y,native
import std.gpu;
def double(w: WorkItem, xs: [f32]) compute -> void {
    let i = w.global_x()
    if i < len(xs) { xs[i] *= 2.0f; }
}
def run() -> Result<[f32], gpu.Error> {
    let dev = gpu.cpu(1)
    defer dev.close()
    let data = try dev.upload_f32([1.0f, 2.0f])
    defer data.free()
    let kernel = try gpu.kernel(gpu_kernel(double))
    let batch = try dev.batch()
    try batch.dispatch(2, kernel, [gpu.buf_arg(data)])
    let fence = try batch.submit()
    try fence.wait()
    data.read_f32()
}
match run() {
    { value: xs } => println(xs),
    { error: e } => eprintln(e.msg)
}
```

After the implicit WorkItem, arguments follow the kernel's parameter order. Wrap a buffer with `buf_arg` and scalar values with the matching `f32_arg`, `i32_arg` or `u32_arg`. A dispatch records work; submission returns a fence. Dispatch and wait return `Result<void, gpu.Error>`. Wait for completion before reading or freeing the buffer. A successful run doubles the values to 2 and 4.

`dispatch_2d` takes width and height. `dispatch_3d` adds depth. Supply the logical extent, not a workgroup count: the batch rounds each axis up to whole groups. `fence.poll()` can check readiness without waiting; it does not replace checking `wait()` for a completion error.

Separate dependent dispatches within a batch with `batch.barrier()`. For an elementwise float pipeline, the buffer helpers `map_f32`, `filter_f32`, `sort_f32` and `reduce_f32` provide higher-level operations. Retain the returned buffers and release each owner exactly once.

## Supply a scalar alongside a buffer

```y,check
import std.gpu;
def add_step(w: WorkItem, xs: [f32], step: f32) compute -> void {
    let i = w.global_x()
    if i < len(xs) { xs[i] += step }
}
def shift() -> Result<[f32], gpu.Error> {
    let dev = try gpu.default()
    defer dev.close()
    let data = try dev.upload_f32([1.0f, 4.0f])
    defer data.free()
    let k = try gpu.kernel(gpu_kernel(add_step))
    let batch = try dev.batch()
    let args = [gpu.buf_arg(data), gpu.f32_arg(0.5f)]
    try batch.dispatch(2, k, args)
    let fence = try batch.submit()
    try fence.wait()
    data.read_f32()
}
match shift() {
    { value: xs } => println(xs),
    { error: e } => eprintln(e.msg)
}
```

The first argument varies by index. The second is the same half unit for every invocation. The two answers should be 1.5 and 4.5. A scalar is not a one-element buffer. Pass the argument kinds in the same order as the parameters.

## Order two dependent passes

```y,check
import std.gpu;
def double(w: WorkItem, xs: [f32]) compute -> void {
    let i = w.global_x()
    if i < len(xs) { xs[i] *= 2.0f }
}
def twice() -> Result<[f32], gpu.Error> {
    let dev = try gpu.default()
    defer dev.close()
    let data = try dev.upload_f32([1.0f, 4.0f])
    defer data.free()
    let k = try gpu.kernel(gpu_kernel(double))
    let batch = try dev.batch()
    let args = [gpu.buf_arg(data)]
    try batch.dispatch(2, k, args)
    batch.barrier()
    try batch.dispatch(2, k, args)
    let fence = try batch.submit()
    try fence.wait()
    data.read_f32()
}
match twice() {
    { value: xs } => println(xs),
    { error: e } => eprintln(e.msg)
}
```

The intermediate values are 2 and 8. The second pass reads those same slots, so its inputs depend on writes by the first pass. The final answers should be 4 and 16. The batch barrier separates **dispatches**. A `w.barrier()` inside `double` would instead synchronize a single workgroup within one dispatch. The fence serves a third purpose: the host waits for the submitted work.

## Assign one invocation to each cell

Map the six elements of a buffer to two rows of three. Predict the value at column 2, row 1.

```y,check
import std.gpu;
def mark(w: WorkItem, out: [i32], width: i32) compute -> void {
    let x = w.global_x()
    let y = w.global_y()
    if x < width && y < 2 {
        out[y * width + x] = (10 * y + x) as i32
    }
}
def grid() -> Result<[i32], gpu.Error> {
    let dev = try gpu.default()
    defer dev.close()
    let data = try dev.alloc_i32(6)
    defer data.free()
    let k = try gpu.kernel(gpu_kernel(mark, 2, 2, 1))
    let batch = try dev.batch()
    let args = [gpu.buf_arg(data), gpu.i32_arg(3 as i32)]
    try batch.dispatch_2d(3, 2, k, args)
    let fence = try batch.submit()
    try fence.wait()
    data.read_i32()
}
match grid() {
    { value: xs } => println(xs),
    { error: e } => eprintln(e.msg)
}
```

The flat result should be `[0, 1, 2, 10, 11, 12]`. This is the same layout as the [CPU grid](std-par.md). Each group is two cells wide. A logical width of three requires **two groups**. Column 3 belongs to a group but not to the data. Testing only a flat index could let that column write into the next row. Check each coordinate instead.

## Stack two planes

```y,check
import std.gpu;
def label(w: WorkItem, out: [u32], first: u32) compute -> void {
    let x = w.global_x()
    let y = w.global_y()
    let z = w.global_z()
    if x < 2 && y < 2 && z < 2 {
        let i = (z * 2 + y) * 2 + x
        out[i] = (first + z) as u32
    }
}
def planes() -> Result<[u32], gpu.Error> {
    let dev = try gpu.default()
    defer dev.close()
    let data = try dev.alloc_u32(8)
    defer data.free()
    let k = try gpu.kernel(gpu_kernel(label, 2, 2, 1))
    let batch = try dev.batch()
    let args = [gpu.buf_arg(data), gpu.u32_arg(7 as u32)]
    try batch.dispatch_3d(2, 2, 2, k, args)
    let fence = try batch.submit()
    try fence.wait()
    data.read_u32()
}
match planes() {
    { value: xs } => println(xs),
    { error: e } => eprintln(e.msg)
}
```

The first four cells are in plane 0 and take the value 7. The next four take 8. The local depth is one; the **global** depth is two. Using a local z coordinate for the label would give both planes the same value.

## Generate a map kernel from a scalar function

```y,native
import std.gpu;
def square(x: f32) compute -> f32 { x * x }
match gpu.kernel(gpu_map_kernel(square)) {
    { value: k } => println(k.n_bufs),
    { error: e } => eprintln(e.msg)
}
```

```output
2
```

The function describes the computation for one number. The generated kernel has two buffers: the input and a separate output. Pass the kernel to `input.map_f32(k)` and check the result before using the new buffer. Free that output even if you still need the input.

The related helpers have different contracts:

- `gpu_filter_kernel` takes a predicate from `f32` to `bool`. `filter_f32` computes flags, then compacts the matching values on the host.
- `gpu_reduce_kernel` takes a pair of `f32` values and produces one `f32`. `reduce_f32` combines adjacent pairs and includes the seed once. With an empty input it returns the seed.
- `sort_f32` returns a buffer but currently sorts on the host. Include transfers when comparing timings.

## Sort a buffer on the host

```y,native
import std.gpu;
def ordered() -> Result<[f32], gpu.Error> {
    let dev = gpu.cpu()
    defer dev.close()
    let src = try dev.upload_f32([3.0f, 1.0f, 2.0f])
    defer src.free()
    let sorted = try src.sort_f32()
    defer sorted.free()
    sorted.read_f32()
}
match ordered() {
    { value: xs } => println(xs),
    { error: e } => eprintln(e.msg)
}
```

```output
[1.000000, 2.000000, 3.000000]
```

Sorting returns another buffer. This works even on `gpu.cpu()` because the current implementation reads values back, sorts on the host and uploads the result. The next steps really dispatch work and need a compute device.

## Map into a separate buffer

The following three programs use `gpu.default()`. Check the selected device before running them. Each example uses the same resource pattern so you can concentrate on the operation.

```y,check
import std.gpu;
def square(x: f32) compute -> f32 { x * x }
def squares() -> Result<[f32], gpu.Error> {
    let dev = try gpu.default()
    defer dev.close()
    let src = try dev.upload_f32([2.0f, 3.0f])
    defer src.free()
    let kernel = try gpu.kernel(gpu_map_kernel(square))
    let dst = try src.map_f32(kernel)
    defer dst.free()
    dst.read_f32()
}
match squares() {
    { value: xs } => println(xs),
    { error: e } => eprintln(e.msg)
}
```

Expect 4 and 9, in that order. The scalar function knows nothing about indices. The compiler-generated map kernel reads one element, evaluates `square` and writes to the corresponding position in the output.

## Keep matching values

```y,check
import std.gpu;
def positive(x: f32) compute -> bool { x > 0.0f }
def selected() -> Result<[f32], gpu.Error> {
    let dev = try gpu.default()
    defer dev.close()
    let src = try dev.upload_f32([3.0f, -2.0f, 1.0f])
    defer src.free()
    let kernel = try gpu.kernel(gpu_filter_kernel(positive))
    let dst = try src.filter_f32(kernel)
    defer dst.free()
    dst.read_f32()
}
match selected() {
    { value: xs } => println(xs),
    { error: e } => eprintln(e.msg)
}
```

The predicate produces three decisions. The output buffer contains two **numbers**, 3 followed by 1. It is neither a list of decisions nor a sorted copy. If nothing matches, expect an empty result rather than the number zero.

## Include a seed just once

```y,check
import std.gpu;
def add(x: f32, y: f32) compute -> f32 { x + y }
def total() -> Result<f32, gpu.Error> {
    let dev = try gpu.default()
    defer dev.close()
    let src = try dev.upload_f32([1.0f, 2.0f, 3.0f])
    defer src.free()
    let kernel = try gpu.kernel(gpu_reduce_kernel(add))
    src.reduce_f32(10.0f, kernel)
}
match total() {
    { value: x } => println(x),
    { error: e } => eprintln(e.msg)
}
```

The answer is 16, not 36. The seed contributes ten to the **final** total, not ten per input. Unlike the previous two operations this one returns a scalar, so there is no output buffer for the caller to free. With general floating-point values the grouping of additions can affect rounding.

## Check a pair of raster stages

A vertex function runs once per input vertex. It produces a clip-space `position` and values for the rasterizer to interpolate across the triangle. The fragment function uses those values to produce one RGBA color. Here the interpolated `uv` selects a texel and a uniform controls its opacity.

```y,runnable
type Pair = value { x: f32, y: f32 }
type Four = value { x: f32, y: f32, z: f32, w: f32 }
type Vertex = value { point: Pair, uv: Pair }
type Link = value { position: Four, uv: Pair }
type Paint = value { opacity: f32 }

def place(v: Vertex) -> Link {
    let clip: Four = { x: v.point.x, y: v.point.y, z: 0f, w: 1f }
    { position: clip, uv: v.uv }
}
def shade(v: Link, paint: Paint, sample: (long, f32, f32) -> Four) -> Four {
    let t = sample(0, v.uv.x, v.uv.y)
    { x: t.x, y: t.y, z: t.z, w: t.w * paint.opacity }
}

let p = gpu_raster(place, shade)
println(p.layout[0], " ", p.layout[1])
println(p.vectors, " ", p.samplers)
```

```output
2 2
1 1
```

`gpu_raster` checks two named top-level functions in the same compilation unit and generates a `gfx.Program`. Give both explicit return types. They are not `compute` entries.

[std.scene](std-scene.md) already supplies both stages. For that renderer use `new scene.Shader(gpu_surface(paint))`, `new scene.Sky(gpu_sky(background))` or `new scene.Clouds(gpu_cloud(bank))`. These builtins check one Y function and its reachable helpers and generate a fragment-stage function, not a standalone `gfx.Program`. [std.shader](std-shader.md) provides `f32` vectors, math and stage-specific queries for those hooks. The restrictions below apply to `gpu_raster` itself.

On native and web targets you can inspect `p.vertex` and `p.fragment` (GLSL ES 3.00 source) and the binding counts above without a device. This does not draw anything or use WebGPU. Drawing requires a supported [std.gfx](std-gfx.md) backend.

- Use nonempty [value records](05-records-and-maps.md) for attributes, stage links and uniforms. Each field is `f32` or a value vector of two to four `f32` components named `x`, `y`, `z`, `w` in order. The compiler allows up to 16 attributes, 16 link fields including `position`, and 224 uniform fields. Record size and device limits still apply.
- The fragment input must match the vertex output by field name, order and width. `position` has four components. In the fragment it reads **window coordinates** (`gl_FragCoord`), not the original clip position. The fragment result is a four-component vector.
- Either stage may take uniforms second. If both do, their layouts must match. Only a fragment may take a sampler, always last, with the signature above. Texture slots must be integer literals from 0 to 15, starting at 0 without gaps.
- Use local bindings and a final expression or return. Use scalar `f32` arithmetic, comparisons, boolean logic, `?:`, field reads, value literals, `sqrtf`, `abs`, `min`, `max` and `clamp`. No captures, allocation, mutation, loops or calls to your own helpers. Pass changing data as uniforms.

## Bind the reflected layout

With a [graphics device](std-gfx.md), use `try device.raster(p, blend: true)` to link this pair with source-over blending. Build the indexed mesh with `try device.mesh(vertices, indices, p.layout)`. The two widths mean **four consecutive `f32` values per vertex**: x, y, u, v. Do not copy the host record's padding into the stream.

For `try target.draw(pipeline, mesh, uniforms, [texture])`, supply one texture for slot zero. Each uniform field consumes a full four-float slot, even a scalar. For half opacity use `let uniforms: [f32] = [0.5, 0, 0, 0]`. Keep all resources on one device. The target cannot also be an input texture.
