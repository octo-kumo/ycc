# Concurrency & Low-Level Control

Y includes lightweight threading primitives alongside low-level memory layout tools for systems programming.

## Threads with `spawn` and `join`

`spawn { ... }` starts work on a background thread and returns a handle; `join` waits for its result:

```y,runnable
let worker = spawn {
    let s = 0;
    for i in 1..101 { s += i; };
    s
};
println("sum 1..100 =", join worker);
```

## Packed records and bitfields

When talking to hardware, file formats, or network protocols, `packed` records lay out fields byte-for-byte with no padding, and `bits` describes bitfields:

```y
type Flags = bits u8 { ready, error, mode: 3, _: 2 };
type Header = packed { magic: u32be, length: u16, flags: Flags };
```

## Hardening and `--no-raw`

For hosted Linux and Windows binaries, `--harden` enables standard binary mitigations (NX, PIE, RELRO, stack canary, branch protection), and `--harden=strict` adds overflow traps and `--no-raw` (which rejects raw pointers, syscalls, native declarations, and compile-time meta blocks).
