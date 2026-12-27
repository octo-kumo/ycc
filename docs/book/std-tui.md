# std.tui — Paint a terminal

A terminal surface is a grid of cells, not pixels. Coordinates are **row first, then column**. Start with layout and captured output before changing the terminal mode.

## Measure display width

```y,runnable
import std.tui;
let word = "A\xe7\x95\x8c"
println(word.length)
println(tui.cell_width(word))
```

```output
4
3
```

The text uses four UTF-8 bytes. The ASCII letter occupies one cell and the wide character two, so the display width is three. Neither a byte count nor a code-point count is a reliable column count.

## Fit a label

```y,runnable
import std.tui;
println(tui.clip_right("report.txt", 6))
println(tui.clip_left("report.txt", 4))
```

```output
report
.txt
```

Clipping on the right keeps the prefix `report`. Clipping on the left keeps the suffix `.txt`. Use these helpers instead of a byte slice which might split encoded text.

## Draw without a terminal

```y,runnable
import std.tui;
import std.color;
let screen = tui.new(3, 12)
let paper = color.rgb(0, 0, 0)
tui.clear(screen, paper)
tui.text(screen, 1, 2, "ready", color.rgb(255, 255, 255), paper)
println("ready" in tui.grid_text(screen))
```

```output
true
```

Painting changes cells in memory. The test inspects the grid without emitting terminal commands. In a real terminal, `flush_diff` emits the changes. Capture mode also copies emitted bytes into a test buffer; it does not silence the terminal. Reuse the surface across frames so a differential flush can avoid rewriting unchanged cells. The implementation limits surfaces to 128 rows and 256 columns.

## Check the edge of a surface

```y,runnable
import std.tui;
let screen = tui.new(2, 4)
let ink = tui.grey(240)
let paper = tui.grey(0)
println(tui.put(screen, 1, 3, 'X', ink, paper))
println(tui.put(screen, 1, 4, 'Y', ink, paper))
println(tui.get(screen, 1, 3) == 'X')
```

```output
1
0
true
```

The last column is number 3, not 4. An off-screen write is ignored rather than moved to the nearest visible cell. A read outside the surface gives -1. A wide glyph also needs room for a following cell. Use `text` when writing a string instead of placing each of its bytes in a cell.

## Draw a border

After the row and column, pass height then width.

```y,runnable
import std.tui;
let screen = tui.new(3, 7)
let ink = tui.grey(255)
let paper = tui.grey(0)
tui.fill(screen, '.', ink, paper)
tui.rect(screen, 0, 0, 3, 7, '#', ink, paper)
print(tui.grid_text(screen))
```

```output
#######
#.....#
#######
```

Use `hline` or `vline` for one edge, `fill_rect` for a solid rectangle and `blit` to copy a region between surfaces. `grid_text` is useful for ASCII grids like this one. For Unicode or color tests inspect code points and cells, not that byte-oriented text dump.

## Map a value to a shade

```y,runnable
import std.tui;
let shades = ""
for value in 0..10 {
    shades += chr(tui.shade_ascii(value, 10))
}
println(shades)
```

```output
 .:-=+*#%@
```

Read the result from left to right. Increasing the value selects successively denser symbols from a fixed ramp. `shade_blocks` and `shade_braille` return Unicode code points, so use `utf8.chr` rather than the single-byte `chr` to construct strings from those.

## Count positions in a ramp

```y,runnable
import std.tui;
let levels = tui.shade_len(0)
for n in [0, 5, 10] {
    println(tui.ramp_index(n, 10, levels))
}
```

```output
0
5
9
```

Mode 0 selects the ten ASCII levels. Ten levels have indices 0 through 9, so an input at the upper limit selects **9**, not 10. Mode 1 is the block ramp. Mode 2 corresponds to `shade_half`, with a space, two half blocks and a full block. Mode 3 selects the Braille ramp.

## Put eight samples in one cell

```y,runnable
import std.tui;
let samples = [1, 0, 0, 0, 0, 0, 0, 0]
let symbol = tui.braille(samples, 1)
println(symbol == 0x2801)
```

```output
true
```

Read the input as four rows of two samples, starting at the top left. A sample at or above the threshold sets a dot. Here only the first dot is set. Use `braille_put` for the combined operation of choosing the symbol and placing it in a surface.

## Write the samples directly into a cell

```y,runnable
import std.tui;
let s = tui.new(1, 1)
let samples = [2, 0, 0, 0, 0, 0, 0, 0]
tui.braille_put(s, 0, 0, samples, 1, tui.grey(200), tui.grey(0))
println(tui.get(s, 0, 0) == tui.braille_cp(1))
```

```output
true
```

`braille_put` chooses the symbol and writes it to the specified cell. Raise the threshold to three. The top-left sample is no longer sufficient, so the test becomes false. Inspecting the code point makes this test independent of the terminal font.

## Construct a whole-cell symbol

```y,runnable
import std.tui;
let mask = tui.braille_mask(8)
println(mask)
println(tui.braille_cp(mask) == 0x28ff)
```

```output
255
true
```

This time the input is a **count** of dots to fill, not a set of samples. Eight dots fill all eight bits. `braille_cp` turns the mask into a Unicode code point. Use `braille_dot(x, y)` to select an individual bit when you know the coordinates.

## Restore the terminal on return

Run in a real interactive terminal, not a pipe or the browser sandbox. Press a key or wait for the timeout.

```y,check
import std.tui;
def visit() -> void {
    if !tui.is_tty(0) { return; }
    if !tui.raw_mode() { return; }
    defer tui.restore()
    tui.enter_screen()
    defer tui.leave_screen()
    let key = tui.read_key_timeout(1000)
    if key == tui.KEY_NONE { return; }
}
visit()
```

Only register a restore after successfully entering raw mode. The alternate screen is left before the original input mode is restored. A normal return runs both actions. Do not call `exit` inside the scope that owns the terminal.

## Build a loop

Start with `tui.size()`, clamp to the supported dimensions and allocate a surface. Draw the current state, flush changes, then wait for input. Treat `KEY_NONE` as a timeout, not a printable byte. Check for size changes before painting again. A bounded wait lets status information refresh without busy polling.

## Schedule frames

```y,runnable
import std.tui;
let pacer = tui.pacer(25)
println(pacer.period_us())
```

```output
40000
```

A target rate of 25 frames per second leaves 40000 microseconds per frame. `start` resets the schedule. A call to `next` waits for one frame and returns a nonnegative time slept, or a negative lag if you should drop the frame. Inspect `frames` and `dropped` separately. A pacer sets a **target**. An `fps_meter` instead measures actual work: call `tick` after each completed frame, then read `x100` for the recent rate in hundredths of a frame per second.

## Count completed frames

```y,runnable
import std.tui;
let rate = tui.fps_meter()
rate.tick()
rate.tick()
println(rate.frames())
```

```output
2
```

The counter is now 2. The recent rate may still read zero: a measurement window must close first. `avg_x100()` uses the elapsed interval since the meter was made. `line()` formats both rates and the count for a status line. On a pacer, `lag_us()` reports the last scheduling offset rather than a rate. A negative value means the clock was past the target.

## Choose a level of terminal output

- For an application, retain a `Surface`. Use `resize` when the dimensions change; it updates the same surface and invalidates the comparison with the previous screen. Repaint before flushing. `flush` sends the whole surface, while `flush_diff` compares cells.
- For tests, `grid_digest` inspects the logical surface. `capture_on`, `capture_reset`, `capture_str` and `capture_off` concern the bytes **emitted** to the terminal, including cursor and color commands.
- For a small number of direct commands, use the screen, cursor and color helpers. The lower-level `put_`, `esc_` and `sgr_` functions build terminal output. Avoid mixing direct writes with a surface's cached view of the screen without repainting it.

Continue with [Inspect terminal output](tui-output.md) to test cells, changed rows and the actual byte stream without taking over a terminal. Then [move a marker with the keyboard](tui-keys.md).

## Trace a real key

Read [the editor loop](../../examples/editor/editor.y) alongside [the key bindings](../../examples/editor/modes.y). Find a key code, then follow the change it triggers. To study output without the keyboard, compare the surface and capture checks in [the ray tracer](../../examples/raytracer/check.y).
