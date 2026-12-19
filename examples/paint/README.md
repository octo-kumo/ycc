# paint — a desktop paint program in Y

A desktop paint app built with `std.gui`, `std.draw` and `std.img`:

- `gui.open` opens a native window (X11 or Win32).
- The canvas is a 960x600 RGBA `img.Image`. Tools draw on the image, and
  `canvas.save(path)` writes it as a PNG. Strokes and drag previews update
  only the affected part of the window.
- Eighteen palette colours and six tools: brush, line, rectangle, oval,
  paint bucket (flood fill), and eraser.
- Toolbar buttons and colour swatches are hit-tested by the normal event loop.
- The **Demo** button (or `d`) paints a complex scene with sky gradient, sun
  and rays, clouds, hills, grass, picket fence, garden path, house with roof,
  chimney, smoke, door and window boxes, tree, and flowers.

## Build

```console
$ ./ycc build --no-raw examples/paint
$ examples/paint/build/paint --help
```

## Run

```console
$ examples/paint/build/paint                 # interactive window
$ examples/paint/build/paint --out /tmp/my-paint.png
```

Controls:

- Drag with the left mouse button to use the selected tool.
- Click a toolbar button to select Brush, Line, Rect, Oval, Fill, Erase, or to
  run Demo, Save, Clear.
- Click a colour swatch to pick the drawing colour.
- Keys: `b l r o f x` pick tools, `1`–`6` pick tools, `[`/`]` change brush
  radius, `d` paints the demo scene, `c` clears, `s` saves PNG, `q` quits.
- `Ctrl+S` saves the PNG to the `--out` path (`paint.png` by default).

## Verification

`--check` runs without a display. It compares the client area with the canvas,
including during drag previews. Mouse and key events pass through the normal
event loop to exercise all six tools, the palette, brush size, Save, Clear
and Demo. Both PNGs are decoded and checked against SHA-256 digests of the
original 960x600 RGBA pixels, not the compressed files.

```console
$ ./ycc build --no-raw examples/paint && examples/paint/build/paint --check --out examples/paint/build/paint-check.png
```

It exits 0 on success and writes `paint-check.png` and `paint-check-tools.png`
under `examples/paint/build/` (both ignored by Git). Without `--out` they are
written to the current directory.

Other modes:

```console
$ examples/paint/build/paint --demo /tmp/paint-demo.png
$ examples/paint/build/paint --verify /tmp/paint-demo.png
$ examples/paint/build/paint --out /tmp/paint.png   # interactive
```

`--verify` requires the exact demo pixels. To check that full and partial
updates also reach the screen, use the following command on a desktop with
the window unobscured. It fails if no display is available. The input replay
still runs headlessly so its coordinates are deterministic.

```console
$ examples/paint/build/paint --check-live --out examples/paint/build/paint-check.png
```

`--no-raw` checks application pointer use, not object lifetimes. The package
normally uses `gc = "auto"`; request a separate checked-lifetime build with
`./ycc build --gc=never --no-raw examples/paint`.
The lifetime checker cannot yet prove reclamation for the call to `main`
in Paint or Life (`examples/life/life.y`). In `examples/generic_queue.y`
it also rejects `heap_push`, `next` and allocating expressions. The
headless and live checks use automatic collection, not a lifetime proof.
