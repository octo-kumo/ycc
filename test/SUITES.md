# Test suites

What each `./ytest` suite pins. `make test` runs the 15 fast suites, `make
test-slow` the 16 slow suites, `make test-all` all 31; the workflow and the
suites run by hand are in `AGENTS.md` ("Tests").

Run `python3 docs/compiler/audit-probes.py` after `make ynew` to check
specialization lifetimes, cache invalidation, stack depth, optimizer safety,
target sizes and tracked bootstrap files. Repeat `--probe` to select individual
checks. The corpus comparison applies each fixture's `// memory-kb:` limit to
both executables, just as the native suite does.

Run `make harden-test` on Linux x86-64 with Python 3 and binutils. It checks
the native hardening presets, project cache isolation, ELF and PE permissions,
sealed and packed launchers, live mappings, overflow traps and threaded GC.
GDB adds fault injection for canaries and closure checks. QEMU adds AArch64
execution. Run `make pe-test pe-cycc` separately on the Windows guest.

| suite | what it pins |
|---|---|
| port | every `test/y/**.y` compiles to identical bytes under `cycc` and the reference, with the same warnings |
| pe-port | the same for `--target=win`, with and without `-g` |
| native | `test/y/native/t*` (stdout, exit, warning markers) and `e*` (rejection messages) |
| lifetime | what `--gc=never` accepts and rejects and that the default links a collector exactly where it rejects, callbacks and overloads across packages, allocation in generic specializations in both call orders, temporary loops/functions, recursive scratch, allocating conditions, callbacks, escaping values, explicit opt-in and large regions under a 64 MiB cap; strings freed by their owner, the same fixtures under `--gc=poison`, and 80 programs of `ytest fuzz --own` |
| native-examples | every `test/y/examples/*.y` the built compiler accepts prints what the reference prints |
| examples, audit, loops, comprehensive | the regression corpora and the inline edge cases |
| ycc-units, ycc | `test/y/ycc/*`; IR equivalence and register liveness, target policies, 8,000-function chains in both orders on an 8 MiB stack, one-liners, warnings, driver failures; hosted examples including Paint's `--no-raw` build, headless input replay and rejection of a one-byte change to the decoded demo |
| fixpoint | three self-compiles byte-identical; `src/y` and `src/y/std` warning-free |
| debug, link, pkg | `-g` output; the std pack, `ycc build` and `vendor` over real projects, std interface and generic cache invalidation, warning replay |
| pack | `ycc --pack`: a packed program runs like the plain one (stdout, exit, argv, environment); every method decodes; `cycc` and `ycc` pack ordinary programs byte-identically; each packs a compiler that compiles the same bytes from an empty directory (the seed can retain a compressed std pack); the refused flag combinations; the packed-size ratchet (`test/pack/sizes.txt`) |
| stdin-eof, net | stdin/EOF; loopback HTTP/TCP, DNS and TLS |
| gui | `std/ui` in the same X server (`test/ui/window.y`: typing, Enter, a click, a shortcut), its GPU and software pictures compared pixel by pixel (`test/ui/parity.y`, skipped without a GPU), 24,000 frames without a block left over (`test/ui/leak.y`), frames on the GPU while a thread allocates under `--gc=stress` (`test/ui/threads.y`) and `examples/ui` built for Linux x86-64 and AArch64, Windows and the web, without a collector except for the to-do list; behaviour is `native/t705_ui`. `std/gui` against an X server (`$GUI_DISPLAY`, else Xvfb, else weston + Xwayland started for the run): present is what the server holds; resize, typing, modifiers, right-button drag, wheel, repeat and WM_DELETE_WINDOW arrive as typed events (`test/gui/`, xdotool and python-xlib). The web hosts share the input trace. Headless: `native/t435`, `native/t970`; Win32: `test/pe/guiwin.y` (`pe-fixtures`) |
| lsp | the server's fixtures under both compilers, `ytest check-refs`, `ytest check-names`, formatter idempotence |
| math | `test/math/ulp_table.txt` within 1 ulp, every answer in it correctly rounded (`ytest math-table`, against `mref.y`'s 320-bit references), the kernel tables the fit (`math-fit`), the assembly kernels what their generators write (`math-gen`), plus the threshold and repetition audits |
| coverage | every diagnostic and manual section has a checked test (`test/COVERAGE.md`) |
| obf | `--ob`: the one full level runs like the plain build; same seed is byte-identical, different seeds differ; the marker and fixed magic are absent from the file; a flipped image byte is refused; the key path is not plaintext; `--ob-map` is outside the binary; gdb cannot start a full build; threads and fork survive the lazy loader (t907/t908); the bytecode call bridge handles recursion and four stack arguments (t909); two calls in one expression drop their argument windows from the virtual stack (t911); setcc/movzbq stay in bytecode (t910); SSE arithmetic, float compares and integer division stay in bytecode (t912); a literal longer than two pages reads correctly through the lazy pages (t913); a sealed PE runs on the Windows machine (`test/pe/obfseal.y`, `pe-fixtures`); the bytecode is per-function xored; bytecode helpers match the plain build and `cycc`; the refusal matrix; `--ob-report` (`src/tools/ytest/su_obf.y`) |
| web-smoke | the web target under Node: `--target=web` writes a site `src/web/yhost.js` validates, `--emit=wasm` writes a module, `test/web/w001_hello` runs, argv and the environment cross the host boundary (`w002_args_env`), `exit(7)` is status 7, every refused flag, `--emit=wat`, the site, `--web=stack`, the host selftest, `web-forms`/`web-census`/`web-abi`, the `test/web` fixtures and cycc/ycc byte parity (`src/tools/ytest/su_web.y`) |
| web | the whole `test/y/native` corpus through `src/web/yhost.js --fuel=200000`, with `NAME.expected.web`/`NAME.skip.web` and the `test/web` fixtures (threads, sleep order, flags, NaN, division, tokens, big bodies, traps, checked, stdin, gui present/keys/resize/grid on the virtual display through `w020`–`w023`, and `snd` into the Node WAV sink through `w030`/`w031`); skips are fork, sockets, exec and obf, each with its reason; the compiler compiled for web recompiles `hello.y` to the native ELF byte for byte (`src/tools/ytest/su_web.y`) |
| web-browser (by hand) | the page in headless Chromium/Firefox: `?ytest=1` `YDONE`, console/stdin/stderr, IndexedDB persistence, `pause_hidden`, `start=click`, `files.bin` under `/app`, the feature check; the canvas and input (`w110`–`w112`: checksum vs `read_back`, opaque pixels, channels, zoom/fit, the native X11 input trace including right-button drag and key repeat, preventDefault/context menu, fit `Resize`); the audio (`w112_audio`: AudioContext running, consumed frames, non-silent page audio, the gesture hook, mute); the page API (`w113_fetch`: a sibling file through the page's fetch, a 404, `param`, `eval`, `open_url`); the default site and `--web=single=true`, `ycc build --target=web`'s site, launcher, `files.bin` and single file; the Node host/gui unit tests (`src/tools/ytest/su_webb.y`, `src/web/test/browser.test.mjs`; `make web-browser`) |
| gc | large objects in automatic regions must fit in 96 MiB under GC stress, two threads of 300k allocations must run in 64 MiB (`test/y/native/t385_gc_threads_alloc.y`), checked `--gc=never` rejects that workload, and two threads of 20k run under `--gc=stress` (a cycle at every allocation, `test/y/native/t389_gc_stress_threads.y`) |
| kernel | `test/kernel/`: each fixture built with both engines (`--target=kernel`), images compared, booted under qemu, serial output and exit status checked (`src/tools/ytest/su_kernel.y`; needs `qemu-system-x86_64`) |
| os | `test/os/`: Y-OS (`make os`) built by both compilers (identical images), then scripted shell sessions booted under qemu and compared with their transcripts (`src/tools/ytest/yos.y`, `ytest os-session`); a session with a sibling `NAME.wav` also asserts the recorded audio is not silent. The kernel modules are `os/kernel/*.y` (yunix: directories, pipes, threads, tty, AC97, AF_UNIX;) |
| treeshake, std-suites | the unused-code cost ratchets, plus four checks a runtime addition must pass: a program that allocates nothing names no `y_alloc` and no collector block, `--gc=auto` omits the collector for a one-shot allocation while `always` keeps and `never` drops it (same output), `ytest deadcode` counts instructions the shake leaves unreachable (`test/treeshake/deadcode.txt`), and `test/treeshake/shapes.txt` records the size of the shapes a runtime change moves first; the `test/std/` self-test suites |

## Ownership fuzzing

`ytest fuzz --own [ITER] [SEED]` checks the pass that frees strings
(`src/y/own.y`, `src/tools/ytest/fzown.y`). It writes random programs over
strings and arrays of strings, works out with its own interpreter what each
must print, and runs three builds: `--gc=always` (is the program itself right),
`--gc=poison` (was something freed too early) and the default (is memory reused
correctly). It then compares the blocks still allocated after 100 and 2100
rounds, which finds leaks. Findings are reduced and saved under `_check/fuzz`.
`FUZZ_SHOW=1` prints the program of one seed, `FUZZ_WHY=1` says why programs
were refused. Run 2,000 programs (about 40 seconds) after changing `own.y`,
`arch/own.s`, `escape.y` or `lifetime.y`.

## Data fuzzing

`ytest fuzz --data [ITER] [SEED]` mutates seed inputs (`test/data/*/fixtures.bin`
and the encoders' output) of the std decoders that parse outside bytes
(`audio`, `img`, `zlib`, `json`, `regex`, `utf8`; `test/fuzz/data.y`) by
truncation, bit flips, random bytes and length fields set to 0, 1, 0x7fffffff
and 0xffffffff, and saves any trap, timeout or cap hit with its input under
`_check/fuzz`. Turn each finding into a hostile-input case in the decoder's
`t*` fixture. A short run (500 inputs per decoder) is in `std-suites`.
