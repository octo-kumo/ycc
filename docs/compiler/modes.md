# The std pack, memory modes, `--ob` and `--pack`

Reference for the parts of `ycc` that change what a build carries or how it
runs. The rules a change follows are in `AGENTS.md`; this is the detail behind
them.

## The std pack

`make ycc` builds `./ycc` with `cycc` and attaches the pack stub and the std
pack — `base || STUB || LEN8 || "YCCSTUB1" || stdpack || LEN8 || "YCCPACK1"`,
the stub's frame first so the std pack keeps the last 16 bytes — then verifies
that `./ycc` self-compiles to the same bytes. `make pack-bench` reports what
`--pack` costs.

**No std source is embedded in the compiler.** Every `src/y/std/*.y` is a unit
compiled into the std pack attached to `ycc`: the four core units and the
twenty-nine library modules alike (`kmem`, `yfs`, `fd` and `kernel` among them:
`ycc --target=kernel` needs no checkout either). `STD_SRCS` in the Makefile makes
an edit rebuild every packed binary. Edit them directly; there is no generator,
and `str.y` holds no string literals. A source is read from disk (`src/y/std/`,
or `std/` beside the binary: native.y `std_lib_path`) only to build the pack,
under `--std=source`, and by a compiler with no pack attached (`cycc`, a
bootstrap generation) — so a packed `ycc` does **not** see an edit to a std file
until it is rebuilt; test one with `cycc`, `--std=source`, or `make ynew`. A
project-local `name.y` (beside the importer or in a package root) shadows the
std unit `name`.

**The runtime assembly is not embedded either.** `src/y/arch/*.s` is cut into
blocks of IR once (native.y `arch_blocks`: one per column-0 label, a line an IR
form reproduces exactly as an item, any other line as raw text) and the std pack
carries the blocks (`arch.linux`, `arch.win`, `arch.wselftest`, `arch.threads`,
`arch.wthreads`, `arch.math`); a compile decodes only the blocks it keeps. The
files are read from disk (`arch_src`) only to build the pack or by a pack-less
compiler, so the same rebuild rule as for `std/` applies (`ARCH_SRCS`).
Whole-line `#` comments are dropped before the in-tree assembler sees them;
`make asm-check` checks the files with GNU `as`.

**A built `ycc` is self-contained.** All thirty-four std units (33 plus
`gui@web`) travel precompiled in the std pack attached to the binary (pack 11:
each unit stored and compressed on its own with its decoded length, so a compile
decodes only the units it links, each in one pass), so a copy in an empty
directory compiles `import fs`/`net`/`args`-style programs with no source
anywhere. A lone `ycc --std=source` has nothing to compile from and says so.

## `--gc`, regions and the heap report

`--gc=never|auto|always|stress` (default `never`): checked lifetimes, with no
collector unless explicitly enabled. `lifetime.y` propagates allocation,
repetition, heap-bypass and unknown-call effects through call cycles and
callbacks; versioned effects travel in `Unit.fx`. Unproved reclamation is an
error. Escape-proved loops and scratch-only functions get regions; finite setup
allocations and geometric array growth are allowed. `--gc=auto` opts in and
omits GC where no repeated allocation is possible; `always` forces it;
`--gc=never` is checked, and `--gc=stress` is its own mode. Native compiler build
recipes use `--gc=never`; its process-ending entry region owns shared pass state
until exit, with temporary inner regions. Tool recipes still use `--gc=auto`.
The legacy test corpus does too (`yt.cmd`, `yc.compile`); the `lifetime` suite
uses `yt.raw_cmd` to test the public default. `--gc=stress` opts in and runs a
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
goes through hooks the first region installs); one thread only. A
`break`/`continue`/`return` out of one releases it (native.y `gen_rg_leave_to`).
escape.y checks that nothing made in a region outlives it (per-def summaries,
std's in the pack: `Unit.fx`) and wraps every loop body that passes in
`region$auto`; with GC enabled an automatic arena past 32 MiB is handed to the
collector (`y_region_spill`). Checked builds disable this fallback and keep
reclaiming large turns.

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

`tools/keyserver/` is a server/launcher prototype that hands a sealed binary its
key (X25519, direction-separated ChaCha20-Poly1305 with AEAD-encrypted licence
proofs, per-user licence HMACs, a pinned RSA server signature, binary-hash
allowlist, persistent client-nonce store, connection timeouts and a global
failure rate limit); it also has an optional TPM 2.0 quote path
(`tpm2_checkquote`, PCR allowlist, client nonce), verified with `swtpm`; it is
not TLS and hardware TPM/SEV/TDX verification needs the deployment host.
`tools/remote/` is a remote-execution prototype (token-authenticated argv/stdin
with per-argument quoting, multi-token files, persistent nonce replay refusal,
CPU/address-space/file limits, a 15 s timeout and 60 KiB input/output caps; no OS
isolation yet). Each tool's usage is in the header comment of its
`server.y`/`client.y`; `tools/keyserver/selftest.y` runs the protocol end to
end. `tools/obf-audit/audit.py` is the external checker behind `make obf-audit`
(`scan`, `tamper`, `gdb`).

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
in a writable `.text`, a keyed image hash and `IsDebuggerPresent`; its key is
embedded (no `--ob-key` on Windows), there are no lazy pages or per-page MACs,
and anti-debug is a patchable speed bump. It refuses `-g` and also `--pack`,
`--emit=asm`, `--emit=source` and `--target=kernel`. The meta generator, the pack
stub and package objects run with the pass suspended. `ytest obf` is the slow
suite; t900-t913 in `test/y/native` are the daily smoke test. The mode is
obfuscation, not a cryptographic boundary: keys are recoverable, the cipher and
loader are per-build and page-keyed (there is no plaintext salt table), and the
anti-debug checks are a patchable speed bump, not anti-VM or tamper proof; `make
obf-audit` runs the external scan/tamper/gdb checks; the bytecode gets an
additional per-function xor and the flatten layer has two dispatch hubs and a
bogus state.

## `--pack`

`--pack[=METHOD]` writes a self-decompressing binary: a stub
(`src/y/packstub.y`), the compressed program and a `YCCPACK2` trailer; the stub
decodes the payload into a memfd and `execveat`s it, so argv, the environment,
the descriptors, the pid and the exit status are the payload's own. FILE may be
Y source or an existing executable (`ycc --pack ./ycc`); a payload that carries
a std pack has it stored PLAIN first, so the codec sees the pack text. METHODS:
`dynamic` (the default: 64 KiB blocks, lazy matching, a heap-built Huffman tree
per block), `store`, `fixed`, `lz`. `make pack-bench` prints the sizes method by
method, the external compressors' floor and the startup cost (the whole payload
is decoded before every run: measured ~35 ms more per invocation on ycc). Linux
ELF only.
