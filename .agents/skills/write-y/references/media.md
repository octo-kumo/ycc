# Graphics and sound

## Apps with ui

For buttons, text fields and lists use `std.ui`. It draws on Linux (Wayland via SDL2 on x86-64 glibc, or X11), Win32 (`--target=win`), Apple Silicon AppKit (`--target=macos`, see [systems](systems.md)) and in a page (`--target=web`). Use `UI_PLATFORM=x11` or `wayland` to override Linux auto-selection, `UI_BACKEND=soft` to disable GPU use, `ui.backend()` to see the choice. For offscreen pixels use `std.img` + `std.draw`, and display them with `ui.bitmap(...)`.

```y
import std.ui;

type Task = { text: str, done: bool };
let tasks: [Task] = [{ text: "Water the plants", done: false }];
let draft = "";

def left() { len(tasks.filter(t => !t.done)) }

ui.window("To do", 460, 620);
while ui.frame() {
    ui.row(() => {
        ui.title("To do")
        ui.spacer()
        ui.badge(f"{left()} left")
    })
    draft = ui.input(draft, hint: "What needs doing?", icon: "plus")
    if ui.last().submitted() && draft != "" {
        tasks += { text: draft, done: false };
        draft = ""
    }
    for t in tasks { t.done = ui.checkbox(t.text, t.done) }
}
```

- The window is described again every frame. Your variables are the state. A control takes a value and returns the new one: `name = ui.input(name)`, `on = ui.toggle("Wi-Fi", on)`, `n = ui.slider(n, 0, 100)`, `at = ui.select(at, ["A", "B"])`, `at = ui.tabs(at, names)`, `ui.number`, `ui.radio(label, choice, mine)`, `ui.textarea`.
- Other calls return an element (a number, valid this frame) whose methods chain: `ui.text("Hi").bold().muted().pad(12, 6).round(8).bg(0xffeeeeff)`, `if ui.button("Save", icon: "check").primary().clicked() { ... }`. After a control, `ui.last()` is its element: `.submitted()`, `.autofocus()`, `.tip("...")`. The default uses square paper panels, blue interaction states and mono controls. Name unlabeled controls and images with `.accessible("...")`. `ui.high_contrast()` and `ui.reduce_motion()` override preferences; check `ui.reduced_motion()` before animating.
- For retained state: `let app = new ui.App(); app.page("edit", () => { app.input("title", "Title") }); app.run()`. First page wins; `app.navigate("preview")`, `app.back()`, `app.route()`. Or call `app.view()` inside `while ui.frame()` in a shared shell. `app.input`, `checkbox`, `toggle`, `tabs`, `select`, `slider` (integers) and `disclosure` take a unique name first. `app.get(name, first)` / `set(name, n)`, `app.value(name, first)` / `set_text(name, s)` survive page changes; `reset(name)` or `clear()` forget values.
- `q = ui.search(q)`, `q = ui.autocomplete(q, options)`, `on = ui.chip("Pinned", on)`, `open = ui.disclosure("Details", open, body)`, `i = ui.accordion(i, labels, section => { ... })`, `ui.breadcrumbs(path)` (clicked ancestor, else -1), `page = ui.pagination(page, count)`, `row = ui.table(headers, count, (r, c) => ..., row)` (virtualized, zero-based, -1 for none). Use `ui.alert(text, ui.WARNING)`, `ui.skeleton()`, `ui.empty_state(title, detail)`.
- Containers take a body: `ui.row(() => { ... }).gap(8)`, `column`, `stack`, `card`, `scroll`, `sidebar`, `ui.grid(2, () => ...)`, `ui.tiles(200, () => ...)`, `ui.list(count, row_height, i => { ... })` for long lists. `.grow()`, `.wide()`, `.w(px)`, `.part_w(percent)`, `.center()`, `.between()`. In a loop pass `key: id` to containers so hover, focus and scroll follow the item. A line that starts with `(` or `[` after a call needs a `;` before it.
- `open = ui.dialog("Sure?", open, () => { if ui.button("Yes").clicked() { act(); ui.close() } })`. Close with `ui.close()`, not by setting `open` in the body. `el.menu(() => { if ui.item("Copy").clicked() { ... } })`, `el.context_menu(...)`, `ui.toast("Saved")`.
- `ui.key("ctrl+s")` shortcuts, `ui.state(0)` a number a component keeps (`.get()`, `.set(v)`, `.flip()`, `.on()`), `ui.smooth(v)` animation, `ui.every(1000)` a timer, `.drag(id)` and `.dropped()` drag and drop, `ui.dark(true)`, `ui.accent(0xff6366f1)`, `ui.theme.muted` colors, all `0xAARRGGBB` via `std.color`.
- Inside a row use `width = ui.split(width, least: 100, most: 500)` between two panels, then `ui.last().accessible("Sidebar width")`. Drag the divider or focus it and use Left/Right, Home/End. Tab leaves a select or autocomplete popup without committing the highlight.
- `ui.frame()` sleeps while nothing happens. `ui.frame_rate(fps)` caps animation; 0 restores display pacing. Do slow work outside the frame and look for results with `if ui.every(100) { ... }`.
- Test without a screen: `ui.headless(500, 640)`, run `if ui.frame() { view() }` some 40 times, then `ui.send_click("Add")`, `ui.send_text("hi")`, `ui.send_key("enter")`, step again and check your variables or `ui.find("text") >= 0`. `ui.screenshot("a.png")` or `UI_SHOT=a.png ./app` to look at it.

## Pixels (`std.color`, `std.img`, `std.draw`)

```y
import std.color;
import std.img;
import std.draw;
let im = img.create(64, 48);
let ink = color.rgb(240, 80, 30);
im.fill_circle(32, 24, 10, ink);
println(im.pixel(32, 24) == ink)
```

- All visual modules share `color.Color = long` packed as **`0xAARRGGBB`** (`color.rgb(r,g,b)` sets `AA=0xFF`, `color.rgba(r,g,b,a)`, `color.blend(src,dst)` source-over, `color.lerp(a,b,t_pct)`).
- `img.load(path)`, `img.decode(bytes)` → `Result<Image, img.Error>` (PNG/BMP/GIF/JPEG/PNM). Top-left origin, RGBA bytes in `im.px`, packed `Color` in `0xAARRGGBB`. `im.fill(c)`, `im.set_pixel(x,y,c)` return `void`; `im.pixel(x,y)`, `im.copy()`, `im.restore(copy)`, `im.crop(x,y,w,h)`, `im.resize(w,h,smooth: false)`. `im.save(path)` → `Result<void, img.Error>`. `im.encode_png()` → `[byte]`. Pass `img.fill` as an `(img.Image, long) -> void` callback.
- Directly import `std.draw` to enable image methods. Use `draw.line(im, ...)` or `im.line(x0,y0,x1,y1,ink,width: 2)`, `rect(x,y,w,h,ink)`, `fill_rect`, `circle(cx,cy,r,ink)`, `gradient_v(x,y,w,h,top,bottom)`, `blit(src,x,y)`.
- `std.gui` has been retired; display `img.Image` bitmaps in a window with `ui.bitmap(im, w, h, version)`.

## Terminal

`import std.tui as t;` Check `t.is_tty(0)`. On `t.raw_mode()` success, `defer t.restore();`, then `t.enter_screen(); defer t.leave_screen();`. Return normally for cleanup. `t.size()` gives rows/cols. Reuse `t.new(rows,cols)` (max 128×256). `t.clear(s,bg)`, `t.text(s,row,col,text,color.rgb(r,g,b),bg)`, `t.flush_diff(s)`. `t.cell_width(text)` measures display cells. `t.clip_left(text,cells)` keeps a suffix, `t.clip_right(text,cells)` a prefix. `t.read_key_timeout(ms)` → key or `t.KEY_NONE`.

## Audio

`audio.load(path)`, `audio.decode(b)` → `Result<Sound, audio.Error>` with rate, channels, interleaved signed 16-bit LE pcm. `audio.create(rate,ch,frames)`, `audio.from_pcm(...)`, `audio.tone(44100,440.0,250)` (Hz and ms). `s.frames()`, `s.sample(frame,channel)`, `s.set_sample(frame,ch,v)` (`void`), `s.resample(rate)`, `s.gain(0.5)`. `audio.save("tone.wav",s)` returns `Result<void, audio.Error>`. Playback lives in `std.audio`: `audio.open_output(rate,ch,name)` → `Result<Stream, audio.Error>`, `stream.write(pcm)` / `stream.drain()` → `Result<void, audio.Error>`, `stream.close()`, `audio.available()`.
