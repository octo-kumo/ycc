# The std pack, memory modes, `--ob` and `--pack`

Reference for the parts of `ycc` that change what a build carries or how it
runs. The rules a change follows are in `AGENTS.md`; this is the detail behind
them.

## Native hardening

Hardening is opt-in. `ycc --harden -o app app.y` selects `standard`.
Set `harden = "standard"` in the root `[package]` table of `y.toml` for
project builds. An explicit CLI specification replaces the manifest value.
Use `--harden=none` to clear it. Package object keys include the resolved
feature bits. A comma-separated list starts empty, a preset resets the set,
and a leading minus removes a feature. For example,
`--harden=standard,zero,-cet` adds clearing and omits hardware branch protection.

| Feature | Effect |
|---|---|
| `standard` | Enables `nx,pie,relro,clash,canary,cet,no-seh`. |
| `strict` | Adds `cfi,zero,heap,overflow,no-raw` and, on Linux, `mdwe`. |
| `nx` | Separates executable code from read-only data. Linux also gets read-only headers and a non-executable GNU stack. Sealed pages are writable only while being decoded, then read-only for data or executable for code. |
| `pie` | Emits a static position-independent ELF or a relocatable Windows image with unhinted heap mappings. Actual randomization depends on the OS. |
| `relro` | Locks a startup page after initialization, including enabled secrets and Windows imports and API cache. Removes writable GC and region call targets. |
| `clash` | Probes large Y frames in 4 KiB steps and reserves a 64 KiB thread guard on AArch64. |
| `canary` | Checks a per-process random cookie on return from non-leaf Y frames and frames with addressed locals. `canary=all` also retains and protects leaf frames. |
| `cet` | Adds x86-64 landing pads, or AArch64 BTI and return address signing. See [targets](../TARGETS.md) for enforcement limits. |
| `no-seh` | Sets the Windows NO_SEH flag. Windows NX also sets this flag. Table-based unwind information is retained. |
| `cfi` | Checks Y closures, including thread and fork callbacks, against a read-only table of allowed entries and argument byte counts. Same-arity targets remain interchangeable. Foreign calls and raw assembly fall outside this check. |
| `zero` | Clears dead GC runs before linking them, Y frame storage and integer scratch registers on return. Live copies, arguments, foreign code and OS buffers can still retain data. |
| `heap` | Guards both ends of allocator mappings, masks free-list links and verifies a keyed 16-bit check on block size and address. Guard pages cover mapping boundaries. Small objects share a mapping. |
| `overflow` | Traps signed 64-bit addition, subtraction, multiplication, negation and minimum integer divided by −1. This changes programs that rely on wrapping. |
| `no-raw` | Applies `--no-raw`, including its ban on compile-time generators. Use `strict,-no-raw` for trusted code requiring those operations. An explicit `--no-raw` still applies. |
| `mdwe` | Requests Linux memory-deny-write-execute at startup. An unsupported request returning EINVAL is tolerated. Conflicts with `--ob`, which needs to restore executable permissions. |
| `nodump` | Separately requests Linux non-dumpable mode, which can interfere with debugging. |

The linker instruments optimized Y bodies from the program, packages and
`YCCPACK1` together. The runtime pass works on the retained architecture blocks.
Arithmetic checks are inserted earlier, during source lowering. **Packed std
arithmetic still wraps.** Use `--std=source` to check std arithmetic too, and
test code that intentionally uses wrapping. A failed canary check reports
`stack smashing detected`. Integrity checks and checked overflow trap with
`ud2` on x86-64 or `brk` on AArch64. These options do not sandbox a program.

For `--pack`, the compiler builds a matching launcher with the selected
`nx`, `pie` and `cet` bits (and `no-seh` on Windows) from embedded launcher
source. With `--ob` use `standard` or
`strict,-mdwe`. Transforms that would obscure required frame or call sequences
are disabled. On Windows, `fork` requires fixed addresses and an unguarded
heap. Use `standard,-pie` or start a separate program with `process.spawn`.
Web and kernel targets reject enabled hardening.

## The std pack

`make ycc` builds `./ycc` with `cycc` and attaches the pack stub and the std
pack — `base || STUB || LEN8 || "YCCSTUB1" || stdpack || LEN8 || "YCCPACK1"`,
the stub's frame first so the std pack keeps the last 16 bytes — then verifies
that `./ycc` self-compiles to the same bytes. `make pack-bench` reports what
`--pack` costs.

**The pack stores compiled units, not source files.** Public modules live in
`src/y/std/`, runtime internals in `src/y/rt/`, and kernel modules in
`src/y/kernel/`. `STD_SRCS` in the Makefile tracks these sources and assets.
The compiler reads them when building the pack, when using `--std=source`,
or when it has no pack (`cycc`). A packed `ycc` does not see edits until
rebuilt; use `--std=source` or `make ynew` during development. A project-local
`name.y` shadows the std unit `name`; `import std.name;` bypasses the shadow.

A std unit can be several files. `std/ui/ui.y` is the unit `ui`; what it imports
from its own directory (`import ui_font as font;`) is spliced into the same unit
and is not importable by programs. A std unit is compiled once for every target,
so it asks the runtime it was linked with what it runs on (`ui_dl.y`: is there a
Windows symbol, a host function), not `target.os`. `ui` also gets automatic
regions, as a program does (`regional` in native.y `compile_unit`).

**The runtime assembly is not embedded either.** `src/y/arch/*.s` is cut into
blocks of IR once (native.y `arch_blocks`: one per column-0 label, a line an IR
form reproduces exactly as an item, any other line as raw text) and the std pack
carries the blocks (for example `arch.linux`, `arch.win`, `arch.threads`,
`arch.wthreads`, `arch.math` and `arch.ffi`); a compile decodes only the blocks it keeps. The
files are read from disk (`arch_src`) only to build the pack or by a pack-less
compiler, so the same rebuild rule as for `std/` applies (`ARCH_SRCS`).
Whole-line `#` comments are dropped before the in-tree assembler sees them;
`make asm-check` checks the files with GNU `as`.

**A built `ycc` is self-contained.** The pack stores compiled units, target
variants and tokenized generic templates. Each entry is compressed separately
so a compile decodes only the units it needs. `--std-pack` checks the same
32 MiB per-entry uncompressed limit as the decoder, including the exported
types of modules such as `std.viewport`. A copy in an empty
directory compiles `import fs`/`net`/`args`-style programs with no source
anywhere. A lone `ycc --std=source` has nothing to compile from and says so.

## Native library images

`--shared` makes the entry file's `cabi` bodies and an ordinary Y initializer
link roots instead of `_start`. A Y module's `export` list is unrelated.
The dynamic table contains C adapters, not Y body addresses. For executables,
the final link looks for reachable loader primitives, typed bindings and
callback registrations **after** pruning the program. A signature travels in
the referenced label, so a cached body does not depend on the final ABI.
Unused imports and plain handle tables do not opt in to dynamic linking.

ELF images use eager GOT relocations and a read-only-after-relocation table.
Only executables need an interpreter and libc startup. PE uses the existing
import writer and a sorted export directory for DLLs. Shared images initialize
on first use; the unload path only releases private mappings. It never runs
user code under the loader lock.

The host can repeat an export or invoke a callback from another thread.
One execution at a time owns each Y heap. An outbound call parks its stack
and region arena, releases that ownership and reacquires it on return.
The collector visits parked stacks and callback slots as well as active
roots. Allocating exports (including by-value record arguments), native
bindings and callbacks require a collector. See the
[FFI guide](../book/std-ffi.md) for the caller's lifetime obligations.

## `--gc`, regions and the heap report

`--gc=auto|never|always|stress|poison` (default `auto`): the same proof decides in the
first two whether a program needs a collector. Where it does, `auto` links one and
`never` stops with an error. `lifetime.y` propagates allocation,
repetition, heap-bypass and unknown-call effects through call cycles and
callbacks; versioned effects travel in `Unit.fx`. A packed function cannot know what
a callback it is given does, so its effect says that it calls its callbacks
(`L_CALLS`, `L_EACH` in a loop) and the importer adds the ones it passes. Escape-proved loops and scratch-only functions get regions; finite setup
allocations and geometric array growth are allowed. A return expression
that cannot jump back into the loop runs at most once per invocation.
Its own loops and repeated calls to the function still count.

An immutable binding can keep the call target of a closure factory if the
factory has a single fallthrough result naming a known function or a
function literal. Each call still makes its own environment. Early returns,
`try` exits and rebinding leave the target unknown. A repeatedly called
anonymous function with a scalar or void result can release scratch on
return when escape analysis proves that no reference reaches a parameter,
capture or global. Recursive callbacks still need a separate proof.

A whole program the proof still rejects goes through `own.y`, which gives every
string kept past a loop turn one owner and frees it when that owner is
overwritten, removed from its array or goes out of scope. The regions placed
before are undone first (`escape.esc_undo`) and placed again on the rewritten
tree, and the proof runs once more. `--dump=owned` prints that tree: `str$hold`
stores a copy outside every region, `str$dup` copies for a borrower, `str$free`
frees and `$own$x` is what the variable `x` has to free. Under `--gc=auto` the pass
only counts if it leads to a proof: otherwise the compile starts over without it and
the collector takes the whole program. Packages, threaded programs, and records, maps, options and arrays of anything but
strings keep the older rules, as does a program with a node kind the pass has
no rule for. A program accepted without this pass never
reaches it, and its bytes do not change.

`--gc=poison` is `--gc=never` for debugging that pass: a freed string is
overwritten and its block is not handed out again, so a use after free stops
the program or prints nonsense every time. `./ytest fuzz --own [ITER] [SEED]`
writes random string programs, computes what each must print with its own
interpreter, and compares the collected, poisoned and default builds; it then
counts the blocks still allocated after 100 and 2100 rounds to find leaks.

Without a proof the linker still checks for potentially repeating allocations in
the reachable code before it adds the collector; threads always get one.
`--gc=always` and `--gc=stress` both force GC. Native compiler build
recipes use `--gc=never`; its process-ending entry region owns shared pass state
until exit. The call-region pass follows paths through the process entry even
when the program already has a no-GC proof. Repeated helpers can therefore
release scratch before returning to that long-lived caller. Source reads,
canonical type strings and IR optimization use explicit inner regions: only
the finished text or scalar buffer is copied out. `--time` counts bytes
allocated, including released scratch, not peak RSS. Tool recipes still use `--gc=auto`.
The legacy test corpus passes it too (`yt.cmd`, `yc.compile`); the `lifetime` suite
tests `--gc=never` and, with `yt.raw_cmd`, the default. `--gc=stress` opts in and runs a
cycle at *every* allocating slow path — the collector's own test (a missed root
shows up as a crash in minutes, not days), used by the `gc` suite, and a very
slow build.

The heap report (`heap: ...`, at `-W 1`/`extra` and above) warns at every
allocation that repeats — in a loop, or in a def that is recursive, called in a
loop, used as a value or called by one of those — with nothing to free it: a
report only (lint.y `lint_heap`, fed the call/operator types by types.y
`heap_index_on`). Bytes unchanged; it is part of the extra/all warning level so
a default build stays quiet.

`region { .. }` frees everything its block (and its callees) allocated when it
ends; `heap { .. }` allocates outside every open region (what must outlive it: a
std unit's cache, a kept copy). Parsed as the internal calls `region$`/`heap$`
(contextual words: only at a statement's start before `{`); runtime in
arch/regions.s (an arena with regions as marks, the record in the frame; `heap`
goes through hooks the first region installs); one thread only.
`break`, `continue`, `return` and a failed `try` release each block they
leave. Deferred actions run in reverse order before the enclosing block
releases its memory.
escape.y checks that nothing made in a region outlives it (per-def summaries,
std's in the pack: `Unit.fx`) and wraps every loop body that passes in
`region$auto`. With GC enabled, the allocator hands an automatic arena to the
collector (`y_region_spill`) once it reaches 32 MiB or before a single allocation
needs a chunk larger than 4 MiB. The collector can then give that allocation
its own mapping. Builds without a collector disable this fallback and keep
reclaiming large turns. The loop region covers the condition and step,
even with an empty body.

A loop-local `[long]` literal with one to eight elements can use individual
frame slots when every use reads a constant in-bounds index. The initializer
still evaluates every element once in order. Aliasing, rebinding, writes,
address-taking, captures and dynamic indices keep the array representation.
The proof belongs to the checked unit and is shared by escape analysis,
lifetime analysis and native emission. Source-level `noalloc` rules still apply.

For a map with `long` values, a local lookup result used only for presence
tests and unwrapping can keep the value in a frame slot. This includes the
temporary in `m[k] ?? fallback`. The lookup runs once: later insertions and
overwrites cannot change the saved result. Passing the option on, capturing
it or assigning to the binding keeps the ordinary boxed representation.
Map writes must account for the lifetime of both the key and the value.

When a whole loop or repeatedly called helper cannot use one region,
`escape.y` groups statements through the last use of their references and
captured bindings. An uncaptured scalar used later can keep its slot
outside the group. Its initializer stays at the original evaluation point.
A scalar append or direct call can save arguments in frame slots in source
order, release scratch, then grow the array or invoke the callee. A direct
call may also save an existing array, record, map or set. The checker treats
each saved argument as a store into outside memory to rule out references
to scratch. Deferred actions keep their original scope. L10 summaries account
for retained map keys, writes through aliases and calls from recursive functions. Rebuild
older packages to use their proofs.

Direct bulk appends such as
`dst += src[lo:hi]` with matching element types pass a temporary header
to `y_arr_extend`. The source stays rooted until the copy completes.

## `--ob`

`--ob` is the opt-in obfuscation mode, and there is one level: the bare flag and
`--ob=full` both select the strongest preset. It transforms the program's own IR
at final link (`obfuscate.y`: constant splitting, frame shifts, opaque junk,
indirect calls, shuffled blocks, dead bodies, shuffled literal/global pools,
dense diversity), seals the image and starts it through a plaintext page
(`seal.y`, `asm_link`), makes code pages decode lazily on SIGSEGV (runtime
messages are decrypted eagerly, because a syscall reading a PROT_NONE page gets
EFAULT rather than a signal; literals and the bytecode after `y_obf_data_start`
are decrypted page by page, and a literal use touches one byte per page first),
and compiles eligible helpers (frame, heap/global/closure memory, x86-64 calls)
into generated bytecode with per-function opcode maps, run by a native
interpreter (`obf_vm.y`). `--ob-key=PATH` implies full and keeps the stream key
out of the binary; a missing or wrong key fails before `_start`. `--ob-key-fd=N`
reads that key from descriptor N, so a launcher can pass an anonymous pipe
instead of a path.

`--ob-seed=N` is reproducible; `--ob-report` prints a build id and counts;
`--ob-map=PATH` writes a label/address map outside the binary. There are no
strength knobs: body order is shuffled, every std body is rewritten, the
per-function opcode maps use the high diversity setting, and the bytecode VM and
anti-debug checks are always on. A keyed hash of the sealed ciphertext refuses a
modified file; each cipher page also has a keyed MAC in the plaintext loader
table, and the fault handler checks the decrypted page at first touch (a changed
entry or a page patched before use exits 139; a patched loader can skip the
check, and memory patched after first use is not rechecked). A key-derived
canary replaces the fixed magic; full mode reads TracerPid (it must not become a
tracee, or lazy faults would go to the tracer).

Obfuscation covers Linux ELF and Windows PE: a PE build gets the static pass, the
flatten layer (the bytecode interpreter is SysV-flavoured, so `bytecode` means
flatten there), a plaintext entry stub that decrypts code and `.rodata` in place
(in a writable `.text` by default, with separate permission changes under `nx`), a keyed image hash and `IsDebuggerPresent`; its key is
embedded (no `--ob-key` on Windows), there are no lazy pages or per-page MACs,
and anti-debug is a patchable speed bump. It refuses `-g` and also `--pack`,
`--emit=asm`, `--emit=source` and `--target=kernel`. The meta generator, the pack
stub and package objects run with the pass suspended. `ytest obf` is the slow
suite; t900-t913 in `test/y/native` are the daily smoke test. The mode is
obfuscation, not a cryptographic boundary: keys are recoverable, the cipher and
loader are per-build and page-keyed (there is no plaintext salt table), and the
anti-debug checks are a patchable speed bump, not anti-VM or tamper proof; `make
obf-audit` runs the `obf` suite (`src/tools/ytest/su_obf.y`); the bytecode gets an
additional per-function xor and the flatten layer has two dispatch hubs and a
bogus state.

## `--pack`

`--pack[=METHOD]` writes a self-decompressing executable. Pass a single Y
source file or an existing Linux ELF64 (x86-64 or AArch64) or Windows PE32+
(x86-64 console or GUI) executable. Use a different output path. An existing
image selects its own launcher. The methods are `dynamic` (the default:
64 KiB blocks, lazy matching, a Huffman tree per block), `store`, `fixed`
and `lz`. Both launchers use `src/y/packstub_lz.y` to decode the body and
`YCCPACK2` trailer. The whole image is decoded on every run; `make pack-bench`
compares sizes and startup costs on Linux.

- Linux (`src/y/packstub.y`) decodes into a memfd and uses `execveat`, keeping
  the same pid and descriptors. For an ELF compiler carrying a std pack, the
  driver stores that pack plain before compressing the image.
- Windows (`src/y/pe_packstub.y`) verifies a CRC-32 stored just before the
  body, writes the exact PE to a new temporary directory, starts it with
  `CreateProcessW`, waits, then removes the file and directory. The child
  inherits the original command line, environment and working directory;
  the launcher returns its exit code. The child has its own pid and executable
  path. Programs relying on DLLs or assets next to their executable should
  use an unpacked distribution. The temporary directory must allow execution;
  forcibly terminating the launcher can leave it behind. The PE and the
  encoded body are each limited to 99,999,999 bytes.
