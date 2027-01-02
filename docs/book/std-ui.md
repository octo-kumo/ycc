# std.ui — Build a window

Describe what the window should contain **this frame**. Your variables hold the data that survives. The library manages short-lived visual state such as hover, focus and scrolling. Run the window examples locally on a graphical desktop. The tests at the end use a headless window. The full web and PDF editions show the frame each window program draws without user input. A screenshot checks the layout; it does not prove that a click works.

For more practice, [size and arrange elements](ui-layout.md) and then handle [input and feedback](ui-events.md). For the exact signature of a control or style, search the public API at the end of this chapter.

## Open a window

```y,ui alt="A window headed Shopping list."
import std.ui;
ui.window("Notes", 360, 90)
while ui.frame() {
    ui.title("Shopping list")
}
```

`window` sets the title and the initial width and height in logical pixels. Without it, `frame` opens a default window. We will set small sizes explicitly so that you can compare the results. Each successful `frame` begins another description of the contents. Close the window to finish. For a snapshot instead, save this as `notes.y` and run `UI_SHOT=notes.png ycc run notes.y` in a fresh directory on Linux. This selects a headless window and saves a single frame before exiting. The loop can sleep when idle; you do not need your own busy wait.

## Respond to a button

```y,ui alt="Count: 0 above an Add button."
import std.ui;
ui.window("Counter", 320, 141)
let count = 0
while ui.frame() {
    ui.title(f"Count: {count}")
    if ui.button("Add").clicked() { count += 1 }
}
```

Keep `count` outside the loop or the next frame will reset it. The button returns an element. Its `clicked` method reports a particular event, not the whole interval the pointer is down. A frame can be described again after input. Perform one-time actions in response to events rather than unconditionally while drawing.

## Keep edited text

```y,ui alt="An empty Your name field and a greeting waiting for a name."
import std.ui;
ui.window("Greeting", 360, 115)
let name = ""
while ui.frame() {
    name = ui.input(name, hint: "Your name")
    ui.text("Hello, " + name)
}
```

Pass the old text in and store the result. Ignoring it loses the edit. This value-in, value-out convention also applies to `checkbox`, `toggle`, `slider`, `tabs` and `select`. Use `ui.last()` immediately after a value-returning control to inspect its element, for example `ui.last().submitted()`.

## Store a selection

```y,ui alt="An unchecked Show notes box. The note is hidden."
import std.ui;
ui.window("Options", 320, 117)
let show_notes = false
while ui.frame() {
    show_notes = ui.checkbox("Show notes", show_notes)
    if show_notes { ui.text("Bring a pencil") }
}
```

Click once to reveal the note and once more to hide it. The checkbox receives the old Boolean, unlike a button whose click is an event. The same pattern works for a toggle. With `radio` or `tabs` keep the chosen index instead of a separate Boolean for each choice.

## Constrain an input

```y,ui alt="A slider and a progress bar, both one quarter full."
import std.ui;
ui.window("Level", 360, 100)
let percent = 25
while ui.frame() {
    percent = ui.slider(percent, 0, 100)
    ui.progress(percent as float / 100.0)
}
```

The integer arguments select the integer overload. A slider with all three arguments written as floats instead gives continuous values. The progress indicator expects a **fraction**, so 25 must become 0.25. If exact increments matter, try `number` with a step.

## Arrange a row

```y,ui alt="Status at the left and a green Ready badge at the right."
import std.ui;
ui.window("Status", 360, 78)
while ui.frame() {
    ui.row(() => {
        ui.text("Status").bold()
        ui.spacer()
        ui.badge("Ready")
    }).gap(8)
}
```

The callback describes children. `spacer` occupies spare room. The method after the closing parenthesis styles the row, not its last child. Use `column` vertically, `grid` for a fixed column count and `tiles` when the available width should determine the count.

Element handles last for a frame. In a changing list, use stable `key` values for repeated containers so visual state stays with an item when it moves. For a long list use `ui.list` to describe visible rows.

## Style one element

```y,ui alt="A bold Draft label inside a padded, rounded border."
import std.ui;
ui.window("Label", 280, 94)
while ui.frame() {
    ui.text("Draft").bold().pad(8).border().round()
}
```

Each method returns an element, so all four apply to the same text. Padding is the distance **inside** its border. A parent's `gap` is between separate children. Try taking away only the padding. Then replace `bold` with `muted` and compare.

Try `ui.text("Dispatches").serif()` for a heading or `ui.text("Play").rounded()` for Nunito ExtraBold. `serif()`, `rounded()`, `mono()` and `bold()` select different faces; the last one wins. They aren't cumulative font styles.

## Keep local interface state

```y,ui alt="A More button with the details collapsed."
import std.ui;
ui.window("More", 280, 120)
while ui.frame() {
    let details = ui.state()
    if ui.button("More").clicked() { details.flip() }
    if details.on() { ui.text("Version 1") }
}
```

The returned `Cell` belongs to this place in the interface. It begins at zero. `flip` toggles it and `on` tests it; use `get` and `set` for an integer. When the place is no longer described the library may forget that state. Store a document you need to keep in application data instead.

## Keep state across pages

```y,ui alt="A draft field and a Preview button."
import std.ui;
let app = new ui.App()
ui.window("Draft", 380, 180)
app.page("write", () => {
    app.input("body", "Draft")
    if ui.button("Preview").primary().clicked() { app.navigate("read") }
})
app.page("read", () => {
    ui.text(app.value("body"))
    if ui.button("Back").clicked() { app.back() }
})
app.run()
```

The first registered page opens first. The app keeps text and numbers by name, even when a field disappears. `app.input`, `toggle`, `checkbox`, `select`, `tabs`, `slider` and `disclosure` update that state and also return the value. Use a distinct name for each field. `get` and `value` read a number or text, initializing it once. `set` and `set_text` update them. `reset(name)` forgets one field; `clear()` forgets all values without deleting pages or history.

Use `app.view()` in your own `while ui.frame()` loop to keep a toolbar or sidebar outside the current page. `navigate(name)` returns false for an unknown page; `back()` returns false with no history. Neither discards the current page in those cases. See [the workspace](../../examples/ui/workspace.y) for a two-page form.

## Describe only visible rows

```y,ui alt="The first five entries in a long list."
import std.ui;
ui.window("Entries", 320, 180)
while ui.frame() {
    ui.list(10000, 28, i => {
        ui.text(f"Entry {i + 1}")
    })
}
```

The first number is the total count, the second a row height in logical pixels. The callback receives the zero-based index. Scrolling changes which indices are requested. Do not count callback invocations as visits to all your data. For a short heterogeneous set of children, `scroll` around a column can be simpler. To reveal an element that is already in the layout, call its `scroll_here()` in response to a selection change. Calling it on every frame would fight a user scrolling elsewhere.

## Select a row in a table

```y,ui alt="A Jobs table with a fixed header and the first rows of a long list."
import std.ui;
ui.window("Jobs", 440, 260)
let row = -1
while ui.frame() {
    row = ui.table(["Job", "Status"], 10000, (r, c) => {
        c == 0 ? f"Job {r + 1}" : (r % 2 == 0 ? "Ready" : "Queued")
    }, row)
}
```

Rows and columns start at zero. `-1` means no selection. Only visible rows and a small margin need cells. Tab enters the table at the selected row if it is in view, or at the first visible row. Use Up, Down, Home or End to select a row. Tab again to leave the table. The header stays put as the rows scroll. In a scrolling page, use `ui.last().h(300)` to give the table its own viewport. For paged data, `page = ui.pagination(page, pages)` keeps a zero-based index and displays one-based numbers. With no pages it returns `-1`.

## Ask for confirmation

```y,ui alt="A Details dialog says Saved locally and has an OK button."
import std.ui;
ui.window("Details", 480, 260)
let open = true
while ui.frame() {
    if ui.button("Details").clicked() { open = true }
    open = ui.dialog("Details", open, () => {
        ui.text("Saved locally")
        if ui.button("OK").clicked() { ui.close() }
    })
}
```

The dialog starts open. Close it with OK and use Details to reopen it. The OK button calls `ui.close()` from inside the dialog. Assign the return value outside its body. This avoids competing writes to `open`. A menu similarly attaches a callback to an element. Keep slow I/O out of the frame loop; check for completed work on a timer such as `ui.every(100)`.

## Draw in local coordinates

```y,ui alt="A blue circle centered in a rectangular canvas."
import std.ui;
ui.window("Circle", 320, 140)
while ui.frame() {
    ui.canvas(100, c => {
        let x = c.width() / 2.0
        let y = c.height() / 2.0
        c.circle(x, y, 16.0, ui.rgb(40, 90, 180))
    })
}
```

The canvas gets a height of 100 and takes the available width. Its origin is its own top left. The circle therefore stays centered on resize without knowing the window position. Use `c.pointer_x()` and `c.pointer_y()` for the same local coordinate system. For a graph of existing numbers, start with [a plot or bar chart](ui-data.md) instead of drawing every segment yourself.

## Show existing pixels

```y,ui alt="A solid green square enlarged from a small bitmap."
import std.img;
import std.ui;
ui.window("Swatch", 220, 136)
let swatch = img.create(16, 16)
swatch.fill(img.rgb(70, 140, 80))
while ui.frame() {
    ui.bitmap(swatch, 96, 96)
}
```

The image is made once outside the loop. The display dimensions need not match its stored dimensions. If you change pixels in the same image, pass an updated `version` number for the new contents. For reading a picture directly from a file, `image` takes a path instead.

Use `c.blit(swatch, x, y)` inside a canvas to stamp the same image at its natural logical size. Stamps share the atlas entry. As with `bitmap`, change `version` when the pixels change.

Attach `.backdrop(c => { ... })` to a row, column, stack or grid to draw inside its allocated rectangle. It paints **over** the background but **under** children. The callback takes the same local canvas as `ui.canvas`, does not add a child or hit target and may run more than once during layout.

## Keep a UI without a window

Use `ui.surface` when another loop owns the clock and input. Each surface keeps its own layout, focus, scroll positions and `ui.state` values. Here the same description runs twice, but a click reaches only the left counter.

```y,native
import std.ui;

def counter() -> void {
    let count = ui.state(0)
    if ui.button("Add").clicked() { count.set(count.get() + 1) }
    ui.text(f"Total: {count.get()}")
}

let left = ui.surface(counter, 180, 140)
let right = ui.surface(counter, 180, 140)
assert left.update() && right.update()
assert left.send_click("Add")
assert left.update()
println(left.find("Total: 1") >= 0, " ", right.find("Total: 0") >= 0)
left.close()
right.close()
```

```output
true true
```

Assigning `right = left` would share the surface, not copy it. Ordinary variables captured by a callback also remain shared. Keep one-time work out of the description: layout and event processing can call it more than once per update.

- Call `update(elapsed_us)` on the UI thread to advance time, process input and record a frame if needed. It never waits. `wake_in()` returns microseconds until more work, zero for work now or `-1` when idle. Call `redraw()` after changing external state.
- Send pointer events in local logical pixels. While `captured()` is true, keep sending moves and release even outside the surface. Use `send_focus(false)` on focus loss. `resize` preserves widget state; logical dimensions are clamped to 1–8192 by 1–4096.
- `snapshot()` paints the last completed frame to a CPU image at logical size. It omits external GPU textures and can return an empty image if there is no current frame. Update before taking a snapshot.

## Draw a surface on a graphics device

For a camera in the UI, or a live panel on a mesh, [std.viewport](std-viewport.md) handles drawing and input. For manual composition keep a compositor per [gfx device](std-gfx.md), update the surface, then replay its completed frame at the target's pixel size.

```y,check
import std.ui;
import std.gfx;

def compose(d: gfx.Device, image: gfx.Texture, target: gfx.Texture) -> Result<void, gfx.Error> {
    let paint = try ui.compositor(d)
    defer paint.close()
    let panel = ui.surface(() => {
        ui.column(() => {
            ui.text("Preview").serif()
            ui.texture(image, 320, 180, key: 1)
        })
    }, 320, 224)
    defer panel.close()
    panel.update()
    try panel.render_into(paint, target)
}
```

Keep the compositor and surface across frames. `render_into` uses the device's GLES or Vulkan pipeline. It does not dispatch events, present or read pixels back. All textures must be live, from the same device. Never sample `target` while drawing it. `ui.texture` borrows its input; omit the input and give the slot a size and key to reserve space for a later frame.

For raw EGL/GLES interop only, `ui.gles_texture` borrows a name in the current context. Update, bind the framebuffer and check `surface.render_gles(w, h)`. It changes GL state without swapping or reading back. Release raw interop resources with `ui.release_gles()` while that context is still current. Do not mix raw names with `ui.texture` in one surface.

## Test a layout headlessly

```y,native
import std.ui;
ui.headless(360, 180)
for i in 0..40 {
    if ui.frame() { ui.title("Welcome") }
}
println(ui.find("Welcome") >= 0)
```

```output
true
```

The fixed number of steps makes this a finite test. `find` looks for an element by its visible text. `screenshot` can save an image for visual inspection. To present an image from [std.img](std-img.md) in your own view, use `ui.bitmap` and advance its version when pixels change.

## Test an event

```y,native
import std.ui;
ui.headless(360, 180)
let count = 0
def step() -> void {
    if ui.frame() {
        if ui.button("Add").clicked() { count += 1 }
    }
}
for i in 0..40 { step() }
ui.send_click("Add")
for i in 0..40 { step() }
println(count)
```

```output
1
```

Lay out the button first, send one click and step the view again. Expect 1, not the number of frames. Use `send_text` and `send_key` to exercise an input, or `send_press`, `send_move` and `send_release` to separate stages of a pointer gesture.

## Test typing without a desktop

```y,native
import std.ui;
ui.headless(360, 180)
let name = ""
def step() -> void {
    if ui.frame() {
        name = ui.input(name)
        ui.last().autofocus()
    }
}
for i in 0..40 { step() }
ui.send_text("Ada")
for i in 0..40 { step() }
println(name)
```

```output
Ada
```

The input must have focus before the text arrives. This checks the edit path without tying the test to a particular screen coordinate. The fixed loops bound the test; a real window instead keeps stepping until it closes.

## Read a larger window

Begin with [the counter](../../examples/ui/hello.y). Compare its one persistent value with the tasks in [the to-do window](../../examples/ui/todo.y). The [gallery](../../examples/ui/gallery.y) includes a filterable table, collapsible sections and loading states. The [example project guide](example-projects.md) suggests a reading order for the board, dashboard and paint program.

## Choose a window and renderer

On Linux, `UI_PLATFORM=auto` tries Wayland in a Wayland session and falls back to X11. `UI_PLATFORM=wayland` requires the SDL2 Wayland driver (including SDL2-compat) on x86-64 glibc, not XWayland. Use `UI_PLATFORM=x11` to request X11 explicitly. On Windows `--target=win` makes a native Win32 application. For Apple Silicon, `ycc --target=macos -o Notes notes.y` creates a project. Run `make -C Notes -f ui_macos.mk` on a Mac with the Command Line Tools, then `Notes/app`. For a browser page use `--target=web`.

`ui.backend()` tells you what actually opened. `UI_BACKEND=soft` selects software; `gpu` allows a software GPU driver too. `UI_BACKEND=headless` opens no window. In a browser use `?ui=soft`. Animations normally follow the display on GPU and target 60 Hz in software. `ui.frame_rate(120)` requests a different cap; `ui.frame_rate(0)` restores the default. A cap does not force an idle window to draw.
