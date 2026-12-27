# Runtime and Startup

The application, the Y compiler and the C seed are three different programs. They do not all use the same runtime. This distinction matters when a supposed compiler bug appears only after launching the emitted binary.

## Start at the entry point

In `trace.s` from the [backend chapter](compiler-backend.md), search for `_start:`. Startup records the initial stack boundary, establishes the program frame, initializes required state and runs the top-level code. The print helper formats a number, then passes bytes to the target's write primitive. Finally the entry body exits the process.

Follow the call from `y_print_long` towards `y_os_write`. The former knows about printing a Y value; the latter knows about the host. The compiler can replace one side of that boundary for another target without making every formatting routine understand system calls.

## Separate the runtime layers

- `src/y/rt` contains the prelude, string operations, runtime helpers and memory diagnostics. Builtins do not all correspond to one ordinary library declaration.
- `src/y/arch` supplies assembly blocks for allocation, regions, ownership, threads, math and target-specific services. The linker selects needed blocks.
- `src/y/std` implements public modules on those services. A file reader returns a typed error instead of exposing every host's file API.
- `src/c` is for the generated bootstrap compiler. A native Y executable is not compiled by translating the user's application into this boxed C representation.

Names starting with `y_` are reserved for runtime labels. Do not use them for application functions.

## Follow a named host operation

Open `src/y/std/fs.y` and find the `File.read_into` method. The range check belongs to the Y code. The transfer eventually reaches `os_call("y_os_read", ...)`. That spelling is a request for a **named runtime operation**. Its implementation belongs to the selected target.

This distinction lets one packed file module serve several targets. A raw `syscall` uses a platform-specific number and calling convention instead. The same number need not even describe the same operation on two Linux architectures. Keep the platform choice in the target implementation, not in the application or a shared standard module.

Other raw operations exist for the runtime itself. For example, `jmp_at` transfers control to an entry address, not to an ordinary Y function that returns a typed value. These are not substitutes for [calling a function](06-functions-and-closures.md) or [starting a process](std-process.md).

## Trace an allocation

An allocation needs both a size and information about whether its contents could contain pointers. In `arch/prelude.s` the common path advances a cursor in the current allocation block. When there is insufficient room, the slow path has to decide where the next block comes from. A region, the ordinary heap and a collector-enabled heap have different answers.

The current native allocator groups sizes in 16-byte classes. A block has an eight-byte header carrying the size and flags for allocated, marked and pointer-free storage. A chunk is normally a four-megabyte mapping or a dedicated large allocation. A zero header distinguishes unused space at the tail.

These are implementation facts, not a layout contract for user code. For example, the number of bytes in a string is not the allocation size of the object that owns those bytes.

## Follow one collection

The native collector is conservative, nonmoving mark-and-sweep. It is not the Boehm collector used to build `cycc`.

1. Preserve live register contents before scanning. A pointer that exists only in a register must still keep its object alive.
2. Start from roots such as stack words and writable global storage. A candidate can point into the middle of an object. A chunk bitmap identifies block starts so the collector can find the owner.
3. Mark reachable blocks and inspect their contents unless the pointer-free bit says scanning is unnecessary.
4. Reclaim unmarked storage for reuse. Adjacent free runs can be combined; a suitable run can later be split.

Conservative recognition can keep an object because an unrelated word resembles its address. Nothing is relocated. A process's resident memory need not fall after collection; the allocator can reuse a mapping.

## Inspect the heap locally

This diagnostic uses an **internal** module on a native checkout. Do not make a public application interface depend on the heap's current layout.

```y,native
import memstat;
println(memstat.report())
```

Look for the distinction between bytes handed out, mapped capacity and live data reported by the last cycle. A zero live count before the first collection does not imply the program has no objects. A heap census walks allocator structures; inspect it from a single thread between allocations.

## Read the counters separately

```y,native
import memstat;
let spent = memstat.since_gc()
let threshold = memstat.gc_trigger()
println("bytes since collection: ", spent)
println("trigger in bytes: ", threshold)
```

Read both values before printing anything. Formatting those numbers can itself allocate. `since_gc` measures allocation activity, not the size of the surviving graph. `gc_trigger` gives the current threshold calculation. Reading a threshold does not turn the collector on. Try the same file with `--gc=always` and `--gc=never`. A small example need not trigger a cycle in either build.

## Compare the allocator with the process

```y,native
import memstat;
let chunks = memstat.chunk_count()
let resident = memstat.rss_kb()
println("heap chunks: ", chunks)
if resident >= 0 { println("resident KiB: ", resident) }
```

A count of arena chunks is not a byte count. `mapped()` measures mapped bytes and `used()` counts bytes handed out. `rss_kb()` asks about the process, including memory outside the Y heap, and can return `-1` if unavailable. Do not add those numbers together. To study the distribution of blocks, `census()` returns counters indexed by names such as `memstat.C_LIVE_BYTES`. See the memory statistics section in the Language Reference for the full layout.

## Enter and leave a region

In `arch/regions.s`, nested regions are marks on a stack of arena chunks. Entering saves the previous allocation state. Allocations in callees use that same region. Leaving restores the saved position, clears consumed space and recycles or releases extra chunks. Reclaiming a whole turn avoids tracing each individual object.

The compiler must run defers **before** it releases the storage they read. A `return`, failed `try` or jump out of a loop can leave several nested scopes. Cleanup follows the scopes actually exited, not merely the last line of the function.

```y,runnable
def preview() -> void {
    region {
        let text = "temporary".upper()
        defer println(text)
        return;
    }
}
preview()
```

```output
TEMPORARY
```

The print must see `TEMPORARY`. If expected output disappears only after an early return, inspect both the cleanup edges in emission and the lifetime decisions for the local value.

## Switch to multiple threads

The first native spawn changes allocation state. On Linux x86-64, `arch/threads.s` moves the main thread's cursor, end and usage counters into thread-local state. Other workers need their own allocation cursors. Shared allocator structures must still be coordinated.

The explicit arena path is single-threaded. Do not spawn inside an explicit region or hand a worker a pointer to scratch storage. An automatically selected region has a different fallback policy from a programmer-requested region. In automatic mode threaded work brings in the collector.

## Cross a target boundary

Linux and Windows expose the same higher-level file and stream contracts over different host operations. Windows runtime blocks include `wsys.s`, `wnet.s` and `wthreads.s`. A PE cross-build exercises emission and linking; it does not check OS interactions on a Windows machine.

The kernel path cannot assume a host process. The Multiboot entry starts in 32-bit mode, establishes paging and transfers into long mode. Serial output replaces the desktop writer. `src/y/kernel/kernel.y`, `kmem.y`, `yfs.y` and `fd.y` support kernel services, memory, filesystem and descriptor handling. They are not general-purpose hosted standard-library modules.

To follow a target-specific failure, start at the smallest missing service. Check whether it reached the expected runtime block before investigating the public module. `docs/TARGETS.md` lists capabilities and target descriptors; the Language Reference's Y-OS section explains the system above the kernel.
