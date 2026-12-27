# std.tui — Inspect Terminal Output

There are three different things to test in a terminal program. Is the **logical grid** correct? Was the right part of it **repainted**? Are the **bytes** sent to the terminal correct? Start with the cheapest test that answers your question. Review [surfaces](std-tui.md) first.

## Move a patch of cells

```y,runnable
import std.tui;
let page = tui.new(3, 5)
let mark = tui.new(1, 2)
let ink = tui.grey(200)
let paper = tui.grey(0)
tui.fill(page, '.', ink, paper)
tui.fill(mark, '#', ink, paper)
let n = tui.blit(page, mark, 0, 0, 1, 2, 1, 2)
println(n)
print(tui.grid_text(page))
```

```output
2
.....
..##.
.....
```

Read the arguments in pairs. Copy from row 0, column 0 of `mark` to row 1, column 2 of `page`. The last pair says one row high and two columns wide. The result counts the copied cells. Move the destination to column 4 and predict the count before running.

## Cross two lines

```y,runnable
import std.tui;
let s = tui.new(3, 7)
let ink = tui.grey(230)
let paper = tui.grey(10)
tui.fill(s, '.', ink, paper)
tui.hline(s, 1, 1, 5, '-', ink, paper)
tui.vline(s, 0, 3, 3, '|', ink, paper)
print(tui.grid_text(s))
```

```output
...|...
.--|--.
...|...
```

The horizontal stroke occupies five columns in row 1. The vertical stroke occupies three rows in column 3. The two strokes share one cell. Swap the last two drawing calls: **only that cell** changes.

## Clip a solid block

```y,runnable
import std.tui;
let s = tui.new(3, 7)
let ink = tui.grey(230)
let paper = tui.grey(10)
tui.fill(s, '.', ink, paper)
tui.fill_rect(s, 1, 4, 3, 4, '#', ink, paper)
print(tui.grid_text(s))
```

```output
.......
....###
....###
```

The requested rectangle is three rows high and four columns wide. Only two rows and three columns fit. `fill_rect` does not report an area. To check clipping, inspect the resulting grid, not the return value.

## Address a cell by its flat index

```y,runnable
import std.tui;
let s = tui.new(2, 5)
let offset = 1 * tui.cols(s) + 3
tui.put_at(s, offset, 'X', tui.grey(255), tui.grey(0))
println(tui.get(s, 1, 3) == 'X')
```

```output
true
```

Within a row of five cells, moving down one row adds five to the index. Choose `put` when you already have row and column. The flat form is useful in an existing linear scan. `key_at` returns a packed color key, not the character.

## Notice a color change

```y,runnable
import std.tui;
let s = tui.new(1, 1)
let ink = tui.grey(230)
tui.put(s, 0, 0, 'X', ink, tui.grey(20))
let before = tui.grid_digest(s)
let style = tui.key_at(s, 0, 0)
tui.put(s, 0, 0, 'X', ink, tui.grey(80))
println(tui.grid_digest(s) == before)
println(tui.key_at(s, 0, 0) == style)
```

```output
true
false
```

The glyph and foreground stayed the same. The current `grid_digest` incorporates those two things but **not the background**. The explicit background is part of `key_at`, so that comparison catches the change. A digest is convenient for a broad check, not proof that two screens look identical.

## Account for a wide glyph

```y,runnable
import std.tui;
let s = tui.new(1, 4)
tui.text(s, 0, 0, "\xe7\x95\x8c!", tui.grey(240), tui.grey(0))
println(tui.get(s, 0, 0))
println(tui.get(s, 0, 2) == '!')
```

```output
30028
true
```

The first character takes three UTF-8 bytes but two terminal cells. The exclamation mark begins at column 2, not 1 or 3. `text` marks the second cell as covered. Use `put_skip` if drawing such a pair yourself. `width_of` answers a cell-width question about one code point. `utf8_len` and `utf8_byte` answer encoding questions.

## Examine the previous frame

```y,runnable
import std.tui;
let s = tui.new(1, 1)
let ink = tui.grey(240)
let paper = tui.grey(0)
tui.put(s, 0, 0, 'A', ink, paper)
tui.cell_commit(s, 0)
println(tui.cell_same(s, 0))
tui.put(s, 0, 0, 'B', ink, paper)
println(tui.cell_same(s, 0))
```

```output
true
false
```

A surface remembers the cells it believes the terminal has already received. This example manually marks the first cell committed to illustrate the comparison. It has not sent a single byte. Do **not** commit a changed cell before calling `flush_diff` in an application: that would hide the change from the renderer.

## Measure a repaint

This local Linux test opens the null device for output. The renderer still constructs the frame, but no control characters reach the display.

```y,native
import std.tui;
import std.fs;
def measure() -> void {
    let { value: sink } = fs.open("/dev/null", "w") else {
        eprintln("no output sink")
        return
    }
    defer sink.close()
    let previous = tui.fd()
    tui.set_fd(sink.fd)
    defer tui.set_fd(previous)

    let s = tui.new(3, 5)
    let ink = tui.grey(240)
    let paper = tui.grey(0)
    tui.fill(s, '.', ink, paper)
    tui.flush(s)
    println(tui.flush_diff(s))
    tui.put(s, 1, 2, 'X', ink, paper)
    println(tui.flush_diff(s) > 0)
    println(tui.row_count())
}
measure()
```

```output
0
true
1
```

First repaint the whole surface. With no changes the next flush emits zero bytes. Changing one cell requires a nonempty update in exactly one row. The descriptor selected by `set_fd` is for the terminal library, not for `println`. Restore the previous descriptor **before** closing the temporary file.

`frame_bytes` describes the last flush. `row_bytes` is for the last row that emitted anything, not the sum of all rows. `flush` and `flush_diff` start their own frame and drain buffered output. The lower-level `begin_frame` resets counters and color state; `end_frame` uses a difference flush. You usually do not need a second pair around `flush_diff`.

## Capture the actual cursor command

Capture **copies** bytes; it does not suppress writes. Use the null device again. This time a single cell is enough.

```y,native
import std.tui;
import std.fs;
def inspect() -> void {
    let { value: sink } = fs.open("/dev/null", "w") else { return }
    defer sink.close()
    let previous = tui.fd()
    tui.set_fd(sink.fd)
    defer tui.set_fd(previous)
    tui.capture_on()
    defer tui.capture_off()
    let s = tui.new(1, 1)
    tui.fill(s, 'X', tui.grey(200), tui.grey(0))
    let sent = tui.flush(s)
    println(tui.capture_len() == sent)
    println(tui.capture_byte(0))
    println(tui.capture_str(0, 6))
}
inspect()
```

```output
true
27
\x1b[1;1H
```

Byte 27 is Escape. `capture_str` shows a printable spelling of bytes in a half-open interval. The cursor command uses **one-based** terminal coordinates even though the surface uses zero-based indices. For a different frame call `capture_reset` between flushes. The capture buffer is bounded, so check the captured length before using `capture_checksum` to compare outputs.

## Build but do not send an escape sequence

```y,runnable
import std.tui;
tui.buf_reset()
tui.esc_cursor(2, 4)
for i in 0..tui.buf_len() { println(tui.buf_at(i)) }
tui.buf_reset()
```

```output
27
91
50
59
52
72
```

Read the bytes as Escape, `[`, `2`, `;`, `4` and `H`. The `esc_` family appends to a small command buffer. `buf_reset` discards it. `out_flush` would instead send its contents. Bound the amount appended; this is not a general-purpose string builder.

## Count bytes waiting to be written

```y,runnable
import std.tui;
tui.buf_reset()
tui.esc_home()
println(tui.buf_len())
println(tui.key_pending())
tui.buf_reset()
println(tui.key_pending())
```

```output
3
3
0
```

The name `key_pending` can be misleading. In this version it returns `buf_len()`, the length of the short **output command buffer**. The three bytes appeared without a single keystroke. Nothing here tells you whether a user pressed a key. Use `read_key_timeout` in raw mode to wait for input.

## Choose the right helper

- To assemble a command in the short buffer, use `put_csi`, `put_byte`, `put_num` and `put_str`. For colors use `esc_fg`, `esc_bg`, `esc_rg` and `esc_reset`. `esc_clear` and `esc_home` append screen commands.
- To send colors directly, `sgr_fg` and `sgr_bg` set one side, `sgr_rg` sets both, and `sgr_reset` restores defaults. For occasional changes to cursor state use `hide_cursor`, `show_cursor`, `cursor_to` and `home`.
- To draw a whole interface, stay with a surface. `enter_screen` and `leave_screen` bundle setup and restoration. If you choose lower-level `enter_alt_screen`, `leave_alt_screen` and `clear_screen` instead, take responsibility for pairing them on every exit.
- For input use `read_key` or `read_key_timeout` after checking terminal mode. The small pushback operations are for the escape decoder: `push_key(n)` pushes back a **count** of bytes already read, not an arbitrary key code. A bounded wait is a better way to keep a display responsive than guessing what is pending.

## Recognize the lower layers

- `clamp255` limits one color channel. Use the color constructors rather than shifting values that might exceed the channel range.
- `spill` writes the pending output buffer. The surface flush operations already do this. A newly drawn cell and a byte waiting to be written are different things.
- `rd16` and `rd32` read little-endian integers from terminal buffers. For an application file format use [std.struct](std-struct.md) instead. `set_size` asks the terminal to change dimensions; it does not resize your stored surface.
- `pop_key` removes a byte from the pushback stack, not a complete decoded key event. In an application, prefer a key reader with a timeout. `nap_us` waits in microseconds and does not interpret input.
- `active` reports raw mode. `cooked_mode` is another spelling of `restore`. `restore_exit` restores the input mode and exits; `restore_all_exit` also shows the cursor and leaves the alternate screen. Both exit the process, so prefer returning through normal cleanup when other resources are live.
- On a supporting host, `arm_watchdog` starts a separate process that can restore the terminal if the program stops abruptly. It can fail. Use it only when you own a real terminal, not in an output-capture test.
