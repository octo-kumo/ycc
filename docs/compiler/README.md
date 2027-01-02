# How ycc works

This is the compiler tour: one page that tells you what happens between a `.y`
file and an executable, where each step lives, and what to read next. It is for
someone who can program and knows a little about systems, but has not written a
compiler before. Nothing here changes the language specification or the
compiler's behavior; it is a map of the real implementation.

If you only remember one thing:

> ycc is a self-hosting compiler with a small front end, a generated AST/type
> model, a compact eight-word machine IR, and its own assembler plus
> ELF/PE/kernel/wasm writers. The phases are explicit in the source; the
> generated code only hides *boilerplate*, not the architecture.

See [Testing in Y](testing.md) for scope discovery, worker execution and coverage.

## The whole pipeline

The main native path is:

```text
  source text (.y)
        |
        |  import splicing, meta-block expansion (meta.y)
        v
  one expanded source string + an Origin map          resolve.y: native_resolve_x
        |
        |  lexer.tokenize
        v
  [Tok]                                               lexer.y
        |
        |  parser.parse_program
        v
  Block of Node                                      parser.y, ast_schema.y
        |
        |  native.y strip_ns
        v
  Block (legacy path-import types normalized)        native.y
        |
        |  rename.rename_program_x and inf.infer_program
        v
  Block (bindings, aliases and parameter hints)      rename.y, infer_params.y
        |
        |  checked.assign_eids, then types.check_unit
        v
  diagnostics + CheckedUnit                         checked.y, types.y
        |
        |  escape.esc_unit, then lifetime.life_analyze
        v
  region/lifetime decisions + diagnostics             escape.y, lifetime.y
        |
        |  lint.lint_unit
        v
  warnings (never part of the emitted bytes)          lint.y
        |
        |  emit_one_fn -> gen_go dispatch -> IR builders
        v
  packed machine IR: [long], 8 words per item         native.y, ir.y
        |
        |  link_units: prune, relabel, optimize, obfuscate
        v
  linked [LinkPart] (IR or text + relocations)        linker.y, asm.y
        |
        |  asm.y / enc64.y (x86-64) or enc_a64.y (AArch64)
        v
  bytes
        |
        |  elf.elf_build / pe.pe_build / kelf.kelf_build
        v
  ELF / PE / kernel image
```

The web target uses the same front end and the same IR, then a different final
stage:

```text
  linked [LinkPart]
        |
        |  wasm_link.wasm_assemble
        |     wasm_link pass 1/classify/chunk
        |     wasm_lower.wl.lowering (IR forms -> wasm instructions)
        |     wasm_enc.we (module sections)
        v
  WebAssembly module  ->  src/web/yhost.js (Bun host) or src/web/page.js (browser)
```

Two deliberate details that surprise new readers:

* **There is no separate parse-only AST file.** `Node` is generated from
  [`src/y/ast_schema.y`](../../src/y/ast_schema.y) by the meta block in
  [`src/y/ast_nodes.y`](../../src/y/ast_nodes.y). The schema is the thing to read.
* **There is no separate IR object hierarchy.** IR items are flat `[long]`
  records, eight words each (`IR_W` in [`src/y/ir.y`](../../src/y/ir.y)).
  [`src/y/ir_schema.y`](../../src/y/ir_schema.y) describes the forms and
  [`src/y/ir.y`](../../src/y/ir.y) renders them back to mnemonics.

## The front end, step by step

### 0. Resolve imports and expand meta blocks

**Input:** a path and its text. **Output:** one expanded source string, the
imports, the std units to link, and an `Origin` map from expanded lines back to
files.

The driver reads the root file, then calls
[`native_resolve_x`](../../src/y/resolve.y). That calls
[`resolve_unit`](../../src/y/resolve.y), which:

1. handles a `NAME.TARGET.y` overlay,
2. runs [`meta_prepare`](../../src/y/native.y), which invokes the meta pass
   in [`src/y/meta.y`](../../src/y/meta.y) and splices imports,
3. records which std units the program names (`fs`, `json`, ...),
4. returns a `Resolved { src, imports, origin, std, pkgs, ogen }`.

Read: [`native_resolve_x`](../../src/y/resolve.y),
[`meta_prepare`](../../src/y/native.y), and then
[`meta.y`](../../src/y/meta.y). `--emit=source` prints this stage. The rest of
`resolve.y` is the source overlay, the word scan that decides which std units a
program names, and the origin map; the meta pass itself is in `native.y`.

### 1. Lexing

**Input:** expanded source text. **Output:** `[Tok]`, where
`Tok = { t, v, line, col, off, end }`.

[`lexer.tokenize`](../../src/y/lexer.y) drops comments, decodes string,
byte-string, character and f-string literals, and turns a malformed literal into
a `ferr` token so the parser can report it at the right place. The language
server uses `tokenize_lsp`, which keeps comments and spans.

Read: [`lexer.y`](../../src/y/lexer.y), then inspect a tiny stream with
`./ycc --dump=tokens file.y`.

### 2. Parsing

**Input:** `[Tok]`. **Output:** `Block`, whose `stmts` are `Node`s.

[`parser.parse_program`](../../src/y/parser.y) is a hand-written
recursive-descent parser. It handles declarations, statements, expressions,
types, match arms and the desugarings for `?.`, `!`, arrow functions and
`spawn { ... }`. The AST shape names (`Bin`, `Call`, `Decl`, `Func`, ...) come
from the schema, not from a hand-written class hierarchy.

For large native entries (over 131,072 tokens), `BodyPlan` indexes balanced
named bodies in the specialized tokens. Renaming binds the headers and
defaults first, then parses one body at a time. The loader records the
original annotation roots for lint and strips namespaces in place. Nested
definitions stay eager to preserve method numbering. Tests and dumps use
the ordinary tree, as does a replay if error recovery changes a boundary.

Read: [`parser.y`](../../src/y/parser.y), the node table in
[`ast.md`](generated/ast.md), and `./ycc --dump=ast file.y`.

### 2b. Parameter type inference

The parser retains an omitted annotation in `Func.ptypes`. Literal defaults
supply their types immediately. After name resolution,
[`infer_program`](../../src/y/infer_params.y) uses body hints first and then
combines literal arguments at calls to the same resolved declaration. A
`long` and a `float` call imply `float` in either order. Incompatible hints
require an annotation. Arrow parameters are checked in the callback context.

### 3. Namespace normalization (`strip_ns`)

**Input:** parsed `Block`. **Output:** `Block` with legacy path-import
qualifiers normalized in type annotations.

[`strip_ns`](../../src/y/native.y) leaves value member access for the
renamer, which checks the lexical binding before resolving a module
member. `./ycc --dump=renamed file.y` displays the result.

### 4. Name resolution and uniquification (`rename`)

**Input:** `Block` from `strip_ns`. **Output:** `Block` in which every binding has
a unique name.

[`rename.rename_program_x`](../../src/y/rename.y) walks scopes once, gives
each definition a name like `x$7`, rewrites every reference to that binding,
resolves type aliases, drops `type` declarations that are no longer needed, and
fills in default arguments at unambiguous call sites. For overloads it keeps
the candidates and their parameter names together until type checking.

The renamer follows record parent edges after hoisting aliases. It merges
fields before resolving recursive references, then checks duplicate fields
for equal type and optionality. Generic constraints are checked against the
resolved aliases of each specialization.

Read: [`rename.y`](../../src/y/rename.y), and run
`./ycc --dump=renamed file.y`.

### 5. Type checking

**Input:** renamed `Block` and the symbols of imported units. **Output:** a list
of `Diag` errors and a [`CheckedUnit`](../../src/y/checked.y).

After renaming, `assign_eids` numbers each syntax occurrence in the unit.
Two specializations of a generic can have the same source position. Each
gets its own IDs, including separate occurrences of shared default arguments.
Zero is reserved for unnumbered syntax. The JSON prepass has a separate
numbering and publishes its shape choices to the second rename pass.
Indexed entries instead probe during the ordinary declaration-by-declaration
check. Primitive JSON encodes can lower directly; a structural codec or
dynamic field access replays the original pipeline. On the indexed path,
renaming numbers declarations in preorder and stores ordinary function
bodies as [compact tapes](../../src/y/checked_bodies.y). Inference, checking,
analysis and emission share one reusable decoded body at a time. Top-level
code, nested functions and speculative candidates stay eager. Code needed
while another function is open must be pinned separately. This bounds the
ordinary decoded body workspace, not total memory: tapes, facts and summaries
still scale with the program.

[`types.check_unit`](../../src/y/types.y) is the static checker. It
first collects top-level signatures so mutual recursion works, then checks the
program against those signatures. The checker is also where `none`, option
narrowing, array homogeneity, record exactness, pointer rules and the
`const`/place rules are enforced. The checked unit owns expression types, allocating conversions and
their contexts, inferred returns, binding types, and receiver choices. Escape
analysis, lifetime checks, lint and code generation all consume that unit.
The editor can request a separate source-position index for hover.

Three useful paths through [`types.y`](../../src/y/types.y):

* `typeof_receiver` prepends the receiver before binding arguments or
  ranking overloads. Computed properties have separate lookup. Reads lower
  to getter calls; `lower_property_store` uses temporaries for read-modify-write
  so the receiver is evaluated once and nested value edits reach the setter.
* `is_value_record` distinguishes `TPack` with negative `bk` in the
  [type schema](../../src/y/type_schema.y). Value records share layout
  machinery with packed records, not their pointer semantics. Follow
  `inline_results` and the value-copy and equality paths in
  [`native.y`](../../src/y/native.y) for the shared lowering before target emission.
* `typeof_raster` records stage references. `check_rasters` passes the
  checked functions to [`gpu_raster.y`](../../src/y/gpu_raster.y) for interface
  checks and GLSL ES generation. `raster_literal` replaces the call with
  source strings and binding metadata, not a device operation.

[`generics.y`](../../src/y/generics.y) proposes specializations for generic
overloads. The checker ranks the candidates, binds the winning argument
list and rewrites each call or reference to one function. Only selected
generic bodies and their dependencies survive. Array callback inputs come
from the receiver, the optional index and the reduction seed. A typed
function parameter can also supply callback inputs. Specializations share
source locations, so the inferred return table also distinguishes each
function's omitted return annotation by identity. Numeric helpers follow the
same path after arithmetic promotion selects the comparison type. Their
implementations have ordinary function signatures by the time the emitter
sees them.

Read: [`types.y`](../../src/y/types.y), and run
`./ycc --dump=types file.y`.

### 6. Escape and lifetime analysis

**Input:** checked `Block`. **Output:** region/lifetime diagnostics and the
summaries used by later units.

[`escape.esc_unit`](../../src/y/escape.y) proves whether references made
inside an explicit `region` can escape it and wraps eligible loop bodies
automatically. [`lifetime.life_analyze`](../../src/y/lifetime.y) proves that
repeated allocations can be reclaimed; with `--gc=never`, an
unproved reclamation is an error, and by default (`--gc=auto`) it brings the
collector in.

When that proof fails for a whole program, [`own.own_program`](../../src/y/own.y)
rewrites it so that strings kept past a loop turn are freed by their owner:
the variable or array holding them. Storing one string with two owners, one of
which lets go of it, is an error here, or by default a reason to leave the program
as it was, for the collector. The two analyses then run again on the
result (`--dump=owned`). The comments at the top of the file explain owners,
array classes, loans and drops. [`arch/own.s`](../../src/y/arch/own.s) holds
the runtime calls it inserts.

The [iterative SCC traversal](../../src/y/scc.y) shared with lint orders function summaries without consuming one stack frame per call edge.

Opening another indexed function invalidates references into the previous
body. Across SCC iterations, keep expression IDs, summaries and ownership
value paths instead. Save rewrites before switching bodies; speculative
region insertion keeps the original tape for rollback.

The emitter also asks `escape.frame_locals` which literal bindings stay
inside their declaring block. A direct element or field access and a direct
closure call can use frame storage. Publishing the object, borrowing its
address, capturing it or resizing an array prevents promotion. The emitter
caps stack storage at 512 bytes per object and 1024 bytes per function.
Shared capture cells retain their own lifetime.

Read: the comments at the top of [`escape.y`](../../src/y/escape.y) and
[`lifetime.y`](../../src/y/lifetime.y). This is the phase most readers should
treat as "advanced" and come back to after the core pipeline is clear.

### 7. Linting

**Input:** checked `Block` plus the checker's bindings. **Output:** warnings.

[`lint.lint_unit`](../../src/y/lint.y) produces warnings only; it never
changes the bytes. It is also the source of `--warnings=fix`'s safe edits.

Read: [`lint.y`](../../src/y/lint.y) when you need a diagnostic, not while
learning the pipeline.

## The back end, step by step

[`native.y`](../../src/y/native.y) coordinates unit preparation and emission.
[`emit_collections.y`](../../src/y/emit_collections.y) handles array fusion,
string helpers and dynamic maps. [`unit_io.y`](../../src/y/unit_io.y) reads
and writes type descriptors, IR bodies, package objects and std packs.
[`pack_codec.y`](../../src/y/pack_codec.y) handles LZ and Deflate byte streams.

The standard library pack (`ycc-std-pack 19`) stores Windows variants
alongside the base units when target-specific branches or overlays differ.
Keep dependencies before users: the order also assigns unit numbers.
A type signature numbers recursive alias nodes (`Q`) in preorder. `q`
refers to an earlier index in that signature, including completed siblings.
Two views of a declaration can have the same ID but distinct shapes.

The package object version is `ycc-unit 13`. Each object stores diagnostics
in its checksummed body. Both the parent and package worker compute the key
from the package's inputs, including its warning level, dependency interfaces,
transitive std interfaces and consumed generic templates. A cache hit replays
warnings using the current origin map. Old or invalid objects rebuild.
Public interfaces also include a read-only value-parameter bit per export.
This permits snapshot elision across units and invalidates caller IR when
the callee starts writing a parameter without changing its signature.

For hosted builds with bundled std, `build/obj/units.ym` records interfaces,
initializers and argument/environment requirements. Package entries require
the matching object key and checksum. The driver can check the executable
image using these summaries and the object's diagnostics; only a link needs
the deferred bodies and their references.

An edited unit has a separate `.yf` snapshot. [`function_cache.y`](../../src/y/function_cache.y)
identifies declarations by file and binding, not their numbering in a
particular build. [`function_keys.y`](../../src/y/function_keys.y) fingerprints
the syntax and facts read by each pass. [`function_facts.y`](../../src/y/function_facts.y)
restores checks that need no tree rewrite onto fresh expression IDs, keys
escape transfers on current callee summaries and reuses local lifetime
edges. The graph solver, promise checks, region placement and lint still
run on the current program. [`function_ir.y`](../../src/y/function_ir.y)
relocates emitted groups, including closures, constants and debug locations.
A caller that inlined another body depends on that body, not just its type.
For units above 131,072 numbered nodes the compiler skips the `.yf` index
to bound the memory spent on query trees and serialized rows. Whole-unit
and image caching remain available.

### 8. Emission to machine IR

**Input:** checked, named `Block`. **Output:** `EmitSt`, whose `bodies` are
`[[long]]` IR streams and whose `labels` name the functions.

[`compile_unit`](../../src/y/native.y) hoists functions, assigns labels,
collects globals, fixes return types, then calls
[`emit_one_fn`](../../src/y/native.y) for each function. Expression
emission goes through the generated dispatch in
[`src/y/native_dispatch.y`](../../src/y/native_dispatch.y): check the node's `k`,
cast to its exact shape, call `gen_bin`, `gen_call`, `gen_if`, and so on.

For a nonnegative range ending at `len(xs)` or `xs.length`, `range_bound`
checks index writes and possible changes to the receiver, including calls
through aliases. `check_index` uses the proof only within the loop.
`array_fused` lowers compatible scalar map, filter and reduce stages to a
single traversal. It accepts simple expressions whose evaluation can be
interleaved safely. Other callbacks use the ordinary method lowering.

The IR is built by [`src/y/ir.y`](../../src/y/ir.y): every item is a form id plus
seven operand words. The schema in
[`src/y/ir_schema.y`](../../src/y/ir_schema.y) defines each form's operand
kinds. Generated `F_*` and `O_*` constants live in `ir_forms.y`.

Read: [`native.y`](../../src/y/native.y), [`ir.y`](../../src/y/ir.y), the
[dispatch table](generated/dispatch.md), and
`./ycc --dump=ir file.y`. The generated
[`ir.md`](generated/ir.md) is the complete form list.

`UnitCtx` shares the checked facts, source map, function definitions, name
index and reusable IR buffers across emission of a unit. Every function or
closure gets a new `FuncCtx` with its own frame budget, loop and cleanup
stacks, index bounds, boxing and append decisions. Nested functions borrow
separate buffers. The unit retains each finished body and returns its scratch
buffer to the pool for the next function.

On the indexed path without function caching, the emitter schedules the last
user of each 1,024-expression type/flag page after ownership rewrites. It
detaches completed top-level bodies and drops pages at those boundaries.
Named callbacks used for fusion or GPU emission stay available through
startup emission. Dropping references permits collection; it does not free
individual allocations in a `--gc=never` process arena.

### 9. Linking the units and optimizing

**Input:** the program's `Unit`, the linked std/package units, and the target
settings. **Output:** `[LinkPart]`, the final mixture of IR and raw text.

[`link_units`](../../src/y/linker.y) computes reachability and identifies
initializer ranges while scanning global reads. Ordinary native links keep
each retained body's IR or packed bytes. Above 131,072 numbered nodes,
non-dump builds omit unused operand slots in memory, retaining numeric
label IDs. The on-disk encoding is unchanged. The assembler and `-S`
request one body at a time from [`BodyStream`](../../src/y/body_stream.y).
Decoding, relabeling and optimization share a workspace sized by the largest
body, not the whole program. Consume the result before requesting another.
`--time` counts this work under `a:encode` for native binaries. Web, foreign,
hardened and obfuscated links still materialize their transformed bodies.
The std pack already contains compiled `Unit`s; the runtime assembly is
stored as IR/text blocks in `src/y/arch/*.s` and decoded by `arch_blocks`.

`gpu_surface`, `gpu_sky` and `gpu_cloud` type-check and lower to scene
hooks in [`gpu_raster.y`](../../src/y/gpu_raster.y). By default each result
is the driver source. An explicit `"compact"` emits a lossless resource:
[`shader_data.y`](../../src/y/shader_data.y) uses raw DEFLATE with a NUL
and `YSH1` prefix only when smaller, for sources up to 1 MiB. Private
`std.scene` templates opt in by name (`YSH_`); ordinary `embed` is unchanged.
`stage_text` in `std.scene` expands these once before inspecting the
shader or assembling variants. This is independent of executable packing.

`--strip-assert-source` shortens only compiler-generated assertion prefixes.
The parser marks their synthetic column and emission tags those labels with
`_assert`. Link-time interning applies the policy **before** comparing bytes,
so a matching user literal stays intact. Cached units, dependencies and std
can serve both policies. The final image key distinguishes them.

The linker and `--dump=ir-opt` derive the same `OptPolicy` from architecture
and optimization goal. Small immediate push/pop pairs are x86-64 size folds.
The IR schema describes operand access, implicit reads and flag effects so
folds can check whether the next instruction kills a register or observes it.
The wire representation remains eight words per item.

Read: [`link_units`](../../src/y/linker.y),
[`optimize.y`](../../src/y/optimize.y), and the top of
[`src/y/arch_x64.y`](../../src/y/arch_x64.y). `--dump=ir-opt` shows one unit's
bodies after this optimization.

### 10. Assembling

**Input:** `[LinkPart]`. **Output:** machine-code bytes and relocation results.

For x86-64, [`asm.ycc_assemble`](../../src/y/asm.y) drives
[`asm_assemble`](../../src/y/asm.y): it classifies parts, lays out sections,
fixes labels, and calls the encoder in
[`src/y/enc64.y`](../../src/y/enc64.y). AArch64 uses
[`src/y/enc_a64.y`](../../src/y/enc_a64.y) and `a64_listing`.

Read: [`asm.y`](../../src/y/asm.y) and just enough of
[`enc64.y`](../../src/y/enc64.y) to see one instruction's bytes.

### 11. Writing the executable

**Input:** code bytes, rodata, bss length, symbols and debug sections. **Output:**
a file.

[`asm_assemble`](../../src/y/asm.y) selects the writer:

* [`elf.elf_build`](../../src/y/elf.y) for Linux ELF,
* [`pe.pe_build`](../../src/y/pe.y) for Windows PE32+,
* [`kelf.kelf_build`](../../src/y/kelf.y) for a kernel image.

`-g` adds symbols, DWARF (via [`dwarf.y`](../../src/y/dwarf.y)) and section
headers. Static ELF programs without `-g` have program headers but no section
table. Dynamic images keep the loader tables independently of debug info.

For shared libraries, [cexports.y](../../src/y/cexports.y) checks each
`cabi` definition and generates its C prototype. [foreign.y](../../src/y/foreign.y)
also collects reachable binding and callback signatures at final link.
[call_layout.y](../../src/y/call_layout.y) plans register and stack locations;
[call_bridge.y](../../src/y/call_bridge.y) emits adapters for both directions,
including the target's hidden result pointer and natural struct padding.
[arch/ffi.s](../../src/y/arch/ffi.s) keeps suspended Y stacks visible to the
collector during foreign calls. The image writers publish adapter addresses,
not internal Y function labels.

Read: [`elf.y`](../../src/y/elf.y) first. PE and kernel images are variations on
the same handoff.

### 12. The web backend

**Input:** the same `[LinkPart]`. **Output:** a `.wasm` module plus a site.

[`wasm_link.wasm_assemble`](../../src/y/wasm_link.y) classifies code and
data labels, chunks the program, and lowers IR forms through
[`src/y/wasm_lower.y`](../../src/y/wasm_lower.y); the module is encoded by
[`src/y/wasm_enc.y`](../../src/y/wasm_enc.y). The JavaScript side is
[`src/web/yhost.js`](../../src/web/yhost.js), which supplies the runtime,
filesystem, network and browser APIs the Y program expects.

Read: [`wasm_link.y`](../../src/y/wasm_link.y) and
[`TARGETS.md`](../TARGETS.md). `--emit=wat` prints the module's text listing;
`--emit=wasm` writes the binary.

## Data structures you will meet

| name | where | what it is |
|---|---|---|
| `Tok` | [`lexer.y`](../../src/y/lexer.y) | token tag, text, line/column, byte span |
| `Node` | generated by [`ast_nodes.y`](../../src/y/ast_nodes.y) from [`ast_schema.y`](../../src/y/ast_schema.y) | exact-record union for every AST shape |
| `Type` | generated by [`type_nodes.y`](../../src/y/type_nodes.y) from [`type_schema.y`](../../src/y/type_schema.y) | exact-record union for every type shape |
| `Origin` | [`resolve.y`](../../src/y/resolve.y) | expanded-line -> source-file/line map used by diagnostics |
| `CheckedUnit` | [`checked.y`](../../src/y/checked.y) | semantic facts indexed by expression ID or resolved name |
| `Unit` | [`unit_codec.y`](../../src/y/unit_codec.y) | a compiled unit: exports, bodies, labels, rodata, summaries |
| `EmitSt` | [`native.y`](../../src/y/native.y) | emitter state: current body, label table, frame, functions |
| `[long]` IR | [`ir.y`](../../src/y/ir.y) | flat instruction stream, 8 words per item |
| `LinkPart` | [`asm.y`](../../src/y/asm.y) | one linked piece: IR + text, or raw assembly text |
| `Diag` | [`types.y`](../../src/y/types.y) | `{ msg, line, col }` used by errors and warnings |

## Reading order

If you have never written a compiler, read in this order:

1. [`src/y/resolve.y`](../../src/y/resolve.y) — imports, overlays and the
   origin map (read the entry points, not every helper).
2. [`src/y/lexer.y`](../../src/y/lexer.y) — characters to a token list.
3. [`src/y/ast_schema.y`](../../src/y/ast_schema.y) — what a node can be.
4. [`src/y/parser.y`](../../src/y/parser.y) — tokens to those nodes.
5. [`src/y/infer_params.y`](../../src/y/infer_params.y) — post-resolution
   parameter type hints.
6. [`src/y/rename.y`](../../src/y/rename.y) — one scope, unique names.
7. [`src/y/types.y`](../../src/y/types.y) — what the checker proves.
8. [`src/y/ir_schema.y`](../../src/y/ir_schema.y) and
   [`src/y/ir.y`](../../src/y/ir.y) — the eight-word machine IR.
9. [`src/y/native.y`](../../src/y/native.y) — AST to IR (start at
   `emit_one_fn`, then follow `gen_go`).
10. [`src/y/asm.y`](../../src/y/asm.y) and
   [`src/y/enc64.y`](../../src/y/enc64.y) — IR to bytes.
11. [`src/y/elf.y`](../../src/y/elf.y) — bytes to an ELF file.

You do not need to understand meta blocks, escape analysis, obfuscation, the
pack format or the LSP before you understand that path. They are features built
around it, not prerequisites.

## Inspecting the pipeline

The compiler can print every major intermediate stage:

```console
$ ./ycc --dump=tokens  example.y
$ ./ycc --dump=ast     example.y
$ ./ycc --dump=renamed example.y
$ ./ycc --dump=types   example.y
$ ./ycc --dump=ir      example.y
$ ./ycc --dump=ir-opt  example.y
$ ./ycc --emit=asm     example.y
$ ./ycc --emit=source  example.y    # after meta expansion and import splicing
```

`--dump` prints to stdout and writes no executable. It is intentionally separate
from `--emit`, which writes the compiler's actual output (assembly, source, wasm
or the executable). The `--dump` views are implemented in
[`src/y/dump.y`](../../src/y/dump.y); they consume the same structures the
compiler consumes and do not change code generation.

The generated pages beside this one are produced from the schemas:

* [`generated/ast.md`](generated/ast.md) — every `Node` shape and field.
* [`generated/types.md`](generated/types.md) — every `Type` shape and field.
* [`generated/ir.md`](generated/ir.md) — every IR form and operand encoding.
* [`generated/dispatch.md`](generated/dispatch.md) — AST kind -> handler.

Regenerate them with `make compiler-docs`; verify they are current with
`make compiler-docs-check`.

## One program, all the way through

[`walkthrough.md`](walkthrough.md) traces `let x = 1 + 2; println(x);` from source
text through tokens, AST, renamed AST, types, IR, assembly, instruction bytes and
the final ELF's program headers. Read it with this page open.

[`examples/`](examples/) has ten one-feature programs (literal, expression,
variable, function, if, loop, array, record, closure, union/match), each with the
stage to inspect first. They are small enough to read beside a dump.

## Tests that are also small lessons

Several existing fixtures are shorter than a tutorial and already assert the
representation they show:

* [`src/y/test/test_parser.y`](../../src/y/test/test_parser.y) — tokenize a tiny
  program, parse it, and walk `Decl`, `Func`, `Call`, `Leaf` and `Bin` nodes.
* [`src/y/test/test_lexer.y`](../../src/y/test/test_lexer.y) — the token stream
  for declarations, calls and operators.
* [`src/y/test/test_ir_wire.y`](../../src/y/test/test_ir_wire.y) — the packed
  eight-word IR and its renderer.
* [`src/y/test/test_parser_params.y`](../../src/y/test/test_parser_params.y) —
  where parse-time parameter inference stops and `=>` arrows differ.
* [`src/y/test/test_optimize.y`](../../src/y/test/test_optimize.y) — a small IR
  body before and after the final-link optimizer.

Run `./ynew test` from the root, or `./ynew test --filter register_liveness`
to isolate a case. The `ycc-units` suite runs the same files in parallel.

## Where to make a change

| you want to change... | start here |
|---|---|
| tokens, literals, comments | [`lexer.y`](../../src/y/lexer.y) |
| contextual words, builtin names and signatures | [`language_schema.y`](../../src/y/language_schema.y) |
| grammar or parse-time desugaring | [`parser.y`](../../src/y/parser.y) |
| imports, overlays, source-origin maps | [`resolve.y`](../../src/y/resolve.y) |
| an AST shape | [`ast_schema.y`](../../src/y/ast_schema.y), then regenerate/rebuild |
| a type or type rule | [`type_schema.y`](../../src/y/type_schema.y), [`types.y`](../../src/y/types.y), [`type_rules.y`](../../src/y/type_rules.y) |
| missing parameter type inference | [`infer_params.y`](../../src/y/infer_params.y) |
| name resolution / shadowing | [`rename.y`](../../src/y/rename.y) and `strip_ns` in [`native.y`](../../src/y/native.y) |
| a region or lifetime rule | [`escape.y`](../../src/y/escape.y), [`lifetime.y`](../../src/y/lifetime.y) |
| a warning | [`lint.y`](../../src/y/lint.y) |
| how one AST node is emitted | [`native.y`](../../src/y/native.y), the `gen_*` for that node |
| an IR form | [`ir_schema.y`](../../src/y/ir_schema.y), then [`ir.y`](../../src/y/ir.y), [`enc64.y`](../../src/y/enc64.y) and the web lowering |
| an optimization | [`optimize.y`](../../src/y/optimize.y) |
| x86-64 encoding | [`enc64.y`](../../src/y/enc64.y) |
| AArch64 encoding | [`enc_a64.y`](../../src/y/enc_a64.y) |
| ELF sections/headers | [`elf.y`](../../src/y/elf.y) |
| PE images | [`pe.y`](../../src/y/pe.y) |
| kernel images | [`kelf.y`](../../src/y/kelf.y) |
| freestanding MMIO and ELF loading | [QEMU checks and size comparison](freestanding.md) |
| wasm module | [`wasm_link.y`](../../src/y/wasm_link.y), [`wasm_lower.y`](../../src/y/wasm_lower.y), [`wasm_enc.y`](../../src/y/wasm_enc.y) |
| the JS host | [`src/web/yhost.js`](../../src/web/yhost.js) |

Before changing compiler behavior, read [`AGENTS.md`](../../AGENTS.md): it has
the build/test loop, bootstrap rules and verification targets.
See [regression probes](architecture-audit.md) for focused checks and
[PORTING.md](../../PORTING.md) for the C seed generator and release gate.

## A note on generated code

`ast_nodes.y`, `type_nodes.y`, `ir_forms.y`, `native_dispatch.y` and the other
`*_dispatch.y` files are short because a meta block expands into ordinary Y
declarations. That is not a trick to avoid learning the model; it is how the
compiler keeps one schema as the source of truth. When a generated file looks
empty, read the schema it imports and the generator it calls:

* `ast_nodes.y` -> `ast_schema.y` + `shape_codegen.y`
* `type_nodes.y` -> `type_schema.y` + `shape_codegen.y`
* `ir_forms.y` -> `ir_schema.y`
* `native_dispatch.y` -> `dispatch_schema.y` + `dispatch_codegen.y`
* `check_dispatch.y`, `lint_dispatch.y` -> the same dispatch generator

The generated Markdown pages are there so you do not need to expand a meta block
in your head to see the result.
