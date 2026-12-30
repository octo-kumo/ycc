# std.ffi — Call and publish native functions

Use a Y import for another Y module compiled into your program. Use a **C ABI** (the target's rules for passing arguments and returning values) to cross a native library boundary. A DLL or shared object runs in your process with your privileges. Load only trusted code, preferably by absolute path.

## Build a library

Save this as `calc.y`:

```y,check
cabi "calc_add" def add(a: i64, b: i64) -> i64 { a + b }
```

```text
ycc --shared --header=calc.h calc.y -o libcalc.so
ycc --shared --target=win --header=calc.h calc.y -o calc.dll
ycc --shared --arch=aarch64 calc.y -o libcalc-arm64.so
```

The quoted name is public; the Y name is local to the source. Ordinary `def` and `export { ... }` do not publish C symbols. Put each `cabi` declaration in the entry file, with explicit parameter and result types. The optional header declares `int64_t calc_add(int64_t arg0, int64_t arg1);`. A host can look up `calc_add` by name or link against the ELF library.

Without `-o`, `calc.y` produces `libcalc.so` or `calc.dll` in the working directory. Y replaces the file on rebuild rather than truncating a mapped image. Stop users and unload the old library to switch versions. Windows can refuse to replace a DLL that's still loaded.

Y writes the image itself. It doesn't run a C compiler, assembler or system linker. Linux x64 and AArch64 use ELF; Windows x64 uses PE. Each library owns its globals and heap. Its top-level code runs once on the first call, not while the OS loads the file. Keep initialization short and don't call back into a partially initialized library.

For example, a Linux C host can use the generated header directly. Save this as `host.c` beside `calc.h` and `libcalc.so`:

```c
#include "calc.h"
int main(void) { return calc_add(20, 22) != 42; }
```

Only the C host needs a C toolchain. Run `cc host.c -L. -lcalc -Wl,-rpath,'$ORIGIN' -o host` and then `./host`. It exits with status zero.

## Call the new library from Y

Save this as `load.y`. On Linux, run `ycc run load.y -- ./libcalc.so`. On Windows, build the client with `ycc --target=win load.y -o load.exe` and run `load.exe .\calc.dll`. Both print `42`.

```y,check
import std.ffi;
type Add = (i64, i64) -> i64;

def calculate(path: str) -> Result<i64, ffi.Error> {
    let lib = try ffi.open(path)
    defer lib.close()
    let add = ffi.bind<Add>(try lib.symbol("calc_add"))
    add(20, 22)
}

match calculate(argv()[1]) {
    { value: n } => println(n),
    { error: e } => eprintln(e.operation, ": ", e.message)
}
```

## Call a system library

Try the same steps with the C library on Linux. The C declaration is `int abs(int)`: here both integers are 32 bits.

```y,native
import std.ffi;
type Abs = (i32) -> i32;

def run() -> Result<i32, ffi.Error> {
    let lib = try ffi.open("libc.so.6")
    defer lib.close()
    let abs = ffi.bind<Abs>(try lib.symbol("abs"))
    abs(-42)
}

match run() {
    { value: n } => println(n),
    { error: e } => eprintln(e.operation, ": ", e.message)
}
```

```output
42
```

`open`, `symbol` and `close` return a `Result`. Inspect `operation`, `name`, `message` and, on Windows, the OS error `code`. The loader checks that the name exists. **It cannot check your signature.** Copy it from the C declaration, including widths, signedness and return type. A mismatch can corrupt memory. There is no variadic calling convention here.

On Linux, reaching the loader opts the executable into the system dynamic loader and glibc 2.34 or later. Ordinary Y executables stay static. Windows uses the Unicode loader for paths and exact byte names for symbols. Native interop is unavailable under `--no-raw` or `--ob`. Use the default GC for calls, callbacks and allocating exports. `--gc=never` can build a library of allocation-free scalar functions.

## Choose the boundary

- Use `i8` through `i64`, `u8` through `u64`, `byte` (uint8), `long` (always int64, **not** Windows C long), `bool`, `f32` (C float) and `float` (C double). Use `void` only as a result.
- For an ordinary C struct **by value**, use a Y `packed` record in declaration order. For example, `packed { tag: byte, value: float }` corresponds to a C struct containing a uint8 and a double. Y copies the fields and supplies the target's natural padding. Do **not** pack the C side. Nested records and fixed-size scalar arrays are supported. Bit fields, unions, endian conversions and managed fields aren't.
- For bytes, agree on a pointer, a length and who owns the storage. For instance, a fill function taking `(*byte, long)` can write to `&buf[0]` for `len(buf)` bytes of a nonempty array. Do not resize, free or retain a borrowed buffer across the call. A pointer passes an address, **not** a layout conversion. Never pass a Y string, collection or closure as if it were a C value.
- To keep a Y value across calls, return a nonzero integer from a private `new ffi.Handles<T>()` table. Use `table.get(id)` to check it and expose a matching operation that calls `table.remove(id)`. Handles are local to the table, not pointers.

## Call back into Y

`try ffi.callback<F>(fn)` roots the closure and returns a ticket. Pass `ticket.address()` as a native function pointer, not the Y closure itself. Each ABI signature has 32 live slots. Registration fails when all are taken. Keep the ticket until C has unregistered the callback and all callers have returned, then use `try ticket.close()`. A saved C pointer is invalid after that; a slot can be reused.

Here Linux `qsort` borrows the array and calls a comparator that captures `descending`. It keeps neither pointer after returning, so the ticket can be closed immediately.

```y,native
import std.ffi;
type Compare = (*byte, *byte) -> i32;
type Sort = (*byte, u64, u64, *byte) -> void;

def sort_bytes(data: [byte], descending: bool) -> Result<void, ffi.Error> {
    if len(data) < 2 { return; }
    let lib = try ffi.open("libc.so.6")
    defer lib.close()
    let sort = ffi.bind<Sort>(try lib.symbol("qsort"))
    let cmp = try ffi.callback<Compare>((a: *byte, b: *byte) => {
        let diff = *a as long - *b as long;
        (descending ? -diff : diff) as i32
    })
    sort(&data[0], len(data) as u64, 1, cmp.address())
    try cmp.close()
}

let data: [byte] = [3, 8, 1, 9]
match sort_bytes(data, true) {
    { error: e } => eprintln(e.message),
    _ => println(data[0], ",", data[1], ",", data[2], ",", data[3])
}
```

```output
9,8,3,1
```

Calls from different native threads serialize within each Y image. A call out to C releases that protection, so a callback can run before the call returns. Finish updating shared data **before** calling out. Do not combine this mode with Y `spawn` or `fork`. Report errors through status codes or output buffers. Do not unwind through a native boundary or call `exit` from a library. A fatal Y trap can terminate the host.

`lib.close()` fails while a bound call is active. Stop and join any independent native workers first. Closing invalidates all aliases and bound functions from that opening; calling one traps. Keep any library providing a stored pointer loaded until its last use. The host must likewise stop using a Y library before unloading it.
