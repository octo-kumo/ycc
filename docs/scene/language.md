# Y language support

[Design index](README.md) · Language directions, including proposals. For current syntax see [value records](../book/05-records-and-maps.md#keep-independent-coordinates), [computed properties and receiver overloads](../book/methods.md), [layout](../book/layout.md) and [raster stages](../book/std-gfx.md). Values currently allow scalar integers, floating point, booleans and nested values, not fixed arrays or enum fields. Vectors and quaternions are [library values](../book/std-spatial.md). General `inout`, reactive syntax and `bind` remain proposals.

Each feature should be useful outside 3D. Introduce it when a [vertical slice](prototype.md) can exercise its semantics. Do not make the renderer a collection of compiler-recognized classes. Keep the parser, checked representation, native and web lowering, formatter, diagnostics, editor and documentation in agreement; see the [compiler pass map](../compiler/README.md).

## Data and shaders

### D05. General-purpose values

Add plain value types distinct from ordinary [records](../book/05-records-and-maps.md) and existing `packed` layout. Assignment, argument passing and return copy the value, including nested value fields. Equality compares fields using their own semantics, not addresses or padding bytes. A compiler can elide copies when the effect is indistinguishable. `packed` is not a substitute for a value-semantic type.

```text
type Point = value { x: f32, y: f32 }
let a: Point = { x: 1, y: 2 }
let b = a
b.x += 4
// a.x == 1; b.x == 5
let points = [a, b]
points[0].x = 9
// points[0].x == 9; a.x == 1
```

Arrays store these elements inline and contiguously, without a heap allocation per element. The dynamic array itself still aliases: assigning `points` to another variable is not an array copy. Reading an element produces a value; writing through a valid indexed place updates that element. Existing record identity, array aliasing and packed layout must not change. Cover nested arrays of values, calls and returns, equality including floating-point edge cases, generic users, indexing, alignment and allocation counts.

### D06. Plain data only in the first version

Allow scalars, booleans, plain enums, vectors, matrices, quaternions, fixed inline arrays of allowed elements and other plain values. Reject direct or indirect recursive layouts, strings, ordinary records, dynamic arrays, maps, closures and other reference-bearing fields. Diagnose the offending field path, including through aliases or generic instantiation. Do not promise managed payloads in v1.

Specify CPU field order, alignment, stride and call ABI before exposing binary layout. Plainness alone does not make a type transferable to a shader. A CPU vertex attribute can occupy 12 bytes where a shader array of three-component vectors requires a 16-byte stride. Validate or generate the required packing per use; never infer uniform layout from CPU `sizeof` alone. Preserve the [existing packed `f32` fixture](../../test/y/native/t1030_f32_basics.y).

### D04. First-class shader stages and math

Add native vectors, matrices, component access and swizzles, arithmetic, transforms, dot/cross products, normalization, texture sampling and appropriate math functions. Use the same meanings on CPU and GPU, with SIMD where profitable. Specify vector/matrix dimensions, scalar precision, multiplication conventions and narrowing. Reject invalid components and ambiguous repeated-lane writes. World-space double precision on the CPU does not impose a GPU `f64` requirement.

| Stage or interface | Contract |
|---|---|
| Vertex | Typed attributes and resources → clip position and typed varyings. |
| Fragment | Matching interpolated values, built-ins and sampled resources → color/depth outputs. |
| Compute | Work items and explicit resource access for parallel updates; preserve existing `compute` programs. |
| Material | A high-level surface function computes material properties. The renderer supplies lighting, shadows, GI and reflections. |
| Custom pipeline | Author owns stage compatibility, outputs and integrations not supplied by the material path. |

Infer bindings and locations from typed declarations, generate reflection for the host and validate interpolation, stage linkage, buffer layout, resource access, texture/sampler kinds, entry points and target limits. Reject unsupported allocations, effects, captures and stage-specific operations at the Y source location. The GPU subset is not unrestricted host Y.

[SPIR-V](../../src/y/gpu_spirv.y) and [WGSL](../../src/y/gpu_wgsl.y) lowering currently handle compute. Reuse checked information and validate a shared stage model. Candidate outputs are SPIR-V for Vulkan, HLSL/DXIL for D3D12, Metal shading language or libraries, WGSL for WebGPU and GLSL ES for GLES/WebGL. Exact platform compilation and packaging remain open. The first shader test needs only a raster pair and one backend; compare a known triangle's interpolated values and reject a mismatched varying before opening a device.

## Writing through a property

### D09. Computed properties and fluent methods

Add typed `get` and `set` declarations with field syntax, including read-only and write-only forms. A compound update requires both accessors. A setter is where a scene node can validate a change, record a local override and dirty dependent transforms. Keep methods for operations such as `scale_by`, `move`, `look_at` and fallible edits. Do not give a method and a field the same name; current [member lookup](../../src/y/types.y) already gives fields precedence.

The hard case is writing into a value returned by a getter:

```text
nodes[next()].position.x += delta()
```

Evaluate the receiver and index once, read `position` once, compute the new `x` with one evaluation of `delta()`, then write the changed vector back through `position` once. For nested values propagate writeback outward. A read of `let p = node.position` followed by `p.x += 1` only changes the copy. A getter-only value cannot be mutated through a temporary. Preserve evaluation order and avoid a setter if evaluation fails before the store. Extend existing compound-assignment lowering rather than duplicating receiver expressions in rewrites.

### D12. Angle units are explicit, radians stay convenient

Offer an `Angle` type and `deg`/`rad` constructors. APIs expecting an angle also accept raw numeric radians, including expressions. These calls represent the same turn when made from the same initial pose:

```text
node.rotate_y(deg(90))
node.rotate_y(rad(math.pi / 2))
node.rotate_y(math.pi / 2)
```

A bare `90` means 90 radians, never guessed degrees. Limit convenience to angle-taking APIs, not a general implicit conversion between unrelated units. Keep the [rotation representations](world.md) distinct.

## Observation and mutation

### D43. Signals underneath, reactive syntax above

Provide explicit `Signal<T>` for storage, reading, subscribing and invalidating. `reactive` declarations are syntax over that mechanism. Track reads in a subscribing context such as a UI description or derived computation. A change invalidates consumers, not every window. Refresh dependencies when branches change, release them with the consumer and coalesce multiple writes in a batch. Ordinary variables and non-subscribing reads do not require a global observation graph.

### D44. Track direct writes, not arbitrary aliases

Recognize direct assignment, compound updates, increments, field and index writes rooted in a reactive binding. Do not instrument every transitively reachable object.

```text
reactive rows = [{ count: 0 }]
rows[0].count += 1       // direct path: invalidate subscribed consumers
let alias = rows[0]
alias.count += 1         // shared record changed; no implicit deep notification
```

For alias-driven changes use explicit notification, a signal at the mutation point or replacement through the reactive root. Specify how direct mutating calls interact with notification before broadening the rule. A single compound or nested writeback should schedule at most one logical notification. Test unchanged values and self-triggering effects so static UI can sleep.

### D48. Safe temporary `inout`

A general-purpose `inout` parameter grants exclusive access to a writable place for the duration of a synchronous call. It cannot escape by return, storage, closure capture or suspension. Reject constants, temporary values, read-only properties, overlapping arguments and unsafe aliasing or invalidation during the call. Where disjointness cannot be established, conservatively reject or introduce a checked access protocol; the enforcement strategy must be specified before exposing the feature.

Evaluate each place once. Direct storage may be borrowed; a computed property needs well-defined getter, temporary and setter writeback. Specify error exits and reentrancy, and reject unsupported places rather than silently dropping writes. Test self-alias, parent/child alias, dynamic indices, array resize, early exit and escape via an indirect call. This is not a general reference stored in a game component.

### D49. Visible at calls, implicit for a mutating receiver

```text
swap(inout a, inout b)
def (h: inout Health) damage(amount: long) -> void {
    h.points = max(0, h.points - amount)
}
health.damage(3)
```

Ordinary calls spell `inout` at the argument. Method calls infer it from the receiver declaration and require a writable receiver. `swap(inout a, inout a)` is invalid. A local value, indexed component and writable computed property should agree on the effect of `damage`; mutating a discarded temporary is an error.

### D60. Persistent `bind` is not a borrow

An explicit expression such as `bind lamp.intensity` produces a typed target for a tween, inspector or two-way control. Respect readable/writable capabilities and route changes through the same setter. A persistent binding must use lifetime-safe storage or a checked owner and stable identity, not a stack address, temporary `inout`, unguarded array slot or pointer into movable ECS storage. Reject targets that cannot survive safely. On target destruction cancel the binding's work; never retarget a reused slot.

`bind` identifies **where** to read or write. A signal says **when** something changed. An animation says **how** it changes over time. None requires turning all ordinary UI methods or variables into bindings. Test cancellation during a tween, replacing a node with the same name and binding to a read-only property from a writer.
