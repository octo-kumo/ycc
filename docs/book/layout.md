# Layout and Pointers

Use normal records for application data. Use [std.struct](std-struct.md) when decoding bytes that may be incomplete. A packed record is for the different situation where an exact physical layout is itself the contract.

## Count bytes

```y,runnable
type Header = packed { tag: u8, size: u32be }
println(sizeof(Header))
println(offsetof(Header, size))
```

```output
5
1
```

The record occupies five bytes. The size field begins at byte one, immediately after the tag. There is no padding for alignment. `be` describes big-endian storage, not a new arithmetic operation. Read and write the field as a number.

## Allow for alignment in a value record

```y,runnable
type Sample = value { valid: bool, level: f32, time: long }
println(offsetof(Sample, level), " ", offsetof(Sample, time))
println(sizeof(Sample))
```

```output
4 8
16
```

[Value records](05-records-and-maps.md) preserve declaration order but align each scalar to its width. Three padding bytes separate `valid` from `level`. Nested values start on eight-byte boundaries and each value's size rounds up to a multiple of eight. You cannot insert explicit padding or take the address of a value record. Use `packed` for a prescribed byte layout, not for copy semantics.

## Bind a register block

A native x64 program can bind a mapped address without copying, reading or initializing the block. This example uses aligned **ordinary RAM** as a stand-in, not a real device.

```y,native
type Port = packed { ready: u16, _: u16, data: u32 }
let storage: [long; 1] = [0; 1]
let port: MMIO[Port] = mmio(Port, ptr_addr(storage.ptr))
port.data = 42
println(port.data, " ", offsetof(Port, data))
```

```output
42 4
```

`mmio(Port, base)` accepts a fixed address or an already mapped virtual base. It does not map pages or keep storage alive. Every field must be a naturally aligned 8-, 16-, 32- or 64-bit integer. Offsets and constant bases are checked statically. Invalid dynamic bases (null, misaligned or wrapping) trap. The compiler cannot verify the mapping itself.

Each scalar read or write makes one volatile access of its declared width, in order. Endian conversion happens in registers. There is no implicit whole-block copy, bit-field access or read-modify-write. Volatile is neither atomic nor a device fence. Use ordinary packed pointers for RAM, and explicit synchronization where the device requires it. `--no-raw`, Web and AArch64 reject MMIO. Editor hover computes size, byte offset, width, byte order, any bit range and a known fixed base without touching the address.

## Split a byte into fields

```y,runnable
type Flags = bits u8 { ready, mode: 3, _: 4 }
type Header = packed { flags: Flags }
let h: Header = { flags: { ready: true, mode: 5 } }
println(h.flags.mode)
```

```output
5
```

Start at the low bit, as in [Flags and Bit Operations](bitwise.md). The Boolean `ready` consumes one bit. `mode` consumes the next three, so its unsigned range is 0 to 7. The underscore reserves four bits. A layout describes storage; it does not validate a protocol version, check a length or make external memory safe to access.

## Take an address

The following local examples need raw access. Run them without `--no-raw`.

```y,native
let n = 7
let p: *long = &n
println(*p)
```

```output
7
```

`&n` gives the address of the existing variable. In a type, `*long` means “pointer to a long”. In a value expression, `*p` reads what that pointer addresses. A pointer is not an owner. The address of a local must not outlive that local.

## Write through a pointer

```y,native
let n = 7
let p = &n;
*p = 8
println(n)
```

```output
8
```

This changes `n` itself. In ordinary Y, write `n = 8`. Pointers are useful at boundaries that require addresses, not as a substitute for an ordinary assignment.

## Step by an element

```y,native
let xs = [10, 20, 30]
let p = &xs[0]
let second = p + 1
println(*second)
```

```output
20
```

The stride is the size of one element, not one byte. The code is justified only because there is a second element and the array has not moved. Never retain a pointer across growth or a region exit. Unlike array indexing, raw access cannot enforce the array's bounds.

`ptr_addr` and `ptr_from` cross the boundary between typed pointers and numeric addresses. A round trip does not keep storage alive or prove alignment. Avoid storing managed references in packed external memory. Prefer named runtime operations and library wrappers over direct system calls.

## Choose build restrictions

```sh
ycc check --no-raw app.y
ycc --harden app.y -o app
ycc --harden=strict app.y -o strict-app
```

`--no-raw` rejects direct raw pointer access, syscalls, native declarations and meta in project code. `--harden` requests the standard hosted Linux or Windows profile. Strict adds checks including signed overflow and the no-raw restriction. A calculation that expects wrapping can behave differently.

Profiles can be adjusted with a comma-separated specification, for example `--harden=standard,canary=all`. CLI settings replace manifest defaults. Packed standard-library arithmetic still uses its compiled behavior; `--std=source` rebuilds from matching sources. Web and kernel targets do not use these hosted profiles. See `docs/TARGETS.md` for the target-specific feature table.
