# Graphics and sound

## Apps with ui

For buttons, text fields and lists use `std.ui`. It draws in an X11 window, on Windows and in a page (`--target=web`). For painting your own pixels use img, draw and gui below.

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
- Other calls return an element (a number, valid this frame) whose methods chain: `ui.text("Hi").bold().muted().pad(12, 6).round(8).bg(0xeeeeff)`, `if ui.button("Save", icon: "check").primary().clicked() { ... }`. After a control, `ui.last()` is its element: `.submitted()`, `.autofocus()`, `.tip("...")`.
- Containers take a body: `ui.row(() => { ... }).gap(8)`, `column`, `stack`, `card`, `scroll`, `sidebar`, `ui.grid(2, () => ...)`, `ui.tiles(200, () => ...)`, `ui.list(count, row_height, i => { ... })` for long lists. `.grow()`, `.wide()`, `.w(px)`, `.part_w(percent)`, `.center()`, `.between()`. In a loop pass `key: id` to containers so hover, focus and scroll follow the item. A line that starts with `(` or `[` after a call needs a `;` before it.
- `open = ui.dialog("Sure?", open, () => { if ui.button("Yes").clicked() { act(); ui.close() } })`. Close with `ui.close()`, not by setting `open` in the body. `el.menu(() => { if ui.item("Copy").clicked() { ... } })`, `el.context_menu(...)`, `ui.toast("Saved")`.
- `ui.key("ctrl+s")` shortcuts, `ui.state(0)` a number a component keeps (`.get()`, `.set(v)`, `.flip()`, `.on()`), `ui.smooth(v)` animation, `ui.every(1000)` a timer, `.drag(id)` and `.dropped()` drag and drop, `ui.dark(true)`, `ui.accent(0x6366f1)`, `ui.theme.muted` colors, all `0xRRGGBB`.
- `ui.frame()` sleeps while nothing happens. Do slow work in `spawn` and look for its result with `if ui.every(100) { ... }`.
- Test without a screen: `ui.headless(500, 640)`, run `if ui.frame() { view() }` some 40 times, then `ui.send_click("Add")`, `ui.send_text("hi")`, `ui.send_key("enter")`, step again and check your variables or `ui.find("text") >= 0`. `ui.screenshot("a.png")` or `UI_SHOT=a.png ./app` to look at it.

## Pixels and windows

```y
import std.img;
import std.draw;
import std.gui;
let im = img.new_image(64, 48);
let ink = img.rgba(240, 80, 30);
im.fill_circle(32, 24, 10, ink);
let w = gui.open_headless(im.w, im.h);
defer w.close()
w.blit_image(im, 0, 0);
println(w.to_image().pixel(32, 24) == ink)
```

- `img.load(path)`, `img.decode(bytes)` → Image? (PNG/BMP/GIF/JPEG/PNM). Top-left origin, RGBA bytes in `im.px`, colors `0xRRGGBBAA`. `im.fill(c)`, `set_pixel(x,y,c)`, `pixel(x,y)`, `copy()`, `restore(copy)`, `crop(x,y,w,h)`, `resize(w,h,smooth: false)`. `im.save(path)` → bool by PNG/BMP/PPM extension. `im.encode_png()` → [byte]. Pass `img.fill` as an `(img.Image, long) -> long` callback.
- Directly import draw to enable image methods. Use `draw.line(im, ...)` or `im.line(x0,y0,x1,y1,ink,width: 2)`, `rect(x,y,w,h,ink)`, `fill_rect`, `circle(cx,cy,r,ink)`, `gradient_v(x,y,w,h,top,bottom)`, `blit(src,x,y)`.
- `gui.open(title,width,height)` → Window?. While w.alive, drain `w.poll()` until none. Match event on `gui.Key k` (k.down, k.key, gui.K_ESC), `gui.Character c` (c.codepoint), `gui.Button b` (x,y,button,down), `gui.Move`, `gui.Resize`, `gui.Close` (call `w.close()`), `_ => {}`. Draw then `w.present()`, `w.wait(ms)` when idle. Test via `w.inject({close: true})`, `w.checksum()`.

## Terminal

`import std.tui as t;` Check `t.is_tty(0)`. On `t.raw_mode()` success, `defer t.restore();`, then `t.enter_screen(); defer t.leave_screen();`. Return normally for cleanup. `t.size()` gives rows/cols. Reuse `t.new(rows,cols)` (max 128×256). `t.clear(s,bg)`, `t.text(s,row,col,text,t.rgb(r,g,b),bg)`, `t.flush_diff(s)`. `t.cell_width(text)` measures display cells. `t.clip_left(text,cells)` keeps a suffix, `t.clip_right(text,cells)` a prefix. `t.read_key_timeout(ms)` → key or t.KEY_NONE.

## Audio

`audio.load(path)`, `audio.decode(b)` → Sound? with rate, channels, interleaved signed 16-bit LE pcm. `audio.tone(44100,440.0,250)` uses Hz and ms. `s.frames()`, `s.sample(frame,channel)`, `s.resample(rate)`, `s.gain(0.5)`. The receiver-first forms such as `audio.frames(s)` still work. `audio.save("tone.wav",s)` and `snd.play(s)` return bool. Check `snd.available()` for playback.
