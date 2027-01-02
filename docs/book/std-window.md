# std.window — Drive an event loop

Use a `Window` when you want raw input and control over when to draw. It does not draw widgets or create a graphics device. For a conventional application, start with [std.ui](std-ui.md); for a camera and controls together use [std.viewport](std-viewport.md).

## Deliver one turn of input

A simulated window needs no display. Give it a logical width of 200 and a scale of 96 sixty-fourths, or 150%. The drawable is 300 pixels wide. Inject a press at its center and process the queue without waiting.

```y,runnable
import std.window;

def press() -> Result<void, window.Error> {
    let w = try window.headless(200, 100, scale: 96)
    defer w.close()
    println(w.logical_width(), " -> ", w.width())
    assert w.send(window.BUTTON, 150, 75, window.LEFT, 1)
    if window.poll() {
        for e in w.events {
            if e.kind == window.BUTTON && e.d != 0 {
                println(e.a, ",", e.b)
            }
        }
    }
}
if let { error: e } = press() { eprintln(e.message); exit(1) }
```

```output
200 -> 300
150,75
```

Change the scale to 64. The drawable width changes to 200, but the injected position stays put: pointer positions and resize events use **drawable pixels**. Use `KEY` for virtual key presses and releases, `TEXT` for committed Unicode characters. `send` is for simulated windows only.

## Distinguish a press from a held key

For a one-shot action, handle `e.kind == window.KEY` with `e.b != 0` (down) and `e.d == 0` (not a repeat). `e.a` is the virtual key and `e.c` the modifier mask. For continuous movement, sample `w.key_down(65)` for A on each [simulation tick](std-game.md). Losing focus clears held keys, buttons and modifiers. Read `w.buttons & window.LEFT` for a held mouse button, not for the instant it changed.

For `BUTTON`, `e.a` and `e.b` are x and y, `e.c` the button and `e.d` the down flag. For `WHEEL`, the last two fields are horizontal and vertical deltas in sixty-fourths of a logical pixel. Use [stage.viewport_point](std-viewport.md) to convert a drawable position for camera picking.

`w.set_visible(false)` hides the window without closing it. Watch `SUSPEND` or `w.suspended` before drawing.

## Switch between windowed and fullscreen

Call `w.set_fullscreen(true)` to enter fullscreen and `w.set_fullscreen(false)` to return to a window. For example, handle a fresh F11 press (`e.a == 122`) with `w.set_fullscreen(!w.fullscreen)`. The native window stays the same. Keep handling `RESIZE` and use `w.width()` and `w.height()` for the current drawable size.

On X11, check `w.fullscreen` after processing events or watch `FULLSCREEN` (`e.a` is 1 for fullscreen, 0 for windowed). A window manager decides whether to honor the request and restores the previous window. With no window manager, the drawable covers the root window and restores its saved position and size on exit. In this mode, `w.resize` during fullscreen sets the size to restore. Simulated windows apply the state directly without changing size.

## Choose one event loop

- `window.frame()` waits for work across all windows on the event thread. `window.poll()` is its nonblocking form. On success, read each window's `events` once, draw where `redraw` is true, and call `close()` yourself. A false return can mean a timeout or no wake source, not necessarily a closed window.
- `window.run(callback)` calls the callback for each ready window. A delivered close request closes that window after the callback unless you call `cancel_close()`. Do not nest event loops.
- Call `w.invalidate()` after changing the model or `w.invalidate_after(16)` to request a later redraw in milliseconds. Requests coalesce; an idle window need not draw continuously.

`window.open("Preview", 640, 480)` currently needs Linux x86-64, the shared library loader, libX11 and a working X display. It uses desktop DPI by default and returns an error rather than substituting a simulated window. Release [presentation resources](std-gfx.md) before closing their window.

## Open the same window in a page

Compile with `--target=web` and `window.open` gives the program one canvas that fills the page. The page chooses its size, so follow `RESIZE` instead of the size you asked for; `resize` does nothing and a second window is an error. Pointer positions are still drawable pixels, and the scale follows the display and the browser's zoom.

- Waits end at the next display refresh after a presented frame, so a redraw loop runs once per refresh.
- A hidden tab stops the program and its clock, and sends `SUSPEND`. It resumes where it left off, without a jump in time. Losing focus releases every held key and button.
- On a Mac, Command is `CTRL`. The browser keeps a few shortcuts for itself, such as Ctrl+W, Ctrl+T and Ctrl+R; the program never sees them.
- `set_fullscreen(true)` only works while handling a click or a key. Watch `FULLSCREEN` for the outcome, because the user can leave at any time.
