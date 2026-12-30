# Choosing a Target

A target selects an executable format, calling conventions and a set of services. Successful cross-compilation proves that an image was built. Only running it on a suitable host tests the services it uses.

## Identify the build

Save this as `where.y`. It asks about the program being built, not necessarily the computer running the compiler.

```y,runnable
println(target.os)
println(target.arch)
```

Compile it for a second target before interpreting the values. Keep ordinary calculations independent of these names. The distinction between a target and an OS matters when you choose a file for the compiler to read.

| Build options | `target.os` | `target.arch` |
|---|---|---|
| `--target=linux --arch=x64` | `linux` | `x64` |
| `--target=linux --arch=aarch64` | `linux` | `aarch64` |
| `--target=win` | `windows` | `x64` |
| `--target=macos` | `macos` | `aarch64` |
| `--target=web` | `web` | `wasm32` |

For a native library rather than a program, add `--shared` to either Linux
target or to Windows. See [std.ffi](std-ffi.md) for C exports, generated
headers and calling functions loaded at run time.

## Produce a Linux binary

```sh
ycc --target=linux --arch=x64 where.y -o where-x64
ycc --target=linux --arch=aarch64 where.y -o where-arm
file where-x64 where-arm
```

Both outputs are ELF executables. They contain instructions for different processors. Run the matching one on the host or use a suitable emulator for the other. Native programs do not invoke a C compiler or a system assembler on the user's behalf.

## Produce a Windows binary

```sh
ycc --target=win where.y -o where.exe
```

This writes a 64-bit x86 Windows PE executable. Copy it to Windows and run `.\where.exe` from PowerShell. A Linux build can check the file format but not console behavior, GUI events, sockets or process creation on Windows. Test those on the real target.

## Produce an Apple Silicon application

```sh
ycc --target=macos where.y -o Where
# On a Mac with the Apple Command Line Tools:
make -C Where -f ui_macos.mk
Where/app
```

Copy the entire `Where` directory to the Mac before the `make` step. It contains the program's AArch64 assembly and a native host for macOS 12 or later. Use this target for single-threaded [window applications](std-ui.md) and basic file or console work. It does not support threads, launching processes, sockets or audio. A target-specific implementation goes in `display.macos.y`.

## Produce a web page

```sh
ycc --target=web -o site where.y
python3 -m http.server --bind 127.0.0.1 --directory site 8000
```

Open `http://127.0.0.1:8000/`. The site supplies the JavaScript host and a WebAssembly module. Serve the directory rather than opening a local file and expecting the browser to fetch neighboring assets. Stop the server when finished. For a worked example with arguments and a bundled file, see [Run a Program in a Page](web-pages.md).

## Choose a different body for one target

Suppose one operation depends on where the program will run. Start in a fresh directory with an ordinary module, `display.y`:

```y,project file="display.y"
def kind() -> str { "ordinary" }
```

Save the caller as `main.y` in the same directory.

```y,project file="main.y"
import display;
println(display.kind())
```

```output
ordinary
```

Run `ycc run main.y` on Linux. Now add one **sibling**, `display.web.y`:

```y,project file="display.web.y"
def kind() -> str { "page" }
```

This is a target overlay. The header matches the original function. Only the body changes. Look at what the compiler sees before it generates any machine code:

```sh
ycc --target=linux --emit=source display.y
ycc --target=web --emit=source display.y
```

The first definition still returns `"ordinary"`. The second returns `"page"`. Both callers import `display`, not `display.web`. To run the second variant, use `main.y` instead of `where.y` in the web build below.

## Check the file suffix

A Windows overlay is `display.win.y`, **not** `display.windows.y`. The filename uses the target spelling, even though its OS string is `windows`.

```y,project file="display.win.y"
def kind() -> str { "window" }
```

Save this beside the others. On a Linux build host, inspect the Windows variant with `ycc --target=win --emit=source display.y`. You should see the new body without having to start a Windows process. Both Linux architectures select `display.linux.y` if present. For a difference that depends on instruction set rather than OS, check `target.arch`.

The compiler compares the declaration headers, including parameter names and defaults. Try changing just the overlay's parameter list. Rebuild for that target, read the two locations in the diagnostic, then restore the matching header.

## Deliver a single file

```sh
ycc --target=web --web=single=true --web=title=Where where.y -o where.html
```

Each `--web=KEY=VALUE` supplies one setting. A project build with `ycc build --target=web` writes under `build/web`, with a site per binary and launchers in `bin`. Use `--emit=wasm` to request only the module or `--emit=wat` to inspect its text. A bare module still needs the Y host interface.

## Plan for browser services

A browser file is not an arbitrary file on the visitor's computer. Pack initial assets into the site; use the host's virtual filesystem for reads and the configured persistent area for user changes. In a page use [std.web](std-web.md) for URL parameters and requests, not a desktop socket listener.

Browser threads share a cooperative host scheduler. Graphics use a canvas and sound needs the host's audio facilities. Test real interaction as well as the record of pixels or samples produced by a headless test.

## Build a freestanding image

Save this as `boot.y`. Use the kernel target for this example, not `ycc run`.

```y,kernel
import kernel;
kernel.init()
println("booted")
kernel.halt()
```

```sh
ycc --target=kernel boot.y -o boot.elf
qemu-system-x86_64 -kernel boot.elf -serial stdio -display none
```

This is a Multiboot payload, not a Linux command. The kernel module supplies the heap and startup services. `init` sets up memory and the serial port. The usual print call now writes to that port. You should see `booted`, then the guest halts. Stop QEMU on the host when finished. There is no shell or ordinary Linux process environment in this image. The [runtime chapter](compiler-runtime.md) explains startup.

## Explore Y-OS

The repository builds a larger system with `make os`. It builds the image and filesystem under `os/build`. `make run-os` boots the serial version; `make run-os-gui` adds the display and input devices. These require the project checkout and QEMU.

Keep the layers separate when investigating an issue. `os/kernel` contains system code, `os/uland` the shell and programs, and `os/tools/mkfs.y` builds the filesystem on the host. The kernel-only units in `src/y/kernel` are not application modules. The Y-OS chapter in the Language Reference covers the filesystem, supported Linux ABI and limits.
