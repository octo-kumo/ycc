# Target descriptions and encoder generation

The compiler supports Linux x86-64 (`--target=linux`, the default), Linux
AArch64 (`--target=linux --arch=aarch64`), Windows x86-64 (`--target=win`), the
freestanding x86-64 kernel target (`--target=kernel`), web (`--target=web`)
and Apple Silicon UI projects (`--target=macos`).

## Native shared libraries

`--shared` writes an ELF shared object on Linux x64 and AArch64, or a DLL on
Windows x64. `--header=PATH` writes C declarations for the explicit `cabi`
entry points. No external toolchain or target SDK is needed. See
[std.ffi](book/std-ffi.md) for declarations, loading, callbacks and lifetime.

The compiler selects SysV AMD64, AAPCS64 or Windows x64 for these boundaries
only. Normal calls keep the Y ABI. Linux clients that use the dynamic loader
need the target interpreter (`/lib64/ld-linux-x86-64.so.2` or
`/lib/ld-linux-aarch64.so.1`) and glibc 2.34+ at **run time**. A pure Y
shared object does not import libc. Windows uses the kernel32 loader API.
On Linux x64 the UI and GPU backends reuse the active loader and native
thread state in these images; a static build retains its own bootstrap.

## Hosted hardening

`--harden` selects the standard preset. The [feature list](compiler/modes.md#native-hardening)
covers project defaults, deltas and compatibility.

| Target | Position independence and permissions | Branch protection |
|---|---|---|
| Linux x86-64 | ET_DYN, PC-relative references, separate R/RX/R/RW loads and RW stack | ENDBR64 and GNU IBT property. The shadow-stack property is omitted for threaded or obfuscated images. |
| Linux AArch64 | ET_DYN with ADRP + ADD, 64 KiB load alignment and thread guard | BTI JC accepts the backend's indirect branches. PACIASP and AUTIASP use matching stack depths around the x28 return slot. |
| Windows x86-64 | DYNAMIC_BASE, HIGH_ENTROPY_VA, a relocation block with no absolute sites, read-only `.rdata` and NO_SEH | ENDBR64 and Y closure checks when selected. No Windows CFG registration. |

GNU properties describe compatibility. Actual hardware enforcement depends on
CPU, OS and loader support. A static ELF does not enable a shadow stack just
by carrying the note. The Linux-only `mdwe` and `nodump` switches are unavailable
on Windows. The Windows runtime uses VirtualProtect to seal imports after
eager resolution and to change permissions for sealed images. Windows
`fork` copies mappings to fixed addresses and rejects `pie` and `heap`.

## Target descriptors

`src/y/target_schema.y` describes the platform's object format, runtime source
blocks, thread runtime and syscall ABI. `target_shapes.y` expands it into
descriptors consumed by the driver, emitter and runtime selection. Changing an
ABI's register list also changes its register-argument count. The Windows
stack area and first stack-argument offset are recorded beside that list.

`src/y/x64_schema.y` describes instruction aliases, operand counts and encoder
expressions. `backend_codegen.y` generates both the assembly-text dispatcher
and the direct IR dispatcher. `encoder_shapes.y` joins those recipes with
`ir_schema.y`, so adding an IR form automatically selects its mnemonic's
encoder. Special operand-dependent encodings remain ordinary functions in
`enc64.y`; both dispatchers call them.

`ir_schema.y` also describes operand fields: numeric words and label identities.
Meta derives each form's wire layout alongside its constants and operand list.
Packing, decoding and both reference scans consume that layout;
new forms inherit their serialization from their operands. Operand order fixes
operand IDs, just as form order fixes form IDs. An instruction has at most seven
operand fields; the generator rejects unknown operands and oversized forms.
`REG`/`IND` carry a register number and size. `MEM`/`MEM0` carry base, index,
scale, displacement and label (-1 when absent); `MEM0` omits textual displacement.

A new platform requires a descriptor, its runtime assembly blocks and an object
writer if it uses a new format. Platform-specific startup, syscall instructions
and foreign-call conventions still need implementation. The schema supplies
policy; it does not invent an ABI implementation.

The AArch64 backend lowers the shared instruction IR in `enc_a64.y`. Packed
units retain their existing register identities, value layouts and Y calling
convention, so the same precompiled std pack works for both architectures.
`TARGET_ARCH` describes these shared IR registers; `arch_id()` names the actual
output architecture and OS. The x86 encoder and its generated dispatchers are
unchanged. AArch64 uses fixed-width instructions, checked branch relocations
and full-width address materialization; the ELF writer selects EM_AARCH64 and
64 KiB segment alignment for both 4 KiB and 64 KiB Linux kernels. `-g` includes
symbols and source lines. `--emit=asm` emits AArch64 `.inst` directives with symbolic
branches and address relocations, which Clang's AArch64 assembler also accepts.

The Y stack uses x28 and eight-byte slots. Calls explicitly push return
addresses, preserving existing packed closure and argument layouts. x16–x27
and x30 are lowering scratch registers, and x29 holds the Y frame pointer.
At a Linux syscall boundary SP is aligned below the live Y stack; x0–x5 hold
arguments and x8 holds the syscall number. The runtime translates its shared
Linux syscall identities and adapts stat layout, open flags, poll timeouts,
fork/clone, pipe/dup and thread-local storage. Raw syscalls reuse the collector
parking protocol, including dynamically selected syscall numbers. Thread startup copies the saved
registers onto the child stack; exiting threads unmap their stack without
subsequently reading it. Atomic exchange uses acquire/release exclusives and
memory barriers. Floating point lowering preserves the runtime's NaN and
float-to-integer conventions.

A user's `syscall()` takes **AArch64 Linux numbers** on this target (write 64,
openat 56, close 57). Standard library calls remain portable. Both Linux architectures support all
four `--pack` codecs and static, seal and full obfuscation, including the
bytecode VM, external keys and key descriptors. Pack stubs use their own
host syscall ABI; an existing ELF selects the matching stub automatically.
Built compilers carry both stubs, so cross-packing works without source files.
The outer `YCCSTUB1` frame is unchanged; its body is now
`"YCCSTB2!" || X86_LEN8 || x86_stub || aarch64_stub`. Older single-stub frames
remain readable for their matching architecture.

Sealing keeps the cipher's 4 KiB logical pages and uses 64 KiB protection
pages on AArch64. The loader synchronizes instruction caches before execution.
Lazy faults enter on the kernel's signal stack, remap the native argument
registers and return through AArch64 `rt_sigreturn`. During sealed execution
SP stays aligned below the live Y stack, including between syscalls, so signal
frames cannot overwrite it. The shared loader and bytecode interpreter are
lowered through the same backend as ordinary code.

`make ycc-aarch64` builds a self-contained compiler for AArch64 Linux. Copy it
to an ARM machine and run it directly; its default target is AArch64.
`--target=linux` cross-compiles back to x86-64. Compiler host calls and meta
execution follow the running executable independently of its output target.
No external cross toolchain is needed. Windows ARM64 and a freestanding
AArch64 kernel remain outside this target's scope.

`make aarch64-test` (or `YCC=$PWD/ynew ./ytest -j4 aarch64`) compiles the native
corpus and runs it through `qemu-aarch64`. `QEMU_AARCH64` overrides the emulator.
The suite checks both target flag spellings, ELF headers, debug builds, an
independently assembled listing, C/Y image parity, native syscalls and a blocked
raw reader during collection, plus existing expected output,
exit status and warning markers. Fixtures with hard-coded x86 syscall numbers
carry `.skip.aarch64` explanations. The suite also checks every pack codec,
argv/environment/exit preservation, both hosted cross-compilation directions,
source-free std and stub lookup, meta execution, two byte-identical ARM
self-compiles, and concurrent lazy faults across many pages. Hosted meta and
packing tests under qemu-user need the AArch64 binfmt_misc handler so child
executables can run. Seal tests disable anti-debug under QEMU because it does
not implement `ptrace`; full mode still exercises its default dumpable guard.
Execution checks are skipped when QEMU is absent; header and driver checks
still run.

Keep serialized form IDs stable. Run the self-compilation gate and corpus
comparison after changing encodings. Windows execution checks run on the real
machine configured by `.pe-vm.conf`, through `make pe-test`.

## Runtime capabilities

| Capability | Linux x86-64 and AArch64 | Windows x86-64 | Web | Freestanding kernel |
|---|---|---|---|---|
| Files and paths | Host filesystem | Host filesystem | Virtual filesystem, with host-specific mounts | Kernel services and Y-OS filesystem |
| Processes and threads | Native processes and threads | Native threads and process creation, with a fork runtime | Host-scheduled threads | Kernel scheduler and user-process services in Y-OS |
| Network | Host sockets | Winsock | Page requests through `web` | Y-OS local IPC |
| Terminal and GUI | Terminal, Wayland (x86-64 glibc), X11 or headless | Console and Win32 or headless GUI | Browser console and canvas | Serial console and Y-OS display services |
| Audio | Host audio backend | waveOut | Browser AudioContext or Bun WAV sink | Y-OS AC97 |

The [raster device](book/std-gfx.md#choose-a-device) for `std.scene` and
`std.viewport` is separate from standalone UI presentation. It supports
Linux **x86-64** offscreen and with X11, using EGL and OpenGL ES 3 or a
Vulkan 1.1 loader and driver with `libshaderc_shared.so.1`. Other UI
backends do not imply a working scene device.

Linux and Windows expose target I/O status codes through the checked file
reader. Web uses the host's virtual descriptor status. Kernel applications
use the kernel services documented in the manual. Tests for each target are
listed in the contributor guide. [Test suites](../AGENTS.md#tests)

## Apple Silicon UI projects (`--target=macos`)

Generate the project on Linux or Windows. Transfer the output directory to a
Mac running macOS 12 or newer with the Apple Command Line Tools installed:

```sh
./ycc --target=macos -o Gallery examples/ui/gallery.y
# On the Mac:
make -C Gallery -f ui_macos.mk
Gallery/app
```

This is native AArch64 assembly and an AppKit host, not a web view. The final
Mach-O link uses Apple's SDK. `-o` names a directory (default `a.macos`);
`--emit=asm` produces just the assembly. `target.os` is `macos`, `target.arch`
is `aarch64`, and the overlay suffix is `.macos.y`. The host provides a
single window, keyboard and pointer events, IME, clipboard, accessibility
elements, displays at backing resolution, Core Text fallback glyphs, Metal
and a Core Graphics software path. Standard streams, arguments, environment,
clocks, memory and basic file operations are available. This is not a general
Unix port: no raw Linux syscalls, thread creation, child processes, network
or audio host. `run`, `-g`, packing, hardening and obfuscation are unavailable
for this target. See [the window guide](book/std-ui.md) for renderer selection.

## Windows (`--target=win`)

### Running the PE gates on the device-lab VM

The Windows 10 KVM guest starts on demand. `ytest` connects over SSH but
does not boot it. If localhost refuses the connection, start the guest
before changing SSH settings. Run on the Linux host as `aiagent`, outside
the sandbox, with access to KVM and the systemd user bus.

Use the git-ignored `.pe-vm.conf` (or `PE_VM_CONF`), based on
[`pe-vm.conf.example`](../pe-vm.conf.example). The lab's `share_local` is
`/home/aiagent/Projects/win-shared`; `ytest` maps `\\10.0.2.2\winshare` to
`Z:` in each SSH session. Keep share credentials out of version control.

```bash
(
  set -e
  trap 'timeout 360s winvm stop' EXIT
  timeout 360s winvm start  # waits up to 180 seconds for SSH
  timeout 30s winvm ssh hostname
  make -j1 pe-test pe-cycc
)
systemctl --user is-active winvm.service   # expect inactive
systemctl --user is-enabled winvm.service  # expect disabled
```

Keep the service disabled. Bound every `winvm` call with `timeout` because
a frozen guest can leave SSH hanging. To diagnose share access while the
guest is up, run `timeout 30s winvm ps --share 'Get-ChildItem Z:\'`.
Copy back results and clean up manual runs before shutdown. Never force-stop
without authorization. See `~/.local/share/winvm/README.md` for host setup.

### Windows runtime

`--target=win --pack` wraps a program for distribution as one x64 executable.
`--pack` also recognizes an existing PE32+ console or GUI executable and
preserves its subsystem. The compiler embeds the Windows launcher source,
independent of the two prebuilt Linux stubs. On startup it extracts the
program to a new temporary directory and runs it as a child. See
[packing](compiler/modes.md#--pack) for process and file semantics.

**The kernel boundary.** Nothing in a std unit reaches the kernel except through
`os_call("y_os_…")` (a raw `syscall` in a packed unit would bake the HOST's
argument convention; a user program's own `syscall` is the host OS's numbering,
NT on a PE). The Windows half of every name is in `src/y/arch/wsys.s` (NT direct
syscalls), `wproc.s` (fork, spawn, wait, pipe), `wnet.s` (Winsock), `wcon.s`
(console, waveOut), `wgui.s` (a call into user32/gdi32 and the window procedure,
below) and `wthreads.s` (the thread runtime). Native interop also generates
`y_os_ffi_*` in `src/y/call_bridge.y` and adds its loader imports to the PE.
Other DLL functions are looked up on first use
(`y_w_api`, cells of `yw_apis`), so a program that opens no socket never loads
ws2_32. A PE executable runs the NT syscall self-test at startup (`arch/wselftest.s`), so a
drifted `w_sysno` fails loudly instead of calling the wrong Nt function; the
numbers that move between Windows builds are not pinned
(`NtQueryFullAttributesFile` is read out of the running ntdll, `y_w_sn_attrs`;
the system time comes from KUSER_SHARED_DATA).

**What a real kernel enforces and wine does not:** 8-byte alignment of every
pointer argument of an Nt call (a frame slot for a handle, an
`OBJECT_ATTRIBUTES` or an out-buffer at an offset that is not a multiple of 8
fails with STATUS_DATATYPE_MISALIGNMENT), a 16-byte aligned stack at a call into
a DLL, and an IAT that starts non-zero (the loader measures it by walking to the
zero terminator, so the `.bss` head that holds it is file-backed and prefilled
with the hint/name RVAs: `pe_bss_raw`, `pe_iat_image`).

**What differs from Linux, by design:** a socket handle is the descriptor; there
is no `fork` in Windows, so `fork` starts a copy of the executable and copies the
heap into it at the same addresses (`wproc.s`), and the child inherits only
inheritable handles; the shell is `cmd.exe /d /s /c`; file modes are the
READONLY attribute; `tui` needs a console (virtual-terminal input and output are
switched on) and has no watchdog child; `std.audio` plays through waveOut; a refused
loopback connect takes about 2 s.

**Windows and rendering.** `std.ui` lives in `src/y/std/ui/`. Set
`subsystem = "gui"` under `[package]` in `y.toml` for a Windows application
without a console. `ui_sys.y` picks the window system and renderer:
Win32 with Direct3D 11, Wayland or X11 with OpenGL ES 3, AppKit with Metal,
a page with WebGL 2, or the software renderer in `ui_paint.y`. The shader
math is shared (`shader.glsl` with HLSL and Metal wrappers); `test/ui/parity.y`
compares OpenGL ES to software.

On Linux, auto-selection tries a native Wayland connection when
`WAYLAND_DISPLAY` or `WAYLAND_SOCKET` is set, then X11. The Wayland path
uses the Wayland video driver in `libSDL2-2.0.so.0` (SDL2 or SDL2-compat).
It does not require XWayland. `UI_PLATFORM=wayland` or `x11` requires that
window system. Other ports accept `win32`, `macos` or `web` respectively.
`UI_PLATFORM=headless` selects an offscreen surface. `UI_BACKEND=soft`
disables GPU drawing independently, `gpu` accepts software GL drivers, and
`headless` retains its original meaning. High-contrast outlines and reduced
motion can be requested on Linux with `UI_HIGH_CONTRAST=1` and
`UI_REDUCE_MOTION=1`.

A static Linux ELF has no dynamic loader, and GPU drivers are shared libraries. `ui_dl.y`
maps the system's `ld.so`, describes to it a program in memory that imports `dlopen` and
`dlsym`, and starts it on a stack of its own with `y_os_lib_start`; that program's entry
point is the label `yll_back` in `prelude.s`, which returns to us. `y_os_lib_call` then calls
C functions. It exchanges the `%fs` base around each one, because glibc and Y's threads both
keep their state behind it, and counts as a system call to the collector. When the kernel's
`AT_HWCAP2` advertises FSGSBASE the loaders pass a negated TLS base to request a user-mode
exchange. A CPU feature bit alone isn't sufficient: older kernels use `arch_prctl`.
Host-linked calls keep the host's TLS and do not use this exchange. `y_os_map` is
`mmap`. AArch64, Windows and the web answer -ENOSYS to these, so an AArch64 window is drawn
in software.

**Regenerating assets.** Builds use the checked-in files. Run these tools from
the checkout root with `./ycc run FILE -- ARGS`. Keep the asset licences with
the generated files. Prefer an explicit temporary output when comparing data.

| File | Arguments and prerequisites |
|---|---|
| `src/tools/ui/mkfonts.y` | `INTER_DIR MONO.ttf LUCIDE.ttf CODEPOINTS.json [OUT_DIR]` or `--text INPUT.ttf OUTPUT.ttf` for a standalone text face (e.g. Noto Serif SemiCondensed Bold 2.015 → `Serif-Bold.ttf`); see the file header for required TrueType tables |
| `src/tools/ui/mkkeys.y` | `/usr/include/X11/keysymdef.h OUT`; ICU 77 for Unicode 16 normalization |
| `tools/tui_unicode.y` | `[OUT]` or `-` for stdout; ICU 77 for Unicode 16 properties |
| `os/tools/genfont.y` | `SourceCodePro-Regular.otf [OUT]`; FreeType 6, stdout by default |
| `os/tools/genwall.y` | `SOURCE.png > OUT.yvg` with the original artwork, or `--svg OUT.svg < os/assets/wallpaper.yvg` to inspect the checked-in image |

The ICU and FreeType tools use the Linux x86-64 loader above. For browser
screenshots and input replay, see `src/tools/ui/webshot.mjs`.

## Web (`--target=web`)

`web` is a wasm32 target: linear memory is 32-bit, values are 64-bit, and the
only imports are `y.sys` (the Linux syscall table, number first) and `y.trap`
(a signal number). The object writer is `src/y/wasm_link.y` + `wasm_lower.y`;
the runtime blocks are `src/y/arch/prelude.s` with the replacements in
`src/y/arch/web.s` (the audio and host-call entries, and -ENOSYS for what only a
Linux process can do).

The shared IR, after the same optimizer passes as a native build, is lowered
into **chunks**: a chunk is a wasm function holding one Y function, cut into
cases at its labels and after its calls. Every transfer to another chunk is a
`return_call` (or `return_call_indirect` for a token), so Y's stack grows in
linear memory, not in the engine's. A code address is a token
`2^40 + (chunk << 20) + case`; it can never be a wasm32 pointer. The register
file and flags live in wasm globals between chunks, copied through a 512-byte context by
`ctx_save`/`ctx_load`; the host schedules green threads at syscalls and fuel
points and reads the yield reason from `why()`. `set_why` is the host's way to
set that reason before `resume`.

Inside a chunk the registers are locals (global *n* in local *n* + 1), and
`wasm_lower.y` makes structured code of the cases: a backward branch becomes a
`loop`, a forward one a `block`, and a `br_table` remains only over the cases
that something outside can enter (a call, a return address, the host after a
fuel stop). A chunk loads only the registers it can read before writing them
and stores only those it has changed. A compare and the branch or `setcc` that
follows it are one wasm comparison; the full flag state is written only for a
consumer in another case. `-g` keeps the function and global names and the
`ysrc` section (function, offset, `file:line`).
`make web-fuzz` runs random instruction sequences natively and as wasm and
compares every register and memory word. Run it after changing the lowering.
To replay individual seeds: `make web-fuzz SEEDS="11 12" WEB_FUZZ_ARGS="-n 20 -j 2"`.

The module exports `memory`, `resume(i64)`, `ctx_save(i32)`, `ctx_load(i32)`,
`set_fuel(i32)`, `why() -> i32` and `set_why(i32)`. The `yweb` custom section
carries `abi`, `stack_lo`, `stack_hi`, `data_lo`, `data_end`, `heap_lo`,
`entry`, `chunks`, `threads`, `gui` and `audio`. The host refuses an unknown
`abi`. The initial stack is the Linux one (argc, argv, envp, auxv), and the initial `rsp` is context slot r4.

Private syscall numbers; they start at 22784:

| nr | name | args | result |
|---|---|---|---|
| 22785 | `HOST_SYM` | `name_ptr, len` | handle > 0, or 0 |
| 22786 | `HOST_CALL` | `handle, args_ptr, n` | the function's result (may block) |
| 22787 | `AUDIO_DEVS` | — | 1 or 0 |
| 22788 | `AUDIO_OPEN` | `rate, channels` | handle > 0, or −errno |
| 22789 | `AUDIO_WRITE` | `h, ptr, len` | `len`, or −errno (may block) |
| 22790 | `AUDIO_CLOSE` | `h` | 0 |

Every other number is the Linux x86-64 syscall table, answered by the
JavaScript host (S9). Statuses are `exit_group(n) & 255`, `128 + signal` for a
trap (SIGILL 132, SIGTRAP 133, SIGFPE 136, SIGSEGV 139), 139 for any other wasm
trap, and 134 for a host bug.

The host runs processes as well as threads. `fork` copies the memory, the
register context and the descriptor table; the child is scheduled beside its
parent, `wait4`, `kill` and `pipe` work between them, and a trap in a child
ends only the child. There is no `execve`.

Sound uses the four private audio numbers: the Bun host records the
interleaved 16-bit samples to a WAV with `--audio=FILE.wav` (nothing blocks),
and the browser host plays them through an inline `AudioWorklet` (a
`ScriptProcessorNode` fallback when a CSP refuses the Blob URL); a browser
`write` blocks the green thread while more than 250 ms is queued, `close` until
what was written has been played, and the first
pointer or key gesture resumes the context and drops backlog beyond 100 ms.

`std.window`, `std.gfx`, `std.viewport` and `std.audio` have `web` overlays.
`window_web.js` owns one canvas that fills the page, its DOM input and waits
paced by `requestAnimationFrame`. `webgl.js` is the WebGL 2 driver: one host
call per draw or upload, cached state, and no error queries unless the page has
`?gfx=check`. Both are loaded through `web.eval` when a program opens a window
or device. They register `window.*` and `gfx.*`; `__ygfx` counts calls, draws
and bytes, and its `lose()` forces a lost context for tests.
A program links precompiled std units by function number, so a std overlay only
replaces functions and adds declarations after them. It imports no module.

`std.ui` uses `ui_web.y` and its embedded `ui_web.js` for browser input and
rendering. The host's low-level display functions are not a separate std unit.

`std.web` is the page's own API:
`available`, `platform`, `sym`, `call`, `call_str`, `eval`, `log`, `param`,
`open_url`, `fetch`, `persist` and `download`. Off the web every one of them answers "not available"
(false, "", 0, none) because `y_os_host_sym` answers 0, so a program that
imports it compiles for Linux, Windows and the kernel unchanged. A host
function that answers a string takes `(buf, cap)` as its last two arguments
and returns the length, or `-(needed)` when it did not fit; `call_str` retries
once with that size. A small negative is an error and becomes none, which is
how `param` says "no such parameter" (-ENOENT) and `eval` says "it threw"
(-EIO). `log` is one line: the page writes it with `console.log`, the Bun
host appends one newline to the program's own stdout so the output keeps its
order with `print`. `fetch` answers a handle into the host's table, `fetch_len`
its length, `fetch_read` copies it into `(buf, cap)` and `fetch_free` releases
it; the host's promise blocks the calling green thread. The Bun host is platform
"bun" (no query string, `vm.runInThisContext` then a function body for eval,
a `file:` URL or a path relative to the working directory read from disk,
otherwise Bun's fetch, and `open_url` false); the page is "browser" (`param`
from `location.search`, eval as an expression then a function body, `fetch`
with a non-2xx status or a network error as none, `open_url` a `window.open`).
`persist` waits until every change under `/home/web` is in IndexedDB and is
false when the page has no database or the transaction failed; the paths stay
queued, and the page shows a dismissible notice until a write succeeds. A
database that cannot be read is never written. `download` saves bytes through a
Blob URL. Under Bun files are real, so `persist` is true and `download` false.
A page may register its own `app.*` functions and reach them through
`sym`/`call`/`call_str`.

Any change to these numbers, the import/export signatures, the context layout,
the token encoding or a host function's arguments bumps `abi` here, in
`src/web/abi.js` and in the `yweb` section together; `ytest web-abi` checks
that the three agree.

## The web page

The page provides the stage the application runs in: one full-window area. A
program that opens a gui window draws into the viewport; a program without one
gets the console (the page's stdin/stdout/stderr). `[web] console = "show"`
adds the console over a window; `"hide"` keeps it closed; `"auto"` follows the
program.

The site writer inlines `page.css` and the page's linked host modules into
`index.html`, so `ycc --target=web -o DIR prog.y` writes `index.html`,
`NAME.wasm` and (when `[web] files` is set) `files.bin`. A window program that
exits with an error leaves its last line of stderr and a reload button. `--web=single=true`
inlines the module and the bundle as data URLs and writes one file; `--emit=wasm`
writes `NAME.wasm` alone. The
`[web] zoom` default is `"1"` (100%); `"auto"` is still the largest integer
that fits in fixed mode. A `[web] template` page keeps the four placeholders
`TITLE`, `CONFIG`, `HOST` and `MODULE`.

`ycc build --target=web` writes the same site under `build/web/NAME/`, a
single file under `build/web/NAME.html` when `single = "true"`, and a Bun
launcher under `build/web/bin/NAME`. The launcher keeps its host in
`build/web/bin/host/`.

## The compiler in a page

`make web-release` writes the two browser assets of a release into `WEB_OUT`
and runs `src/web/test/release.test.mjs` on them:

- `ycc.wasm`, the compiler itself built for `--target=web`, with its std pack.
- `ycc-web.js`, one classic script with that module, the embedding runtime
  (`src/web/embed.js`) and the examples of `examples/play/index.json`.

GitHub answers a release download without CORS headers, so a page cannot
`fetch` one, but it can load a script from anywhere:

```html
<script>
  function yccRelease({ format, protocol, version, files }) { /* 1, 1, "v0.1.10", ... */ }
</script>
<script src="https://github.com/OWNER/REPO/releases/latest/download/ycc-web.js"></script>
```

`files` holds the bytes of `ycc.wasm`, `embed.js` and `examples.json`.
`embed.js` defines `Yweb`: `Yweb.serveCompiler(self)` in a Worker compiles and
runs the language server (`ycc lsp`), and `Yweb.serveProgram(window, post)` in
a frame of its own runs one program with its console, window, sound and files.
Everything goes through messages; the comment at the top of `embed.js` lists
them. A page deployed today meets the releases of tomorrow: adding fields and
events is fine, and changing what one means needs a new `PROTOCOL`.
