# Graphics and sound

## Pixels and windows

```y
// --gc=auto
import std.img;
import std.draw;
import std.gui;
let im = img.new_image(64, 48);
let ink = img.rgba(240, 80, 30);
im.fill_circle(32, 24, 10, ink);
let w = gui.open_headless(im.w, im.h);
defer gui.close(w);
w.blit_image(im, 0, 0);
print(w.to_image().pixel(32, 24) == ink)
```

- `img.load(path)`, `img.decode(bytes)` → Image? (PNG/BMP/GIF/JPEG/PNM). Top-left origin, RGBA bytes in `im.px`, colors `0xRRGGBBAA`. `im.fill(c)`, `set_pixel(x,y,c)`, `pixel(x,y)`, `copy()`, `restore(copy)`, `crop(x,y,w,h)`, `resize(w,h,smooth: false)`. `im.save(path)` → bool by PNG/BMP/PPM extension. `img.encode_png(im)` → [byte].
- Directly import draw to enable image methods. `im.line(x0,y0,x1,y1,ink,width: 2)`, `rect(x,y,w,h,ink)`, `fill_rect`, `circle(cx,cy,r,ink)`, `gradient_v(x,y,w,h,top,bottom)`, `blit(src,x,y)`.
- `gui.open(title,width,height)` → Window?. While w.alive, drain `w.poll()` until none. Match event on `gui.Key k` (k.down, k.key, gui.K_ESC), `gui.Character c` (c.codepoint), `gui.Button b` (x,y,button,down), `gui.Move`, `gui.Resize`, `gui.Close` (call `gui.close(w)`), `_ => {}`. Draw then `gui.present(w)`, `gui.wait(w,ms)` when idle. Test via `w.inject({close: true})`, `gui.checksum(w)`.

## Terminal

`import std.tui as t;` Check `t.is_tty(0)`. On `t.raw_mode()` success, `defer t.restore();`, then `t.enter_screen(); defer t.leave_screen();`. Return normally for cleanup. `t.size()` gives rows/cols. Reuse `t.new(rows,cols)` (max 128×256). `t.clear(s,bg)`, `t.text(s,row,col,text,t.rgb(r,g,b),bg)`, `t.flush_diff(s)`. `t.cell_width(text)` measures display cells. `t.clip_left(text,cells)` keeps a suffix, `t.clip_right(text,cells)` a prefix. `t.read_key_timeout(ms)` → key or t.KEY_NONE.

## Audio

`audio.load(path)`, `audio.decode(b)` → Sound? with rate, channels, interleaved signed 16-bit LE pcm. `audio.tone(44100,440.0,250)` uses Hz and ms. `audio.frames(s)`, `sample(s,frame,channel)`, `resample(s,rate)`, `gain(s,0.5)`. `audio.save("tone.wav",s)` and `snd.play(s)` return bool. Check `snd.available()` for playback.
