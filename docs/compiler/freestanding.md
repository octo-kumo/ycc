# Freestanding bindings and the Y-OS migration

These tests use the kernel target on x64 in QEMU, not a hosted process
pretending a register is a file. Run `YTIMEOUT_SCALE=3 make dev SUITES="kernel os"`
on a busy host. The multiplier extends waits, not the expected transcripts,
exit statuses, pixels or sound checks. The OS suite needs the tools listed in
[the suite guide](../../test/SUITES.md).

## What runs without a host

| Operation | Checks | Links | Boots | Runtime evidence |
| --- | --- | --- | --- | --- |
| Fixed arrays, pointers to ordinary packed RAM | yes | yes | yes | [t021](../../test/kernel/t021_bindings.y) reads back a two-word buffer through a second typed binding |
| Volatile scalar registers, explicit byte order | yes | yes | yes | t021 writes flags, big-endian status and data; prints `3 52651 42` |
| `std.struct` byte decoding | yes | yes | yes | t021 prints `13398 22068` without a file or libc |
| `Result<void, E>`, `fail`, propagating `try`, inference and local catch | yes | yes | yes | t021 calls `check_port` and `probe`; [t022](../../test/kernel/t022_elf.y) exercises typed loader failures |
| Checked packed ELF64 decoding, page crossing and zero fill | yes | yes | yes | t022 rejects malformed inputs without installing a LOAD, then maps a valid image |
| PCI mapping, queue setup, notification and completion | yes | yes | yes | [virtio](../../os/kernel/virtio.y) and the unchanged [display checks](../../test/os/display) exercise the mapped device |

Both new kernel fixtures end with `kexit(9)` (QEMU status 19) and have
checked-in output and exit files. This establishes the listed operations,
not every function in an imported module. In particular, MMIO on Wasm
and AArch64 is rejected; there is no ordinary-load fallback.

## Boundaries

[mmio.y](../../os/kernel/mmio.y) still maps the BAR. `mmio(CommonCfg, base)`
only validates and binds its virtual base. The 56-byte packed layout keeps
the earlier wire offsets and widths:

| Fields | Byte offsets | Access |
| --- | --- | --- |
| device/driver selector and features | 0, 4, 8, 12 | 32-bit |
| MSI-X and queue count | 16, 18 | 16-bit |
| status, generation | 20, 21 | 8-bit |
| queue selector, size, MSI-X, enable, notification offset | 22, 24, 26, 28, 30 | 16-bit |
| descriptor, driver and device addresses | 32/36, 40/44, 48/52 | low then high, 32-bit each |

t021 asserts the layout via its `sizeof` and `offsetof` output. The driver
keeps the status handshake, 64-entry queues, bank selection, two ordered
writes per address and a separate 16-bit notify register. MMIO itself
adds no CPU or device fence.
The rings, descriptors and input events are RAM. They do not need volatile
bindings. The driver suite also checks optimized IR for two reads and two
writes of the same register at both speed and size settings.

The boot [ELF loader](../../os/kernel/elfload.y) and `execve` in
[kernel.y](../../src/y/kernel/kernel.y) share the packed header and program
table, the two-pass validator/mapper and argument stack construction.
Validate the table by division before multiplying offsets. Check file and
memory ranges by subtraction before adding sizes. Accept static, little-endian
x64 executables with ordered LOADs on disjoint user pages, no interpreter or
dynamic linking, and an entry in file-backed executable bytes. This is the
Y-OS contract, not a general ELF reader. Internal `ImageError` cases become
the original false/zero failure at the loader boundary. Physical pages,
address-space policy and process stacks belong in `kernel`, not in public
`std`. The byte helpers needed here already exist in `std.struct`.

## Baseline and result

At `2374fda` the 86 kernel checks passed, but the obsolete `sndtone` call
sites blocked image construction. With that fixture adapted, the OS built
but only the two build checks passed. For example, immediately after
`echo hello world` the serial log ended in `fault: task 4 cr2=272662536`.
Empty default `y_os_` lifecycle hooks had been treated as pure even though
the OS replaces them at link time. Retaining those effects (and checking
parent/child/reap in [u004](../../test/kernel/u004_fork.expected)) restored
the comparison baseline **before** converting the driver and loader.

| QEMU checks | Corrected baseline | Migrated |
| --- | ---: | ---: |
| kernel | 86/86 | 90/90 |
| OS | 51/51 | 51/51 |

Both successful OS runs match the same [serial fixtures](../../test/os),
including all 3,004 lines of `s602_fork_churn`, the ten display cases and the
non-silent WAV for `s301_pulse_tone`. The slow-host run took 135.2 s for
fork churn versus 44.3 s in the baseline, exceeding the default 90 s wait.
These runs establish compatibility, not a timing comparison.

Nonblank, noncomment lines of all handwritten `*.y` files, including helpers
outside `os/`. Remove both `//` and `/* … */` comments, including doc comments,
before counting. No new shared helper file is omitted.

| Scope | Before | After | Change |
| --- | ---: | ---: | ---: |
| `os/kernel` (29 files) | 7,042 | 6,941 | −101 |
| `os/uland` (42 files) | 5,394 | 5,394 | 0 |
| `src/y/kernel` (4 files) | 2,064 | 2,011 | −53 |
| Total | 14,500 | 14,346 | **−154** |

Use `./ytest os-build "$PWD/ynew" "$PWD/_check/os-size"`. Measure `os.img`
(`--target=kernel os/kernel/boot.y`) and sum the 57 ELF files in `files/`,
using the same [manifest](../../os/manifest.txt) flags throughout. The
padded filesystem image is not an executable size measurement.

| Build | Kernel bytes | User ELF bytes |
| --- | ---: | ---: |
| Original compiler, compatible audio fixture | 209,901 | 1,290,033 |
| Updated language/stdlib, before retaining OS hooks | 209,962 | 1,293,247 |
| Corrected baseline, before driver and loader | 215,157 | 1,293,247 |
| Migrated | 215,943 | 1,293,247 |

The migration itself costs **786 kernel bytes** (+0.37%) and zero aggregate
user bytes. Separating the hook fix matters: it restored 5,195 bytes of
previously dropped code. Comparing assembled listings by symbol shows the
main additions are `image_header` (~1,673 bytes) and `image_map` (~681),
partly offset by the smaller exec path, shared stack logic and removal of
manual masking and offset helpers. Symbol spans in the listings are
diagnostic estimates, not a partition of the final image.
