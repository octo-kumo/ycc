// std/ui/ui.y -- a window, described from scratch every frame.
//
//     import std.ui;
//     let count = 0;
//     while ui.frame() {
//         ui.title(f"Clicked {count} times")
//         if ui.button("Click me").clicked() { count++ }
//     }
//
// The program can own its state, or register pages on an App that remembers it.
// A widget that edits a value takes it and returns it: `on = ui.toggle("Wi-Fi",
// on)`. What only the screen cares about -- scroll offsets, carets, how far a hover
// has faded in -- is kept here, by element, and forgotten with the element.
//
// frame() sleeps while nothing happens. After input it describes the window twice,
// so that everything on screen agrees with what the input changed.
import std.img;
import std.gfx;
import std.env;
import std.color as clr;
import std.math;
import ui_access as access;
import ui_mem as mem;
import ui_event as ev;
import ui_sys as sys;
import ui_gles as gles;
import ui_raster as raster;
import ui_font as font;
import ui_paint as paint;
import ui_text as type_set;
import ui_flow as flow;
import ui_draw as draw;
import ui_edit as edit;
import ui_box as tree;

export {
    window, frame, quit, redraw, close_asked, El, Cell, Canvas, Theme, theme, dark, accent,
    Surface, surface, dirty, wake_in, update, resize, snapshot, captured, typing_text, send_focus, send_vk, send_scroll,
    Bounds, bounds, accepts, Compositor, compositor, texture, render_into, gles_texture, render_gles, release_gles,
    high_contrast, reduce_motion, reduced_motion, frame_rate, accessible,
    row, column, stack, grid, tiles, card, scroll, sidebar, list, split, spacer, space, separator,
    text, title, heading, label, caption, code, link, icon, image, bitmap, badge, avatar, kbd,
    button, icon_button, item, checkbox, toggle, radio, slider, number, input, textarea, select, tabs,
    progress, spinner, canvas, plot, bars, popup, menu, dialog, toast,
    disclosure, accordion, breadcrumbs, pagination, chip, search, autocomplete, table,
    alert, skeleton, empty_state, INFO, SUCCESS, WARNING, ERROR,
    App, page, navigate, back, route, view, run, value, set_text, reset, clear,
    close, state, smooth, dragging, last, key, focus_nothing, copy, dropped_files, set_title, open_url, width, height, time, every, dt,
    pointer_x, pointer_y, dragged_x, dragged_y, opacity, lerp, rgb, backend,
    START, CENTER, END, STRETCH, ARROW, HAND, IBEAM, SIZE_X, SIZE_Y, MOVE, FORBIDDEN,
    headless, idle, send_click, send_move, send_press, send_release, send_text, send_key, send_wheel, find, screenshot, frames_drawn,
    // methods of an element, a cell and a canvas
    gap, pad, pad_each, w, h, min_w, max_w, min_h, max_h, part_w, part_h, wide, tall, grow, center,
    items, pack, between, align, wrap, at, bg, gradient, color, muted, faint, border, round, round_each,
    circle, shadow, clip, hover, cursor, size, leading, medium, bold, mono, serif, rounded, italic, underline, strike,
    truncate, nowrap, disabled, pass_through, clicked, double_clicked, right_clicked, hovered, pressed, focused,
    submitted, drag, dropped, focus, autofocus, follow, scroll_here, tip, primary, danger, ghost, small, large,
    context_menu, get, set, on, flip, line, rect, ring, area, backdrop, blit
};

/** An element of this frame. Its methods style it and ask about it. */
distinct type El = long;
/** A value that belongs to a place in the window; see `state`. */
distinct type Cell = long;
/** What a canvas draws on. */
distinct type Canvas = long;

const START = 0;
const CENTER = 1;
const END = 2;
const STRETCH = 3;

const ARROW = 0;
const HAND = 1;
const IBEAM = 2;
const SIZE_X = 3;
const SIZE_Y = 4;
const MOVE = 5;
const FORBIDDEN = 6;

// kinds of element, for telling siblings apart
const K_ROW = 1;
const K_COLUMN = 2;
const K_STACK = 3;
const K_GRID = 4;
const K_TEXT = 5;
const K_ICON = 6;
const K_BUTTON = 7;
const K_CHECK = 8;
const K_TOGGLE = 9;
const K_RADIO = 10;
const K_SLIDER = 11;
const K_INPUT = 12;
const K_SELECT = 14;
const K_TABS = 15;
const K_PROGRESS = 16;
const K_SPIN = 17;
const K_BADGE = 18;
const K_LINE = 19;
const K_SPACE = 20;
const K_CANVAS = 21;
const K_IMAGE = 22;
const K_POPUP = 23;
const K_SMOOTH = 24;
const K_LIST = 25;
const K_TIP = 26;
const K_TOAST = 27;
const K_CARD = 28;
const K_SCROLL = 29;
const K_CELL = 30;
const K_ITEM = 31;
const K_TIMER = 32;
const K_PAGE = 33;
const K_DISCLOSURE = 34;
const K_TABLE = 35;
const K_TEXTURE = tree.TEXTURE;

// ------------------------------------------------------------------- state ----
// (what the window, the input and the frame are up to; see the functions below)

// Resolve window settings only when opening one. Keep the flag, not a
// temporary path string from frame(); env.get reads the startup environment.
let capture_window = false;

// Only one description runs at a time. Switching contexts redirects the roots;
// no copying either the open stack or the previous frame to enter a nested UI.
type Context = {
    display: sys.Display, events: ev.Queue, boxes: tree.Tree, history: edit.History,
    commands: draw.Batch, quads: paint.Quads, colours: Theme,
    offscreen: bool, opened: bool, describing: bool, settle: bool, again: bool,
    ending: bool, asked_to_close: bool, keep_open: bool, idling: bool,
    page_pad: long, page_gap: long, zoom: long,
    clock: long, pass_dt: long, drawn_at: long, presented: long,
    frame_interval: long, frame_due: long, wake_at: long, frames: long,
    motion_override: bool, still: bool, contrast_override: bool, contrast: bool,
    was_moving: bool, restless: bool,
    mx: long, my: long, mouse: long, mods: long,   // pointer, 26.6 device pixels
    press_id: long, press_x: long, press_y: long, press_cursor: long,
    carried: long, carrier: long, dropping: bool,
    bar_id: long, bar_from: long, bar_side: bool,
    focus_id: long, focus_ring: bool, typing: bool, blurred: bool,
    modal_floor: long, modal_count: long, last_modals: long,
    saved_openers: long, openers: [long], closing: bool,
    click_id: long, clicks: long, click_time: long, click_last: long,
    right_down: bool, down_now: bool, up_id: long, submit_id: long,
    key_vk: long, key_mods: long, key_repeat: bool,
    text_cp: long, pasted: bool, escape: bool, asks_hover: bool,
    latest: long, images_used: bool,
    messages: [byte; 1024], message_len: [long; 4], message_end: [long; 4],
    message_face: u8, message_icon: [long; 4], message_good: [bool; 4],
    glyph_epoch: long, image_epoch: long, texture_context: long, inputs: [gfx.Texture], busy: bool,
    frame_w: long, frame_h: long
};

// ------------------------------------------------------------------- theme ----

/** The colours everything is drawn in: 0xAARRGGBB, 0xff opaque. Assign to a field
to change one. `surface` is paper, `bg` the page beneath it. */
type Theme = {
    dark: bool,
    bg: long, surface: long, raised: long, sunken: long,
    border: long, edge: long,
    text: long, muted: long, faint: long,
    accent: long, on_accent: long,
    good: long, warn: long, bad: long,
    hover: long,
    radius: long, size: long
};

def default_theme() -> Theme {
    { dark: false,
        bg: 0xffffffff, surface: 0xfffafafa, raised: 0xffffffff, sunken: 0xfff2f2f2,
        border: 0xffdddddd, edge: 0xffdddddd,
        text: 0xff333333, muted: 0xff666666, faint: 0xff707070,
        accent: 0xff409eff, on_accent: 0xff000000,
        good: 0xff187443, warn: 0xff925100, bad: 0xffbf3030,
        hover: 0x12409eff, radius: 0, size: 16 }
}

def context(w: long, h: long, pad: long, gap: long) -> Context {
    let offscreen = w > 0;
    { display: offscreen ? sys.create(w, h) : sys.current(),
        events: offscreen ? ev.create() : ev.current(),
        boxes: offscreen ? tree.create(128) : tree.current(),
        history: offscreen ? edit.create() : edit.current(),
        commands: offscreen ? draw.create(128) : draw.current(),
        quads: offscreen ? paint.create(512) : paint.current(),
        colours: default_theme(), offscreen, opened: false, describing: false,
        settle: false, again: false, ending: false, asked_to_close: false, keep_open: false, idling: false,
        page_pad: pad, page_gap: gap, zoom: 64,
        clock: 0, pass_dt: 0, drawn_at: 0, presented: 0, frame_interval: 0, frame_due: 0, wake_at: 0, frames: 0,
        motion_override: false, still: false, contrast_override: false, contrast: false,
        was_moving: false, restless: false,
        mx: -64000, my: -64000, mouse: 0, mods: 0,
        press_id: 0, press_x: 0, press_y: 0, press_cursor: 0,
        carried: -1, carrier: 0, dropping: false, bar_id: 0, bar_from: 0, bar_side: false,
        focus_id: 0, focus_ring: false, typing: false, blurred: false,
        modal_floor: 0, modal_count: 0, last_modals: 0, saved_openers: 0, openers: [], closing: false,
        click_id: 0, clicks: 0, click_time: 0, click_last: 0,
        right_down: false, down_now: false, up_id: 0, submit_id: 0,
        key_vk: 0, key_mods: 0, key_repeat: false, text_cp: 0, pasted: false, escape: false, asks_hover: false,
        latest: 0, images_used: false,
        messages: [0 as byte; 1024], message_len: [0; 4], message_end: [0; 4],
        message_face: 0 as u8, message_icon: [0; 4], message_good: [false; 4],
        glyph_epoch: 0, image_epoch: 0, texture_context: -1, inputs: [], busy: false, frame_w: 0, frame_h: 0 }
}

let ctx = context(0, 0, 20, 12);
/** The current colours, local to the window or surface being described. */
let theme = ctx.colours;

def activate(c: Context) -> void {
    ctx = c;
    theme = c.colours;
    sys.activate(c.display);
    ev.activate(c.events);
    tree.activate(c.boxes);
    edit.activate(c.history);
    paint.activate(c.quads);
    draw.activate(c.commands);
    draw.reduce_motion(c.still);
    draw.colours(theme.text, theme.accent, theme.faint, theme.dark);
}

def palette() -> void {
    let on = theme.dark;
    theme.bg = on ? 0xff000000 : 0xffffffff;
    theme.surface = on ? 0xff1a1a1a : 0xfffafafa;
    theme.raised = on ? 0xff1a1a1a : 0xffffffff;
    theme.sunken = on ? 0xff101010 : 0xfff2f2f2;
    theme.border = on ? 0xff2a2a2a : 0xffdddddd;
    theme.edge = theme.border;
    theme.text = on ? 0xffb9b9b9 : 0xff333333;
    theme.muted = on ? 0xffa1a1a1 : 0xff666666;
    theme.faint = on ? 0xff929191 : 0xff707070;
    theme.good = on ? 0xff64d99a : 0xff187443;
    theme.warn = on ? 0xffffbe67 : 0xff925100;
    theme.bad = on ? 0xffff8585 : 0xffbf3030;
    theme.hover = opacity(theme.accent, on ? 15 : 7);
    if ctx.contrast {
        theme.text = on ? 0xffffffff : 0xff000000;
        theme.muted = theme.text;
        theme.faint = theme.text;
        theme.edge = theme.text;
        theme.border = theme.text;
    }
    ctx.again = true;
}

def strong_ink() -> long { ctx.contrast ? theme.text : theme.dark ? 0xffe6e6e6 : 0xff222222 }

/** Use the dark colours, or the light ones. */
def dark(on: bool) -> void {
    if on == theme.dark { return; }
    theme.dark = on;
    palette();
    sys.set_dark(on);
}

/** Use high-contrast text and outlines in either colour scheme. */
def high_contrast(on = true) -> void {
    ctx.contrast_override = true;
    if ctx.contrast == on { return; }
    ctx.contrast = on;
    palette();
}

/** Disable motion, including scroll easing, blinking and indeterminate spins. */
def reduce_motion(on = true) -> void {
    ctx.motion_override = true;
    if ctx.still == on { return; }
    ctx.still = on;
    draw.reduce_motion(on);
    ctx.again = true;
}

/** The effective preference, also for an application's own animations. */
def reduced_motion() -> bool { ctx.still }

def linear(v: long) -> float {
    let x = v as float / 255.0;
    x <= 0.04045 ? x / 12.92 : math.pow((x + 0.055) / 1.055, 2.4)
}

// Pick whichever of black and white gives greater WCAG contrast.
def foreground(c: long) -> long {
    let l = 0.2126 * linear(clr.red(c)) + 0.7152 * linear(clr.green(c)) + 0.0722 * linear(clr.blue(c));
    l > 0.1791287847 ? 0xff000000 : 0xffffffff
}

/** Set the accent colour, and the colour of text on it to match. */
def accent(c: long) -> void {
    if c == theme.accent { return; }
    theme.accent = c;
    theme.on_accent = foreground(c);
    theme.hover = opacity(c, theme.dark ? 15 : 7);
    ctx.again = true;
}

/** `c` (`0xAARRGGBB`) at `percent` of its opacity. */
def opacity(c: clr.Color, percent: long) -> clr.Color {
    clr.with_alpha(c, clr.alpha(c) * percent / 100)
}

/** `percent` of the way from colour `a` to colour `b` (`0xAARRGGBB`). */
def lerp(a: clr.Color, b: clr.Color, percent: long) -> clr.Color {
    clr.lerp(a, b, percent)
}

def rgb(r: long, g: long, b: long) -> clr.Color { clr.rgb(r, g, b) }

// ---------------------------------------------------------------- surfaces ----

/** A retained immediate-mode UI. Aliases share a context; each call to `surface`
makes a new one. Use on the UI thread. A description may update a different
surface, but re-entering the same one is ignored. */
type Surface = { context: Context?, body: () -> void };

/** Build a UI without opening a window or starting an event loop. Dimensions
are logical pixels (1..8192 by 1..4096), independent of the raster resolution.
As in `frame`, input and layout can cause multiple descriptions per update. */
def surface(body: () -> void, width: long, height: long, pad = 20, gap = 12) -> Surface {
    font.init();
    let c = context(max(1, min(width, 8192)), max(1, min(height, 4096)), pad, gap);
    { context: some(c), body }
}

/** Release the description and its retained state. Does not delete borrowed textures. */
def (s: Surface) close() -> void {
    if let some(c) = s.context {
        c.ending = true;
        s.context = none;
        s.body = () => {};
    }
}

def (s: Surface) width() -> long { if let some(c) = s.context { return c.display.w } 0 }
def (s: Surface) height() -> long { if let some(c) = s.context { return c.display.h } 0 }
def (s: Surface) frames_drawn() -> long { if let some(c) = s.context { return c.frames } 0 }

/** Change the logical layout without discarding focus, scroll or widget state.
To change only the texture resolution, resize the target of `render_into`. */
def (s: Surface) resize(w: long, h: long) -> void {
    if let some(c) = s.context {
        let ww = max(1, min(w, 8192));
        let hh = max(1, min(h, 4096));
        if ww == c.display.w && hh == c.display.h { return; }
        c.display.w = ww;
        c.display.h = hh;
        c.again = true;
    }
}

/** Invalidate after an application value read by the description changes. */
def (s: Surface) redraw() -> void { if let some(c) = s.context { c.again = true; } }

// CPU atlases are shared. Their slots are immutable until the next generation.
def stale(c: Context) -> bool {
    c.glyph_epoch != font.atlas_generation() || (c.images_used && c.image_epoch != paint.image_generation())
}

def due(c: Context) -> bool {
    c.frames == 0 || c.again || c.commands.animating || c.commands.gliding || c.events.head != c.events.tail
    || (c.wake_at > 0 && c.display.clock >= c.wake_at) || stale(c)
}

/** Work pending at this surface's current time. `update` advances time even when idle. */
def (s: Surface) dirty() -> bool {
    if let some(c) = s.context { return !c.busy && !c.ending && due(c) }
    false
}

/** Microseconds until the next update, 0 for pending work, -1 when idle.
An event loop can sleep until this deadline or external input. */
def (s: Surface) wake_in() -> long {
    if let some(c) = s.context {
        if c.busy || c.ending { return -1 }
        if due(c) { return 0 }
        if c.wake_at > 0 { return max(0, c.wake_at - c.display.clock) }
    }
    return -1
}

/** Advance the local clock by microseconds, dispatch input and record paint
commands if needed. True for a completed new frame. Never waits or swaps. */
def (s: Surface) update(elapsed_us = 0) -> bool {
    if !s.context { return false }
    let c = s.context!;
    if c.busy || c.ending { return false }
    c.display.clock += max(elapsed_us, 0);
    if !due(c) { return false }
    let previous = ctx;
    activate(c);
    defer activate(previous);
    c.busy = true;
    let done = describe_surface(s);
    c.busy = false;
    if c.ending { s.close(); return false }
    if !done { c.again = true; return false }
    if c.typing && !c.still {
        let phase = max(c.clock - caret_time(), 0) % 1060000;
        wake(c.clock + (phase < 580000 ? 580000 : 1060000) - phase);
    }
    c.frame_w = c.display.w;
    c.frame_h = c.display.h;
    c.frames++;
    true
}

// Lay out once before dispatching the first queued pointer event. Each edge
// reaches one description only; settle passes run with the edge cleared.
// Bound input generated by the callback itself to one queue per turn.
def describe_surface(s: Surface) -> bool {
    let initial = ctx.frames == 0;
    for turn in 0..513 {
        start();
        if initial { initial = false; mark_hover(); } else { take_surface_input(); }
        for pass in 0..16 {
            s.body();
            ctx.describing = false;
            if ctx.ending { return false }
            if !finish_pass() { tree.placed(); break }
            if pass == 15 { return false }
            start();
            mark_hover();
        }
        if ev.waiting() == ev.NONE { break }
    }
    true
}

/** Render the last completed description at logical size, top row first. This
software path omits external GPU textures; never reads back a GPU framebuffer.
An empty image means there is no frame or the shared atlases need an update. */
def (s: Surface) snapshot() -> img.Image {
    if !s.context { return img.create(0, 0) }
    let c = s.context!;
    if c.busy || c.frames == 0 || stale(c) { return img.create(0, 0) }
    let im = img.create(c.frame_w, c.frame_h);
    let previous = paint.current();
    paint.activate(c.quads);
    paint.raster(ptr_addr(&im.px[0]), im.w, im.h, c.colours.bg & 0xffffff, font.atlas_addr(), font.ATLAS);
    paint.activate(previous);
    let p: *u32 = ptr_from(ptr_addr(&im.px[0]));
    for i in 0..im.w * im.h {
        *p = draw.ink(*p as long | 0xff000000) as u32;
        p += 1;
    }
    im
}

/** Reusable GPU buffers and atlas replicas for surfaces on one device. */
type Compositor = raster.Compositor;

/** Prepare once and share across UI surfaces on this graphics device. */
def compositor(d: gfx.Device) -> Result<Compositor, gfx.Error> { try raster.create(d) }

/** Release the compositor, not the device, targets or input textures. */
def (r: Compositor) close() -> void { raster.release(r); }

/** Replay a completed description at the target's raster size. Does not
run layout, dispatch input, present, or copy pixels back to the CPU. */
def (s: Surface) render_into(r: Compositor, target: gfx.Texture) -> Result<void, gfx.Error> {
    if !s.context { fail { code: "closed", message: "UI surface closed" } }
    let c = s.context!;
    if c.busy || !c.frames || stale(c) { fail { code: "ui", message: "update the surface before replay" } }
    if c.texture_context != -1 { fail { code: "backend", message: "use ui.texture instead of a raw GLES name" } }
    let previous = paint.current();
    paint.activate(c.quads);
    defer paint.activate(previous);
    try raster.render(r, target, c.inputs, c.colours.bg, c.frame_w, c.frame_h);
}

/** Replay the completed UI into the current Linux EGL/GLES3 draw framebuffer
at w x h raster pixels. Call `update` before binding the target. This clears
color, changes GL state and does not swap or read back. Rebind your own state
afterwards. False without a frame, valid context, target or live texture. */
def (s: Surface) render_gles(w: long, h: long) -> bool {
    if !s.context || w < 1 || h < 1 || w > 0x7fffffff || h > 0x7fffffff { return false }
    let c = s.context!;
    if c.busy || c.frames == 0 || stale(c) || len(c.inputs) { return false }
    let previous = paint.current();
    paint.activate(c.quads);
    defer paint.activate(previous);
    gles.render_to(c.colours.bg, c.frame_w, c.frame_h, w, h, c.texture_context)
}

/** Release shared UI resources while the device's EGL context is still current. */
def release_gles() -> void { gles.release(); }

/** A control or scroll bar owns the pointer. Keep forwarding moves and release
even outside the surface or until focus is lost. */
def (s: Surface) captured() -> bool {
    if let some(c) = s.context { return c.press_id != 0 || c.bar_id != 0 }
    false
}
def (s: Surface) focused() -> bool { if let some(c) = s.context { return c.focus_id != 0 } false }
def (s: Surface) typing_text() -> bool { if let some(c) = s.context { return c.typing } false }
/** Cursor requested for the current pointer position, e.g. `ui.HAND`. */
def (s: Surface) cursor() -> long { if let some(c) = s.context { return c.display.cursor } ARROW }

/** Queue events in logical, top-left coordinates. They are processed by `update`. */
def (s: Surface) send_move(x: long, y: long) -> void {
    if let some(c) = s.context { ev.enqueue(c.events, ev.MOVE, x, y); }
}
def (s: Surface) send_press(x: long, y: long, right = false) -> void {
    if let some(c) = s.context { ev.enqueue(c.events, ev.BUTTON, x, y, right ? ev.RIGHT : ev.LEFT, 1); }
}
def (s: Surface) send_release(x: long, y: long, right = false) -> void {
    if let some(c) = s.context { ev.enqueue(c.events, ev.BUTTON, x, y, right ? ev.RIGHT : ev.LEFT, 0); }
}
def (s: Surface) send_focus(on: bool) -> void {
    if let some(c) = s.context { ev.enqueue(c.events, ev.FOCUS, on ? 1 : 0); }
}
def (s: Surface) send_scroll(x: long, y: long, dx: long, dy: long) -> void {
    if let some(c) = s.context { ev.enqueue(c.events, ev.WHEEL, x, y, dx * 64, dy * 64); }
}
def (s: Surface) send_wheel(dy: long) -> void {
    if let some(c) = s.context { ev.wheel(c.events, c.mx >> 6, c.my >> 6, dy); }
}
def (s: Surface) send_text(text: str) -> void {
    if let some(c) = s.context { queue_text(c.events, text); }
}
def (s: Surface) send_key(combo: str) -> void {
    if let some(c) = s.context { queue_key(c.events, combo); }
}
/** A virtual key edge. Modifier bits: Shift 1, Ctrl 2, Alt 4, Super 8.
Send committed text separately with `send_text`. */
def (s: Surface) send_vk(vk: long, down: bool, mods = 0, repeat = false) -> void {
    if let some(c) = s.context { ev.enqueue(c.events, ev.KEY, vk, down ? 1 : 0, mods, repeat ? 1 : 0); }
}
def (s: Surface) find(label: str) -> long {
    if !s.context { return -1 }
    let c = s.context!;
    if c.busy { return -1 }
    let previous = tree.current();
    tree.activate(c.boxes);
    defer tree.activate(previous);
    find(label)
}
def (s: Surface) send_click(label: str) -> bool {
    let at = s.find(label);
    if at < 0 { return false }
    s.send_move(at >> 32, at & 0xffffffff);
    s.send_press(at >> 32, at & 0xffffffff);
    s.send_release(at >> 32, at & 0xffffffff);
    true
}

/** The full logical rectangle and its visible clip (exclusive right and bottom). */
type Bounds = { x: long, y: long, w: long, h: long, x0: long, y0: long, x1: long, y1: long };

/** A focusable surface element sampling a borrowed std.gfx texture during
render_into. The handle follows resize. Omit the texture to reserve a slot;
give it a unique key for bounds and hit-testing. */
def texture(source?: gfx.Texture, w = 0, h = 0, key = -1, flip_y = true) -> El {
    let slot = 0;
    if let some(t) = source {
        assert ctx.offscreen, "ui.texture requires a surface rendered with render_into";
        ctx.inputs += t;
        slot = len(ctx.inputs);
        if !w { w = t.w; }
        if !h { h = t.h; }
    }
    texture_element(slot, max(1, w), max(1, h), key, flip_y)
}

/** A focusable layout element sampling a borrowed GLES 2D texture (straight
alpha, display RGB). Use `flip_y` for framebuffer textures, false for top-row-first
uploads. Keep its EGL context current during description and replay; the name
must remain live and not attached for drawing. Give it a unique key to query
`bounds` or `accepts`. Zero reserves the same layout without drawing. */
def gles_texture(texture: long, w: long, h: long, key = -1, flip_y = true) -> El {
    let name = 0;
    if texture > 0 && texture <= 0xffffffff {
        let native = gles.current_context();
        if ctx.offscreen || (native != 0 && native == gles.window_context()) { name = texture; }
        if ctx.texture_context < 0 { ctx.texture_context = native; }
        else if ctx.texture_context != native { ctx.texture_context = 0; }
    }
    texture_element(name, w, h, key, flip_y)
}

def texture_element(slot: long, w: long, h: long, key: long, flip_y: bool) -> El {
    let i = tree.make(K_TEXTURE, key);
    ctx.latest = i;
    let b = tree.box(i);
    b.texture_key = key;
    b.image = -slot;
    b.iw = (flip_y ? 1 : 0) as i32;
    b.role = access.IMAGE as u8;
    flag(b, tree.CLICK | tree.FOCUS);
    El(i).w(w).h(h)
}

def (s: Surface) bounds(key: long) -> Bounds? {
    if !s.context { return none }
    let c = s.context!;
    if c.busy { return none }
    let previous = tree.current();
    tree.activate(c.boxes);
    defer tree.activate(previous);
    for i in 0..tree.count() {
        let b = tree.box(i);
        if b.kind == K_TEXTURE && b.texture_key == key {
            let r: Bounds = { x: b.x as long >> 6, y: b.ih as long >> 6, w: b.w as long >> 6, h: b.h as long >> 6,
                x0: b.vx0 as long, y0: b.vy0 as long, x1: b.vx1 as long, y1: b.vy1 as long };
            return some(r)
        }
    }
    none
}

/** True only when the keyed element is enabled and on top at this point. */
def (s: Surface) accepts(key: long, x: long, y: long) -> bool {
    if !s.context { return false }
    let c = s.context!;
    if c.busy { return false }
    let previous = tree.current();
    tree.activate(c.boxes);
    defer tree.activate(previous);
    let i = hit_at(x, y, false);
    if i < 0 { return false }
    let b = tree.box(i);
    b.kind == K_TEXTURE && b.texture_key == key && b.z >= c.modal_floor && b.flags & tree.DISABLED == 0
}

// ------------------------------------------------------------------ window ----

/** Open the window, w x h logical pixels. Optional: frame() opens a plain one. `pad`
is the space around the page, `gap` between its elements. */
def window(name: str, w: long, h: long, pad = 20, gap = 12) -> void {
    if ctx.offscreen { return; }
    ctx.page_pad = pad;
    ctx.page_gap = gap;
    if ctx.opened { set_title(name); return; }
    capture_window = (env.get("UI_SHOT") ?? "") != "";
    ctx.opened = capture_window ? sys.open_headless(w, h, 64) : sys.open(name, w, h);
    if !ctx.opened { eprintln("ui: cannot open a window: no display found"); ctx.ending = true; return; }
    if theme.dark { sys.set_dark(true); }
    if !ctx.motion_override && sys.reduced_motion() { reduce_motion(); }
    if !ctx.contrast_override && sys.high_contrast() { high_contrast(); }
}

/** A window that is only memory, for tests: `scale` 64 is 100%. */
def headless(w: long, h: long, scale = 64) -> void {
    if ctx.offscreen { return; }
    capture_window = (env.get("UI_SHOT") ?? "") != "";
    ctx.opened = sys.open_headless(w, h, scale);
}
/** True when the last frame() had nothing to do (only in a headless window). */
def idle() -> bool { ctx.idling }

def set_title(name: str) -> void { sys.set_title(name); }
def open_url(url: str) -> void { sys.open_url(url); }
/** End: the next frame() closes the window and returns false. */
def quit() -> void { ctx.ending = true; }
/** Draw another frame right after this one, for animation. */
def redraw() -> void { ctx.again = true; }
/** True in the frame after the user tried to close the window; asking keeps the
window open, until quit(). */
def close_asked() -> bool { ctx.keep_open = true; ctx.asked_to_close }
/** What draws the window, for people to read. */
def backend() -> str { sys.backend() }
def frames_drawn() -> long { ctx.frames }

/** The window's size in logical pixels. */
def width() -> long { sys.width() * 64 / ctx.zoom }
def height() -> long { sys.height() * 64 / ctx.zoom }

/** Seconds since the program started. Reading it keeps the window animating. */
def time() -> float { ctx.again = true; ctx.clock as float / 1000000.0 }
/** Seconds since the last frame, at most a tenth. */
def dt() -> float { ctx.again = true; ctx.pass_dt as float / 1000000.0 }

/** True once every `ms` milliseconds; the window wakes up for it. */
def every(ms: long) -> bool {
    let s = tree.slot(tree.cell(K_TIMER, -1));
    if s.t == 0 { s.t = ctx.clock + ms * 1000; }
    let due = ctx.clock >= s.t;
    if due { s.t = max(s.t + ms * 1000, ctx.clock + ms * 500); }
    wake(s.t);
    due
}

def wake(t: long) -> void { if ctx.wake_at == 0 || t < ctx.wake_at { ctx.wake_at = t; } }

// Logical pixels to whole device pixels, in 26.6.
def px(v: long) -> long { (v * ctx.zoom + 32) >> 6 << 6 }
// The same for a border: never less than a pixel.
def hair(v: long) -> long { v <= 0 ? 0 : max(v * ctx.zoom >> 6 << 6, 64) }

/** The heart of a program: `while ui.frame() { .. describe the window .. }`. Shows
what was described, waits until there is a reason to describe it again, and takes the
input. False when the window was closed. */
def frame() -> bool {
    if ctx.offscreen { return false }
    if !ctx.opened && !ctx.ending { window("", 960, 640); }
    if ctx.describing {
        ctx.describing = false;
        if finish_pass() { start(); mark_hover(); sys.set_cursor(ctx.display.cursor); return true }
        access.sync(ctx.focus_id, ctx.modal_floor);
        tree.placed();
        // With input already waiting, defer presenting until the description settles.
        if ev.waiting() == ev.NONE || sys.now() - ctx.presented > 60000 { give(); }
    }
    let rest = false;
    while true {
        if ctx.ending {
            sys.close();
            ctx.opened = false;
            return false
        }
        sys.pump();
        // UI_SHOT=file.png: a picture of the program one second in, and done
        if capture_window && sys.now() > 1000000 {
            screenshot(env.get("UI_SHOT") ?? "");
            ctx.ending = true;
        }
        else if !sys.alive() { ctx.ending = true; }
        else if ev.waiting() != ev.NONE { break }
        else if ctx.again || draw.scrolling() { pace(); break }
        else if draw.moving() { pace(); show(); if sys.is_headless() { break } }
        else {
            let now = sys.now();
            if ctx.wake_at > 0 && now >= ctx.wake_at { break }
            if sys.is_headless() {
                sys.advance_clock(16000);
                rest = true;
                break
            } else {
                let t = ctx.wake_at > 0 ? (ctx.wake_at - now) / 1000 + 1 : 10000;
                if ctx.typing && !ctx.still {
                    // the caret's next change
                    let phase = max(now - caret_time(), 0) % 1060000;
                    t = min(t, (phase < 580000 ? 580000 - phase : 1060000 - phase) / 1000 + 1);
                }
                sys.wait(max(t, 1));
                if ctx.typing && !ctx.still && ev.waiting() == ev.NONE { show(); }
            }
        }
    }
    start();
    ctx.idling = rest;
    take_window_input();
    sys.set_cursor(ctx.display.cursor);
    true
}

/** Limit animation to `fps` frames per second. Zero follows the display,
or targets 60 Hz with a software renderer. Input always wakes the window. */
def frame_rate(fps: long) -> void { ctx.frame_interval = fps > 0 ? 1000000 / min(fps, 1000) : 0; }

def pace() -> void {
    if sys.is_headless() { sys.advance_clock(16000); return; }
    if ctx.frame_interval == 0 && sys.on_web() { sys.wait(-1); return; }
    let interval = ctx.frame_interval > 0 ? ctx.frame_interval : sys.vsync() ? 0 : 16667;
    if interval == 0 { return; }
    // Carry fractional milliseconds across frames. Restart after input wakes
    // us early or a whole frame was missed; never spin or replay missed ticks.
    if ctx.frame_due == 0 || ctx.drawn_at < ctx.frame_due || ctx.drawn_at - ctx.frame_due >= interval { ctx.frame_due = ctx.drawn_at; }
    ctx.frame_due += interval;
    let left = ctx.frame_due - sys.now();
    if left > 0 { sys.wait((left + 999) / 1000); }
}

// Record a window or surface description. True requests another pass.
// Only frame() publishes accessibility data and presents to a window.
def finish_pass() -> bool {
    while tree.depth() > 0 { tree.up(); }
    toasts();
    if tree.crowded() || draw.commands_full() {
        if draw.commands_full() { draw.commands_grow(); }
        return true
    }
    if ctx.settle { ctx.settle = false; return true }
    draw.colours(theme.text, theme.accent, theme.faint, theme.dark);
    draw.inherit(theme.size * ctx.zoom);
    flow.run(sys.width() * 64, sys.height() * 64, px(8), ctx.still);
    if flow.stale() && !ctx.restless { ctx.restless = true; return true }
    ctx.restless = false;
    resolve_focus();
    if ctx.offscreen { resolve_capture(); }
    paint_boxes();
    false
}

// Draw the same description again, a little later.
def show() -> void {
    // A caret, a hover or an opening layer changes paint, not layout.
    paint_boxes();
    give();
}

def paint_boxes() -> void {
    let now = sys.now();
    let step = ctx.was_moving ? max(min(now - ctx.drawn_at, 40000), 0) : 16000;
    ctx.drawn_at = now;
    let tries = 0;
    while tries < 8 {
        tries++;
        paint.begin();
        draw.look(ctx.zoom, sys.width() * 64, sys.height() * 64, now, step, ctx.press_id, ctx.focus_id, ctx.focus_ring, ctx.bar_id);
        draw.lift(ctx.dropping ? 0 : ctx.carrier, ctx.mx - ctx.press_x, ctx.my - ctx.press_y);
        draw.tree();
        step = 0;
        if paint.overflow() { paint.grow(); }
        else if font.atlas_reset() || paint.image_reset() { ctx.again = ctx.again || ctx.images_used; }
        else { tries = 8; }
    }
    ctx.was_moving = draw.moving();
    ctx.glyph_epoch = font.atlas_generation();
}

def give() -> void {
    let c = theme.bg & 0xffffff;
    sys.present(c);
    ctx.presented = sys.now();
    ctx.frames++;
}

// Begin a description: the window's own box, a column that scrolls when it is full.
def start() -> void {
    tree.sweep();
    tree.begin();
    draw.commands_begin();
    ctx.describing = true;
    ctx.again = false;
    ctx.idling = false;
    ctx.wake_at = 0;
    ctx.latest = 0;
    ctx.modal_count = 0;
    ctx.images_used = false;
    ctx.image_epoch = paint.image_generation();
    ctx.texture_context = -1;
    while len(ctx.inputs) { ctx.inputs.pop(); }
    ctx.asked_to_close = false;
    clear_input();
    let now = sys.now();
    ctx.pass_dt = max(min(now - ctx.clock, 100000), 0);
    ctx.clock = now;
    let root = tree.make(0, 0);
    let b = tree.box(root);
    b.dir = tree.COLUMN as u8;
    b.cross = STRETCH as u8;
    b.gap = px(ctx.page_gap) as i32;
    pad_box(b, ctx.page_pad, ctx.page_pad, ctx.page_pad, ctx.page_pad);
    b.flags = tree.SCROLL_Y as u32;
    tree.down(root);
}

// ------------------------------------------------------------------- input ----

def clear_input() -> void {
    ctx.click_id = 0;
    ctx.right_down = false;
    ctx.down_now = false;
    ctx.up_id = 0;
    ctx.submit_id = 0;
    ctx.key_vk = 0;
    ctx.text_cp = 0;
    ctx.pasted = false;
    ctx.escape = false;
    if ctx.dropping { put_back(); }
}

def put_back() -> void { ctx.carried = -1; ctx.carrier = 0; ctx.dropping = false; }

/** The pointer in logical pixels, and how far it moved since the button went down. */
def pointer_x() -> long { ctx.mx / max(ctx.zoom, 1) }
def pointer_y() -> long { ctx.my / max(ctx.zoom, 1) }
def dragged_x() -> long { ctx.press_id == 0 ? 0 : (ctx.mx - ctx.press_x) / ctx.zoom }
def dragged_y() -> long { ctx.press_id == 0 ? 0 : (ctx.my - ctx.press_y) / ctx.zoom }

// The box of the last frame under the pointer, or -1.
def hit() -> long { hit_at(ctx.mx >> 6, ctx.my >> 6, true) }

def hit_at(x: long, y: long, old: bool) -> long {
    let best = -1;
    let level = -1;
    let count = old ? tree.old_count() : tree.count();
    for i in 0..count {
        let b = old ? tree.old(i) : tree.box(i);
        if b.z < level || b.flags & tree.NO_HIT != 0 || x < b.vx0 || x >= b.vx1 || y < b.vy0 || y >= b.vy1 { continue }
        if b.kind == K_TEXTURE && !texture_hit(b, x, y) { continue }
        best = i;
        level = b.z as long;
    }
    best
}

// Match the rounded corners of the sampled rectangle, not its clipped subset.
def texture_hit(b: tree.Box, x: long, y: long) -> bool {
    let w = b.w as long;
    let h = b.h as long;
    let px = x * 64 + 32 - b.x as long;
    let py = y * 64 + 32 - b.ih as long;
    let left = px < w / 2;
    let r = py < h / 2 ? (left ? b.r0 : b.r1) : (left ? b.r3 : b.r2);
    let radius = min(r as long, min(w, h) / 2);
    let dx = max(0, radius - min(px, w - px));
    let dy = max(0, radius - min(py, h - py));
    dx * dx + dy * dy <= radius * radius
}

// Everything the pointer is in, out to the window; a popup is inside its anchor.
def mark_hover() -> void {
    let i = hit();
    let shape = -1;
    while i >= 0 {
        let b = tree.old(i);
        let s = tree.slot(tree.find(b.id));
        if s.hover < tree.pass() - 1 { s.since = ctx.clock; }
        s.hover = tree.pass();
        if shape < 0 && b.cursor > 0 { shape = b.cursor as long; }
        i = b.parent >= 0 ? b.parent as long : b.anchor as long;
    }
    if ctx.bar_id != 0 { shape = 0; }
    else if ctx.carrier != 0 { shape = MOVE; }
    else if ctx.press_id != 0 && ctx.press_cursor > 0 { shape = ctx.press_cursor; }
    ctx.display.cursor = shape < 0 ? 0 : shape;
}

def hovering(id: long) -> bool { tree.slot(tree.find(id)).hover == tree.pass() }

// The nearest box from i outwards with one of `flags`, inside the same layer.
def nearest(i: long, flags: long) -> long {
    let k = i;
    while k >= 0 {
        let b = tree.old(k);
        if b.flags & flags != 0 { return b.flags & tree.DISABLED != 0 ? -1 : k }
        k = b.parent as long;
    };
    -1
}

// A surface queues only widget input. Window-system events, in particular a
// resize of the presentation buffers, belong to the native loop alone.
def take_surface_input() -> void {
    let moved = false;
    while ev.next() {
        let k = ev.kind();
        if input_edge(k) { finish_input(true, moved); return; }
        if k == ev.MOVE || k == ev.WHEEL { moved = true; }
    }
    finish_input(false, moved);
}

def take_window_input() -> void {
    let any = false;
    let moved = false;
    while ev.next() {
        let k = ev.kind();
        if k == ev.RESIZE { ctx.zoom = max(ev.c(), 16); sys.resized(ev.a(), ev.b(), ctx.zoom); }
        else if k == ev.ACCESS {
            access_event((ev.a() & 0xffffffff) | (ev.b() << 32), ev.c() == 1);
            any = true;
            break
        }
        else if k == ev.CLOSE { ctx.asked_to_close = true; if !ctx.keep_open { ctx.ending = true; } any = true; break }
        else if k == ev.EXPOSE { paint.soft_forget(); }
        else if k == ev.DROP { any = true; }
        else if input_edge(k) { any = true; break }
        else if k == ev.MOVE || k == ev.WHEEL { moved = true; }
    }
    finish_input(any, moved);
}

// One button or key edge, text commit or paste ends this pass's input.
def input_edge(k: long) -> bool {
    if k == ev.MOVE { ctx.mx = ev.a() * 64 + 32; ctx.my = ev.b() * 64 + 32; drag_bar(); }
    else if k == ev.WHEEL { ctx.mx = ev.a() * 64 + 32; ctx.my = ev.b() * 64 + 32; wheel(ev.c(), ev.d()); }
    else if k == ev.FOCUS && ev.a() != 0 { ctx.blurred = false; }
    else if k == ev.FOCUS && ev.a() == 0 {
        ctx.press_id = 0;
        ctx.mouse = 0;
        ctx.bar_id = 0;
        ctx.mods = 0;
        put_back();
        if ctx.offscreen {
            ctx.blurred = true;
            focus_nothing();
            ctx.mx = -64000;
            ctx.my = -64000;
            ctx.click_last = 0;
        }
    }
    else if k == ev.BUTTON { button_event(ev.c(), ev.d() != 0); return true }
    else if ctx.blurred { return false }
    else if k == ev.KEY {
        ctx.mods = ev.c();
        if ev.b() != 0 { key_event(ev.a(), ev.c(), ev.d() != 0); return true }
    }
    else if k == ev.TEXT { if ev.a() >= 32 && ev.a() != 127 { ctx.text_cp = ev.a(); return true } }
    else if k == ev.PASTE { ctx.pasted = true; return true }
    false
}

def finish_input(any: bool, moved: bool) -> void {
    mark_hover();
    ctx.settle = any || (moved && (ctx.press_id != 0 || ctx.asks_hover));
    ctx.asks_hover = false;
}

// Accessibility requests are resolved against what was actually on screen,
// just like clicks. Neither a disabled control nor a covered one can act.
def access_event(id: long, activate: bool) -> void {
    for i in 0..tree.old_count() {
        let b = tree.old(i);
        if b.id == id && b.z >= ctx.modal_floor && b.flags & (tree.FOCUS | tree.DISABLED) == tree.FOCUS {
            set_focus(id, b.flags & tree.TYPING != 0, true);
            reveal(i);
            if activate && !ctx.typing { ctx.click_id = id; ctx.clicks = 1; }
            return;
        }
    }
}

def button_event(which: long, down: bool) -> void {
    ctx.mx = ev.a() * 64 + 32;
    ctx.my = ev.b() * 64 + 32;
    let at = hit();
    if which == ev.LEFT && down {
        ctx.blurred = false;
        ctx.mouse = ctx.mouse | ev.LEFT;
        ctx.down_now = true;
        if start_bar(at) { return; }
        let i = nearest(at, tree.CLICK | tree.TYPING);
        ctx.press_id = i < 0 ? 0 : tree.old(i).id;
        ctx.press_cursor = i < 0 ? 0 : tree.old(i).cursor as long;
        ctx.press_x = ctx.mx;
        ctx.press_y = ctx.my;
        let now = sys.now();
        ctx.clicks = ctx.press_id != 0 && ctx.press_id == ctx.click_last && now - ctx.click_time < 400000 ? ctx.clicks + 1 : 1;
        ctx.click_last = ctx.press_id;
        ctx.click_time = now;
        let f = nearest(at, tree.FOCUS);
        set_focus(f < 0 ? 0 : tree.old(f).id, f >= 0 && tree.old(f).flags & tree.TYPING != 0, false);
    } else if which == ev.LEFT {
        ctx.mouse = ctx.mouse & ~ev.LEFT;
        ctx.bar_id = 0;
        let i = nearest(at, tree.CLICK | tree.TYPING);
        if ctx.carrier != 0 { ctx.dropping = true; }
        else if i >= 0 && ctx.press_id != 0 && tree.old(i).id == ctx.press_id { ctx.click_id = ctx.press_id; }
        ctx.up_id = ctx.press_id;
        ctx.press_id = 0;
    } else if which == ev.RIGHT && down { ctx.right_down = true; ctx.down_now = true; }
}

def set_focus(id: long, types: bool, by_key: bool) -> void {
    if ctx.blurred && id != 0 { return; }
    ctx.focus_id = id;
    ctx.typing = types;
    ctx.focus_ring = by_key;
    if !types { sys.type_at(0, 0, 0, 0); }
}
/** Take the keyboard focus from whatever has it. */
def focus_nothing() -> void { set_focus(0, false, false); }

def caret_time() -> long { ctx.focus_id == 0 ? 0 : tree.slot(tree.find(ctx.focus_id)).t }

def key_event(vk: long, m: long, repeat: bool) -> void {
    if vk == 0x09 && m & (ev.CTRL | ev.ALT) == 0 { step_focus(m & ev.SHIFT != 0 ? -1 : 1); return; }
    ctx.key_vk = vk;
    ctx.key_mods = m;
    ctx.key_repeat = repeat;
    if ctx.focus_id != 0 && vk >= 0x21 && vk <= 0x28 { ctx.focus_ring = true; }
    if vk == 0x1b { if ctx.carrier != 0 { put_back(); ctx.press_id = 0; } else { ctx.escape = true; } }
    if ctx.focus_id != 0 && !ctx.typing && (vk == 0x0d || vk == 0x20) && !repeat && m == 0 { ctx.click_id = ctx.focus_id; ctx.clicks = 1; ctx.focus_ring = true; ctx.key_vk = 0; }
    if ctx.typing && vk == 0x0d { ctx.submit_id = ctx.focus_id; }
    if !ctx.typing && ctx.focus_id == 0 && ctx.modal_floor == 0 { scroll_key(vk); }
}

def focusable(b: tree.Box) -> bool {
    b.z >= ctx.modal_floor && b.flags & (tree.FOCUS | tree.DISABLED) == tree.FOCUS && access.tab_stop(b)
}

// A pointer may leave the rectangle, but a removed or disabled control and
// one behind a newly opened modal must no longer own the forwarding path.
def resolve_capture() -> void {
    let id = ctx.bar_id != 0 ? ctx.bar_id : ctx.press_id;
    if id == 0 { return; }
    for i in 0..tree.count() {
        let b = tree.box(i);
        if b.id == id && b.z >= ctx.modal_floor && b.flags & tree.DISABLED == 0 { return; }
    }
    ctx.press_id = 0;
    ctx.bar_id = 0;
    ctx.mouse = 0;
    put_back();
}

// Reconcile after inheritance: a whole disabled subtree is unavailable.
// Nested dialogs restore their own opener, not the first button on the page.
def resolve_focus() -> void {
    ctx.modal_floor = 0;
    for i in 0..tree.layers() {
        let layer = tree.box(tree.layer_at(i));
        if layer.flags & tree.MODAL != 0 { ctx.modal_floor = layer.z as long; }
    }
    let target = ctx.modal_count < ctx.last_modals ? ctx.openers[ctx.modal_count] : ctx.focus_id;
    ctx.last_modals = ctx.modal_count;
    ctx.saved_openers = ctx.modal_count;
    if ctx.blurred || (target == 0 && ctx.modal_floor == 0 && ctx.focus_id == 0) { return; }
    let first = -1;
    for i in 0..tree.count() {
        let b = tree.box(i);
        // A pointer press focuses a tab before release selects it. Only Tab
        // traversal skips the other members of a roving group.
        if b.z < ctx.modal_floor || b.flags & (tree.FOCUS | tree.DISABLED) != tree.FOCUS { continue }
        if b.id == target {
            if target != ctx.focus_id { set_focus(target, b.flags & tree.TYPING != 0, true); ctx.again = true; }
            return;
        }
        if first < 0 && focusable(b) { first = i; }
    }
    if ctx.modal_floor > 0 && first >= 0 {
        let b = tree.box(first);
        set_focus(b.id, b.flags & tree.TYPING != 0, true);
        ctx.again = true;
    } else if ctx.focus_id != 0 { focus_nothing(); }
}

// Tab: the next element that takes the focus, in the top-most dialog.
def step_focus(by: long) -> void {
    let n = tree.old_count();
    let from = -1;
    for i in 0..n { if tree.old(i).id == ctx.focus_id { from = i; break } }
    if from < 0 { from = by > 0 ? -1 : n; }
    for k in 1..n + 1 {
        let i = (from + by * k + n * 2) % n;
        let b = tree.old(i);
        if focusable(b) {
            set_focus(b.id, b.flags & tree.TYPING != 0, true);
            if ctx.typing { let s = tree.slot(tree.find(b.id)); s.mark = 0 as i32; s.caret = 0x7fffffff as i32; s.t = ctx.clock; }
            reveal(i);
            return;
        }
    }
}

// Scroll everything around old box i until it shows.
def reveal(i: long) -> void {
    let b = tree.old(i);
    let y0 = b.y as long;
    let y1 = y0 + b.h as long;
    let k = b.parent as long;
    while k >= 0 {
        let p = tree.old(k);
        if p.flags & tree.SCROLL_Y != 0 {
            let s = tree.slot(tree.find(p.id));
            let gap = px(12);
            if y0 - gap < p.y { s.ty = max(s.sy as long + y0 - gap - p.y as long, 0) as i32; }
            else if y1 + gap > p.y as long + p.h as long { s.ty = (s.sy as long + y1 + gap - p.y as long - p.h as long) as i32; }
        }
        k = p.parent as long;
    }
}

// The wheel scrolls the innermost thing under the pointer that can still move.
def wheel(dx: long, dy: long) -> void {
    let i = hit();
    let x = dx * ctx.zoom / 64;
    let y = dy * ctx.zoom / 64;
    if ctx.mods & ev.SHIFT != 0 && x == 0 { x = y; y = 0; }
    while i >= 0 {
        let b = tree.old(i);
        let s = tree.slot(tree.find(b.id));
        if y != 0 && b.flags & tree.SCROLL_Y != 0 {
            let to = flow.limit_scroll(s.ty as long + y, b.ch as long, b.h as long);
            if to != s.ty { s.ty = to as i32; ctx.again = true; return; }
        }
        if x != 0 && b.flags & tree.SCROLL_X != 0 {
            let to = flow.limit_scroll(s.tx as long + x, b.cw as long, b.w as long);
            if to != s.tx { s.tx = to as i32; ctx.again = true; return; }
        }
        if b.flags & tree.MODAL != 0 { return; }
        i = b.parent as long;
    }
}

def scroll_key(vk: long) -> void {
    if tree.old_count() == 0 { return; }
    let b = tree.old(0);
    let s = tree.slot(tree.find(b.id));
    let page = b.h as long * 9 / 10;
    let by = vk == 0x21 ? -page : vk == 0x22 ? page : vk == 0x26 ? -px(48) : vk == 0x28 ? px(48) : vk == 0x24 ? -0x3fffffff : vk == 0x23 ? 0x3fffffff : 0;
    if by != 0 { s.ty = flow.limit_scroll(s.ty as long + by, b.ch as long, b.h as long) as i32; ctx.again = true; }
}

// Pressing on a scroll bar takes hold of it, and jumps when that was off the thumb.
def start_bar(at: long) -> bool {
    let i = at;
    while i >= 0 {
        let b = tree.old(i);
        let near = px(12);
        if b.flags & tree.SCROLL_Y != 0 && b.ch > b.h + 64 && ctx.mx > b.x as long + b.w as long - near { ctx.bar_side = false; ctx.bar_id = b.id; }
        else if b.flags & tree.SCROLL_X != 0 && b.cw > b.w + 64 && ctx.my > b.y as long + b.h as long - near { ctx.bar_side = true; ctx.bar_id = b.id; }
        if ctx.bar_id != 0 { ctx.bar_from = -1; drag_bar(); return true }
        i = b.parent as long;
    }
    false
}

def drag_bar() -> void {
    if ctx.bar_id == 0 { return; }
    for i in 0..tree.old_count() {
        let b = tree.old(i);
        if b.id == ctx.bar_id {
            let s = tree.slot(tree.find(b.id));
            let view = ctx.bar_side ? b.w as long : b.h as long;
            let all = ctx.bar_side ? b.cw as long : b.ch as long;
            let gap = px(3);
            let track = view - gap * 2;
            let size = max(track * view / max(all, 1), 28 * ctx.zoom);
            let p = (ctx.bar_side ? ctx.mx - b.x as long : ctx.my - b.y as long) - gap;
            let now = (track - size) * (ctx.bar_side ? s.sx as long : s.sy as long) / max(all - view, 1);
            if ctx.bar_from < 0 { ctx.bar_from = p >= now && p < now + size ? p - now : size / 2; }
            let to = flow.limit_scroll((p - ctx.bar_from) * (all - view) / max(track - size, 1), all, view);
            if ctx.bar_side { s.tx = to as i32; s.sx = s.tx; } else { s.ty = to as i32; s.sy = s.ty; }
            ctx.again = true;
            return;
        }
    }
    ctx.bar_id = 0;
}

/** True when this key was just pressed: "ctrl+s", "escape", "f5", "shift+delete", "?".
On a Mac, ctrl is the command key. Keys a text field needs do not count while the
focus is in one. */
def key(combo: str) -> bool {
    if (ctx.key_vk == 0 && ctx.text_cp == 0) || tree.box(tree.top()).z < ctx.modal_floor { return false }
    let m = 0;
    let from = 0;
    for i in 0..len(combo) {
        if combo[i] == '+' && i > from {
            let c = combo[from];
            m = m | (c == 'c' ? ev.CTRL : c == 'a' ? ev.ALT : c == 's' && combo[from + 1] == 'h' ? ev.SHIFT : ev.SUPER);
            from = i + 1;
        }
    }
    let vk = key_code(combo, from);
    if vk == 0 { return false }
    if ctx.typing {
        // these are the field's
        if m & (ev.CTRL | ev.ALT | ev.SUPER) == 0 && vk != 0x1b && !(vk >= 0x70 && vk <= 0x7b) { return false }
        if m == ev.CTRL && (vk == 'A' || vk == 'C' || vk == 'X' || vk == 'V' || vk == 'Z' || vk == 'Y') { return false }
    }
    if vk < 0 { return ctx.text_cp == -vk }
    ctx.key_vk == vk && ctx.key_mods & 15 == m
}

// The virtual-key code of combo[from:], or minus a character that has to be typed.
def key_code(s: str, from: long) -> long {
    let n = len(s) - from;
    if n < 1 { return 0 }
    if n == 1 {
        let c = s[from] as long;
        if c >= 'a' && c <= 'z' { return c - 32 }
        if c >= '0' && c <= '9' { return c }
        if c == ' ' { return 0x20 }
        return -c
    }
    let a = s[from] as long;
    let b = s[from + 1] as long;
    if a == 'f' && b >= '1' && b <= '9' { return 0x6f + (n == 2 ? b - '0' : (b - '0') * 10 + s[from + 2] as long - '0') }
    if a == 'e' { return b == 's' ? 0x1b : n >= 3 && b == 'n' && s[from + 2] == 't' ? 0x0d : 0x23 }
    if a == 's' { return 0x20 }
    if a == 't' { return 0x09 }
    if a == 'l' { return 0x25 }
    if a == 'u' { return 0x26 }
    if a == 'r' { return 0x27 }
    if a == 'd' { return b == 'o' ? 0x28 : 0x2e }
    if a == 'b' { return 0x08 }
    if a == 'h' { return 0x24 }
    if a == 'p' && n > 5 { return s[from + 4] == 'u' ? 0x21 : 0x22 }
    0
}

/** Put text on the clipboard. */
def copy(s: str) -> void { if len(s) > 0 { let t = s; let p: *long = ptr_from(ptr_addr(&t)); sys.copy(*p + 8, len(t)); } }

/** Local paths from files dropped onto the window since the last call; consumes them. */
def dropped_files() -> [str] { sys.dropped_files() }

// ---------------------------------------------------------------- elements ----

/** The element made last: after `name = ui.input(name)`, the input. */
def last() -> El { El(ctx.latest) }

def the(e: El) -> tree.Box { tree.box(e as long) }
def flag(b: tree.Box, f: long) -> void { b.flags = (b.flags | f) as u32; }
def slot_of(b: tree.Box) -> tree.Slot { tree.slot(b.slot as long) }

// As wide as its content in a column, and in the middle of a row.
def settle_control(b: tree.Box) -> void { b.own = (b.parent >= 0 && tree.box(b.parent as long).dir == tree.ROW ? CENTER : START) as u8; }
def snug(e: El) -> El { settle_control(the(e)); e }
// the accent as a colour for text
def accent_ink() -> long { ctx.contrast ? theme.text : theme.dark ? lerp(theme.accent, 0xffffffff, 24) : lerp(theme.accent, 0xff000000, 38) }

def pad_box(b: tree.Box, l: long, t: long, r: long, d: long) -> void {
    b.pl = px(l) as i32;
    b.pt = px(t) as i32;
    b.pr = px(r) as i32;
    b.pb = px(d) as i32;
}

def round_box(b: tree.Box, r: long) -> void {
    let v = max(min(px(r), 65535), 0) as u16;
    b.r0 = v;
    b.r1 = v;
    b.r2 = v;
    b.r3 = v;
}

// ---------------------------------------------------------------- styling ----

/** Space between children. */
def (e: El) gap(v: long) -> El { let b = the(e); b.gap = px(v) as i32; e }
/** Space inside the edges: all round, or across and down. */
def (e: El) pad(x: long, y = -1) -> El { let v = y < 0 ? x : y; pad_box(the(e), x, v, x, v); e }
def (e: El) pad_each(left: long, top: long, right: long, bottom: long) -> El { pad_box(the(e), left, top, right, bottom); e }

def (e: El) w(v: long) -> El { let b = the(e); b.mw = tree.FIXED as u8; b.sw = px(v) as i32; e }
def (e: El) h(v: long) -> El { let b = the(e); b.mh = tree.FIXED as u8; b.sh = px(v) as i32; e }
def (e: El) min_w(v: long) -> El { let b = the(e); b.minw = px(v) as i32; e }
def (e: El) max_w(v: long) -> El { let b = the(e); b.maxw = px(v) as i32; e }
def (e: El) min_h(v: long) -> El { let b = the(e); b.minh = px(v) as i32; e }
def (e: El) max_h(v: long) -> El { let b = the(e); b.maxh = px(v) as i32; e }
/** Percent of the container's width, or height. */
def (e: El) part_w(v: long) -> El { let b = the(e); b.mw = tree.PERCENT as u8; b.sw = v as i32; e }
def (e: El) part_h(v: long) -> El { let b = the(e); b.mh = tree.PERCENT as u8; b.sh = v as i32; e }
/** Take the width the container has left (share it by weight in a row). */
def (e: El) wide(v = 1) -> El { let b = the(e); b.mw = tree.GROW as u8; b.sw = v as i32; e }
def (e: El) tall(v = 1) -> El { let b = the(e); b.mh = tree.GROW as u8; b.sh = v as i32; e }
/** Take the room that is left along the container: width in a row, else height. */
def (e: El) grow(v = 1) -> El {
    let b = the(e);
    if b.parent >= 0 && tree.box(b.parent as long).dir == tree.ROW { return e.wide(v) }
    if b.parent >= 0 && tree.box(b.parent as long).dir != tree.COLUMN { e.wide(v); }
    e.tall(v)
}

/** Centre the content, both ways; for text, its lines. */
def (e: El) center() -> El { let b = the(e); b.main = CENTER as u8; b.cross = CENTER as u8; b.talign = CENTER as u8; e }
/** Where children go across the container: START, CENTER, END or STRETCH. */
def (e: El) items(v: long) -> El { let b = the(e); if b.dir == tree.STACK { b.main = v as u8; } b.cross = v as u8; b.talign = (v == STRETCH ? START : v) as u8; e }
/** Where children go along the container: START, CENTER or END. */
def (e: El) pack(v: long) -> El { let b = the(e); b.main = v as u8; e }
/** Spread the children out, first and last at the edges. */
def (e: El) between() -> El { let b = the(e); b.main = tree.BETWEEN as u8; e }
/** Where this element goes across its container. */
def (e: El) align(v: long) -> El { let b = the(e); b.own = v as u8; e }
/** Let a row's children continue on the next line. */
def (e: El) wrap() -> El { flag(the(e), tree.WRAP); e }
/** Out of the flow: at x, y in the container, or from its far edges when negative. */
def (e: El) at(x: long, y: long) -> El {
    let b = the(e);
    flag(b, tree.FLOAT);
    b.ax = (x < 0 ? min(px(x), -64) : px(x)) as i32;
    b.ay = (y < 0 ? min(px(y), -64) : px(y)) as i32;
    e
}

def (e: El) bg(c: long) -> El { let b = the(e); b.bg = draw.ink(c) as u32; b.bg2 = 0 as u32; e }
/** From one colour to another, down or across. */
def (e: El) gradient(from: long, to: long, across = false) -> El {
    let b = the(e);
    b.bg = draw.ink(from) as u32;
    b.bg2 = draw.ink(to) as u32;
    b.z8 = (across ? 1 : 0) as u16;
    e
}
/** The colour of the text and icons inside. */
def (e: El) color(c: long) -> El { let b = the(e); b.fg = draw.ink(c) as u32; e }
def (e: El) muted() -> El { e.color(theme.muted) }
def (e: El) faint() -> El { e.color(theme.faint) }
def (e: El) border(c = -1, width = 1) -> El {
    let b = the(e);
    b.bc = draw.ink(c < 0 ? theme.border : c) as u32;
    b.bw = hair(width) as u16;
    e
}
def (e: El) round(r = 8) -> El { round_box(the(e), r); e }
def (e: El) round_each(tl: long, tr: long, br: long, bl: long) -> El {
    let b = the(e);
    b.r0 = px(tl) as u16;
    b.r1 = px(tr) as u16;
    b.r2 = px(br) as u16;
    b.r3 = px(bl) as u16;
    e
}
def (e: El) circle() -> El { round_box(the(e), 999); e }
/** How far it floats above the page: 1 a button, 2 a card, 3 a menu. */
def (e: El) shadow(level = 2) -> El { let b = the(e); b.shadow = level as u8; e }
def (e: El) opacity(percent: long) -> El { let b = the(e); b.opacity = (max(min(percent, 100), 0) * 255 / 100) as u8; e }
/** Cut off what sticks out. */
def (e: El) clip() -> El { flag(the(e), tree.CLIP); e }
/** The background while the pointer is on it. */
def (e: El) hover(c = -1) -> El {
    let b = the(e);
    flag(b, tree.HOVER);
    let over = draw.ink(c < 0 ? theme.hover : c);
    b.bgh = (over >>> 24 == 255 || b.bg == 0 ? over : draw.mix(b.bg as long, over | 0xff000000, (over >>> 24) * 4)) as u32;
    e
}
def (e: El) cursor(c: long) -> El { let b = the(e); b.cursor = c as u8; e }

/** Font size in logical pixels. */
def (e: El) size(v: long) -> El { let b = the(e); b.size = (v * ctx.zoom) as i32; e }
/** The distance between lines. */
def (e: El) leading(v: long) -> El { let b = the(e); b.lh = px(v) as u16; e }
def (e: El) medium() -> El { let b = the(e); b.face = font.medium() as u8; e }
def (e: El) bold() -> El { let b = the(e); b.face = font.semibold() as u8; e }
def (e: El) mono() -> El { let b = the(e); b.face = font.mono() as u8; e }
/** Noto Serif SemiCondensed Bold for display text. As with mono, the last face wins. */
def (e: El) serif() -> El { let b = the(e); b.face = font.serif() as u8; e }
/** Nunito ExtraBold, a rounded display face. */
def (e: El) rounded() -> El { let b = the(e); b.face = font.rounded() as u8; e }
def (e: El) italic() -> El { flag(the(e), tree.ITALIC); e }
def (e: El) underline() -> El { flag(the(e), tree.UNDERLINE); e }
def (e: El) strike(on = true) -> El { if on { flag(the(e), tree.STRIKE); } e }
/** One line, cut short with an ellipsis when there is no room. */
def (e: El) truncate() -> El { flag(the(e), tree.ELLIPSIS); e }
def (e: El) nowrap() -> El { flag(the(e), tree.NO_WRAP); e }

/** Not available now: dimmed, and deaf to input. */
def (e: El) disabled(yes = true) -> El {
    if yes { let b = the(e); flag(b, tree.DISABLED); if ctx.click_id == b.id { ctx.click_id = 0; } }
    e
}

/** Paint this element and its children without intercepting pointer input.
For decorative overlays; does not disable keyboard focus or affect popups. */
def (e: El) pass_through() -> El { flag(the(e), tree.NO_HIT); e }

// ----------------------------------------------------------------- asking ----

/** True in the frame it was clicked (or chosen with Enter or Space). Any element can
be asked, and becomes clickable by that. */
def (e: El) clicked() -> bool {
    let b = the(e);
    flag(b, tree.CLICK | tree.FOCUS);
    if b.role == 0 || b.role == access.TEXT || b.role == access.GROUP { b.role = access.BUTTON as u8; }
    if b.cursor == 0 { b.cursor = HAND as u8; }
    b.flags & tree.DISABLED == 0 && ctx.click_id == b.id
}
def (e: El) double_clicked() -> bool { e.clicked() && ctx.clicks % 2 == 0 }
/** The right button went down on it. */
def (e: El) right_clicked() -> bool { ctx.right_down && e.hovered() }
/** The pointer is on it or in it. */
def (e: El) hovered() -> bool { ctx.asks_hover = true; let s = slot_of(the(e)); s.hover == tree.pass() }
/** The button is being held down on it; with dragged_x() and dragged_y(), a drag. */
def (e: El) pressed() -> bool { let b = the(e); flag(b, tree.CLICK); ctx.press_id == b.id }
/** Let the user drag it somewhere; `value` says what it is to whatever it is dropped on. */
def (e: El) drag(value: long) -> El {
    let b = the(e);
    flag(b, tree.CLICK);
    if b.cursor == 0 { b.cursor = HAND as u8; }
    if ctx.press_id == b.id && ctx.carrier == 0 && max(abs(ctx.mx - ctx.press_x), abs(ctx.my - ctx.press_y)) > 4 * ctx.zoom { ctx.carrier = b.id; ctx.carried = value; ctx.again = true; }
    e
}
/** The value of what was let go over it just now, or -1. The innermost taker gets it. */
def (e: El) dropped() -> long {
    let over = e.hovered();
    if !ctx.dropping || !over { return -1 }
    let v = ctx.carried;
    put_back();
    ctx.again = true;
    v
}
def (e: El) focused() -> bool { ctx.focus_id == the(e).id }
/** Enter was pressed in this text field. */
def (e: El) submitted() -> bool { ctx.submit_id != 0 && ctx.submit_id == the(e).id }
/** Give it the keyboard focus. */
def (e: El) focus() -> El {
    let b = the(e);
    if b.flags & tree.DISABLED == 0 { flag(b, tree.FOCUS); set_focus(b.id, b.flags & tree.TYPING != 0, false); }
    e
}
/** Give it the focus when it first appears. */
def (e: El) autofocus() -> El { let s = slot_of(the(e)); if s.count == 0 { s.count = 1 as i32; e.focus(); ctx.again = true; } e }
/** Its size in the last frame, logical pixels. */
def (e: El) width() -> long { slot_of(the(e)).w as long / ctx.zoom }
def (e: El) height() -> long { slot_of(the(e)).h as long / ctx.zoom }
/** 0.0 to 1.0, moving towards 1 while `on` and back while not. */
def (e: El) follow(on: bool, ms = 160) -> float {
    let s = slot_of(the(e));
    let to = on ? 1024 : 0;
    if ctx.still || ms <= 0 || s.count == 0 { s.count = 1 as i32; s.v = to; }
    if s.v != to {
        let step = (ctx.clock - s.t) > 200000 ? 16000 : ctx.clock - s.t;
        s.v += (to - s.v) * min(step * 4 / ms, 1024) / 1024;
        if abs(to - s.v) < 14 { s.v = to; } else { ctx.again = true; }
    }
    s.t = ctx.clock;
    s.v as float / 1024.0
}
/** Bring it into view in whatever scrolls around it. */
def (e: El) scroll_here() -> El { let id = the(e).id; for i in 0..tree.old_count() { if tree.old(i).id == id { reveal(i); ctx.again = true; } } e }

/** Name a control or group for assistive technology. On an image or canvas
this supplies alternative text. A field's hint is the default, never its value. */
def (e: El) accessible(name: str) -> El {
    let b = the(e);
    if b.role == 0 {
        b.role = (b.kind == K_ICON || b.kind == K_IMAGE || b.kind == K_CANVAS ? access.IMAGE : access.GROUP) as u8;
    }
    access.name(b, name);
    e
}

/** Say what it is for when the pointer rests on it. */
def (e: El) tip(s: str) -> El {
    let b = the(e);
    let k = slot_of(b);
    if b.role == access.BUTTON && b.name_len == 0 { access.name(b, s); }
    let by_key = b.id == ctx.focus_id && ctx.focus_ring;
    if (!by_key && k.hover != tree.pass()) || ctx.press_id != 0 || s == "" { return e }
    if !by_key && ctx.clock - k.since < 500000 { wake(k.since + 500000); return e }
    let keep = ctx.latest;
    let l = tree.layer(K_TIP, b.id & 0xffffffff, e as long);
    let t = tree.box(l);
    t.place = flow.ABOVE as u8;
    t.ay = px(6) as i32;
    flag(t, tree.NO_HIT);
    t.maxw = px(280) as i32;
    pad_box(t, 9, 5, 9, 6);
    round_box(t, theme.radius);
    t.bg = draw.ink(theme.dark ? 0xfff2f2f5 : 0xff232328) as u32;
    t.fg = draw.ink(theme.dark ? 0xff18181b : 0xfff7f7f9) as u32;
    t.size = (12 * ctx.zoom) as i32;
    t.shadow = 2 as u8;
    tree.text_put(l, s);
    ctx.latest = keep;
    e
}

// ------------------------------------------------------------- containers ----

def open_box(kind: long, dir: long, cross: long, key: long) -> long {
    let i = tree.make(kind, key);
    let b = tree.box(i);
    b.dir = dir as u8;
    b.cross = cross as u8;
    b.gap = px(8) as i32;
    tree.down(i);
    i
}

def shut(i: long) -> El { tree.up(); ctx.latest = i; El(i) }

/** Children side by side, centred on a line. */
def row(body: () -> void, key = -1) -> El { let i = open_box(K_ROW, tree.ROW, CENTER, key); body(); shut(i) }

/** Children one under another. */
def column(body: () -> void, key = -1) -> El { let i = open_box(K_COLUMN, tree.COLUMN, STRETCH, key); body(); shut(i) }

/** Children on top of one another. */
def stack(body: () -> void, key = -1) -> El { let i = open_box(K_STACK, tree.STACK, START, key); body(); shut(i) }

/** Children in `cols` equal columns. */
def grid(cols: long, body: () -> void, key = -1) -> El {
    let i = open_box(K_GRID, tree.GRID, STRETCH, key);
    let b = tree.box(i);
    b.cols = max(min(cols, 250), 1) as u8;
    b.gap = px(12) as i32;
    body();
    shut(i)
}

/** Children in as many equal columns as fit, each at least `least` wide. */
def tiles(least: long, body: () -> void, key = -1) -> El {
    let i = open_box(K_GRID, tree.GRID, STRETCH, key);
    let b = tree.box(i);
    b.iw = px(least) as i32;
    b.gap = px(12) as i32;
    body();
    shut(i)
}

/** A raised panel. */
def card(body: () -> void, key = -1) -> El {
    let i = open_box(K_CARD, tree.COLUMN, STRETCH, key);
    let b = tree.box(i);
    b.bg = draw.ink(theme.surface) as u32;
    b.bc = draw.ink(theme.border) as u32;
    b.bw = hair(1) as u16;
    b.shadow = 1 as u8;
    b.gap = px(10) as i32;
    round_box(b, theme.radius);
    if width() < 640 { pad_box(b, 16, 14, 16, 10); }
    else { pad_box(b, 26, 22, 26, 18); }
    body();
    shut(i)
}

/** A column that scrolls and takes the height that is left; `across` scrolls a row. */
def scroll(body: () -> void, across = false, key = -1) -> El {
    let i = open_box(K_SCROLL, across ? tree.ROW : tree.COLUMN, across ? CENTER : STRETCH, key);
    let b = tree.box(i);
    flag(b, across ? tree.SCROLL_X : tree.SCROLL_Y);
    if !across { b.mh = tree.GROW as u8; b.sh = 1 as i32; b.mw = tree.GROW as u8; b.sw = 1 as i32; }
    body();
    shut(i)
}

/** A column down the side of a window without padding, for `item`s. */
def sidebar(body: () -> void, width = 220) -> El {
    let i = open_box(K_COLUMN, tree.COLUMN, STRETCH, -1);
    let b = tree.box(i);
    b.mw = tree.FIXED as u8;
    b.sw = px(width) as i32;
    b.mh = tree.GROW as u8;
    b.sh = 1 as i32;
    b.own = STRETCH as u8;
    b.gap = px(2) as i32;
    b.bg = draw.ink(theme.surface) as u32;
    b.bc = draw.ink(theme.border) as u32;
    b.bw = hair(1) as u16;
    flag(b, tree.SCROLL_Y);
    pad_box(b, 10, 14, 10, 14);
    body();
    shut(i)
}

/** `count` rows, each `high`, in a scrolling column. Only the rows in view are
described, so a million cost what a screenful does. */
def list(count: long, high: long, body: (long) -> void, key = -1) -> El {
    let i = open_box(K_LIST, tree.COLUMN, STRETCH, key);
    let b = tree.box(i);
    flag(b, tree.SCROLL_Y | tree.SIZED);
    b.gap = 0 as i32;
    b.mh = tree.GROW as u8;
    b.sh = 1 as i32;
    b.mw = tree.GROW as u8;
    b.sw = 1 as i32;
    let s = slot_of(b);
    let each = max(px(high), 64);
    let view = s.h as long;
    let from = max(min(s.sy as long / each, count - view / each - 1), 0);
    let to = min(count, from + view / each + 2);
    gap_box(from * each);
    for k in from..to {
        let r = open_box(K_ROW, tree.ROW, CENTER, k);
        let q = tree.box(r);
        q.mh = tree.FIXED as u8;
        q.sh = each as i32;
        body(k);
        tree.up();
    }
    gap_box((count - to) * each);
    shut(i)
}

def gap_box(high: long) -> void {
    let g = tree.make(K_SPACE, -1);
    let q = tree.box(g);
    q.mh = tree.FIXED as u8;
    q.sh = min(high, 0x3fffffff) as i32;
}

/** Take up the room that is left, pushing what follows to the far side. */
def spacer() -> El { let i = tree.make(K_SPACE, -1); ctx.latest = i; El(i).grow() }
/** An empty `v` pixels along the container. */
def space(v: long) -> El {
    let i = tree.make(K_SPACE, -1);
    ctx.latest = i;
    let b = tree.box(i);
    if b.parent >= 0 && tree.box(b.parent as long).dir == tree.ROW { El(i).w(v) } else { El(i).h(v) }
}
/** A thin line across the container. */
def separator() -> El {
    let i = tree.make(K_LINE, -1);
    ctx.latest = i;
    let b = tree.box(i);
    b.bg = draw.ink(theme.border) as u32;
    b.own = STRETCH as u8;
    if b.parent >= 0 && tree.box(b.parent as long).dir == tree.ROW { b.mw = tree.FIXED as u8; b.sw = hair(1) as i32; }
    else { b.mh = tree.FIXED as u8; b.sh = hair(1) as i32; }
    El(i)
}

/** A divider between two parts of a row. Drag it or use Left, Right, Home
and End. Returns the width of the part before it, or after it when `after`. */
def split(size: long, least = 120, most = 600, after = false) -> long {
    let i = tree.make(K_LINE, -1);
    ctx.latest = i;
    let b = tree.box(i);
    b.mw = tree.FIXED as u8;
    b.sw = hair(1) as i32;
    b.own = STRETCH as u8;
    b.bg = draw.ink(theme.border) as u32;
    tree.down(i);
    let g = tree.make(K_LINE, -1);
    let q = tree.box(g);
    flag(q, tree.FLOAT | tree.CLICK | tree.HOVER | tree.FOCUS);
    access.describe(q, access.SPLITTER, "Resize panel");
    q.ax = 0 as i32;
    q.mw = tree.FIXED as u8;
    q.sw = px(9) as i32;
    q.mh = tree.GROW as u8;
    q.cursor = SIZE_X as u8;
    q.bgh = draw.ink(opacity(theme.accent, 60)) as u32;
    tree.up();
    ctx.latest = g;
    let s = slot_of(q);
    let now = size;
    if ctx.press_id == q.id {
        if s.open == 0 { s.open = 1 as i32; s.v = size; }
        let by = dragged_x();
        now = max(min(s.v + (after ? -by : by), most), least);
    } else {
        s.open = 0 as i32;
        if ctx.focus_id == q.id {
            let step = after ? -8 : 8;
            if ctx.key_vk == 0x25 || ctx.key_vk == 0x27 { now = max(least, min(most, size + (ctx.key_vk == 0x25 ? -step : step))); }
            if ctx.key_vk == 0x24 { now = least; }
            if ctx.key_vk == 0x23 { now = most; }
        }
    }
    q.percent = min(100, max(0, (now - least) * 100 / max(most - least, 1))) as u8;
    now
}

// -------------------------------------------------------------------- text ----

/** A paragraph: it wraps to the width there is. */
def text(s: str, key = -1) -> El {
    let i = tree.make(K_TEXT, key);
    let b = tree.box(i);
    b.role = access.TEXT as u8;
    tree.text_put(i, s);
    ctx.latest = i;
    El(i)
}
/** The name of a page. */
def title(s: str) -> El {
    let small = width() < 640;
    let e = text(s).size(small ? 24 : 32).leading(small ? 27 : 36).medium().color(strong_ink());
    let b = the(e);
    b.role = access.HEADING as u8;
    b.ordinal = 1 as i32;
    e
}
/** The name of a section. */
def heading(s: str, level = 2) -> El {
    let e = text(s).size(level <= 2 ? 20 : 17).medium().color(strong_ink());
    let b = the(e);
    b.role = access.HEADING as u8;
    b.ordinal = min(6, max(1, level)) as i32;
    e
}
/** The name of a control. */
def label(s: str) -> El { text(s).mono().size(13).color(strong_ink()) }
/** Small print. */
def caption(s: str) -> El { text(s).mono().size(12).muted() }
/** A bit of program text. */
def code(s: str) -> El { snug(text(s)).mono().size(13).pad(6, 2).bg(theme.sunken).round(theme.radius) }
/** A key to press. */
def kbd(s: str) -> El { snug(text(s)).mono().size(12).muted().nowrap().pad(6, 1).bg(theme.surface).border(theme.edge).round(theme.radius) }
def link(s: str) -> El {
    let e = snug(text(s)).color(strong_ink()).cursor(HAND);
    let b = the(e);
    b.role = access.LINK as u8;
    flag(b, tree.LINK);
    if e.hovered() { e.color(accent_ink()); }
    e
}

/** One of the Lucide icons, by name: "settings", "check", "arrow-right". */
def icon(name: str, size = 16) -> El { icon_glyph(font.icon_code(name), size) }

def icon_glyph(code: long, size: long) -> El {
    let i = tree.make(K_ICON, -1);
    let b = tree.box(i);
    ctx.latest = i;
    icon_box(b, i, code, size);
    El(i)
}

let UTF: [byte; 4] = [0; 4];
def icon_box(b: tree.Box, i: long, code: long, size: long) -> void {
    b.face = font.ICONS as u8;
    b.size = (size * ctx.zoom) as i32;
    b.lh = px(size) as u16;
    flag(b, tree.NO_WRAP);
    b.own = CENTER as u8;
    tree.text_put(i, icon_text(code));
}
// An icon is a character from U+E000 on: three bytes of UTF-8.
def icon_text(c: long) -> str {
    if c < 0xe000 || c >= 0xe400 { return "?" }
    UTF[0] = 0xee as byte;
    UTF[1] = (128 | ((c >> 6) & 63)) as byte;
    UTF[2] = (128 | (c & 63)) as byte;
    from_bytes(UTF[0:3])
}

/** A small label: a status, a count. */
def badge(s: str, c = -1) -> El {
    let k = c < 0 ? theme.accent : c;
    let ink = ctx.contrast ? theme.text : theme.dark ? lerp(k, 0xffffffff, 35) : lerp(k, 0xff000000, 44);
    snug(text(s)).size(12).mono().nowrap().pad(7, 2).round(theme.radius).color(ink).bg(opacity(k, 10)).border(opacity(k, 42))
}

/** A person's initials in a circle, in a colour of their own. */
def avatar(name: str, size = 32) -> El {
    let hues = [0xff6366f1, 0xff0ea5e9, 0xff10b981, 0xfff59e0b, 0xffef4444, 0xffec4899, 0xff8b5cf6, 0xff14b8a6];
    let h = 7;
    for c in name { h = h * 31 + c as long }
    let c = hues[h & 7];
    let from = 0;
    let end = 0;
    for i in 0..len(name) { if name[i] == ' ' && i + 1 < len(name) { end = i + 1; } }
    let one = len(name) > 0 ? type_set_len(name, 0) : 0;
    let two = end > 0 ? type_set_len(name, end) : 0;
    let e = text(name[from:one] + name[end:end + two]).nowrap().center().size(size * 2 / 5).bold().color(0xff000000);
    e.gradient(lerp(c, 0xffffffff, 18), c).w(size).h(size).circle().align(CENTER)
}
def type_set_len(s: str, i: long) -> long { let c = s[i] as long; min(c < 0xc0 ? 1 : c < 0xe0 ? 2 : c < 0xf0 ? 3 : 4, len(s) - i) }

// ------------------------------------------------------------------ images ----

let seen_images = 0;
let SEEN: [long; 512] = [0; 512];       // key, w << 32 | h (0: could not be read)

def image_known(key: long) -> long {
    for i in 0..seen_images { if SEEN[i * 2] == key { return i } };
    -1
}

/** A picture from a PNG, JPEG, GIF or BMP file. Give one side and the other follows. */
def image(path: str, w = 0, h = 0) -> El {
    let key = 17;
    for c in path { key = tree.mix_id(key, c as long) }
    let i = tree.make(K_IMAGE, -1);
    ctx.latest = i;
    let k = image_known(key);
    if k < 0 || !image_ready(i, key, k, w, h) {
        // read it, and put it in the atlas at the size it is needed
        region {
            if let { value: im } = img.load(path) { k = image_keep(key, k, im.w, im.h); image_store(i, key, k, w, h, ptr_addr(&im.px[0])); }
            else { image_keep(key, k, 0, 0); }
        }
    }
    El(i)
}

/** Your own pixels, drawn w x h; change `version` when they change. */
def bitmap(im: img.Image, w: long, h: long, version = 0) -> El {
    let at: [byte] = im.px;
    let key = tree.mix_id(ptr_addr(&at[0]), version + 1);
    let i = tree.make(K_IMAGE, -1);
    ctx.latest = i;
    let k = image_known(key);
    if k < 0 || !image_ready(i, key, k, w, h) {
        k = image_keep(key, k, im.w, im.h);
        image_store(i, key, k, w, h, ptr_addr(&at[0]));
    }
    El(i)
}

def image_keep(key: long, k: long, w: long, h: long) -> long {
    if k >= 0 { SEEN[k * 2 + 1] = (w << 32) | h; return k }
    if seen_images == 256 { seen_images = 0; }
    SEEN[seen_images * 2] = key;
    SEEN[seen_images * 2 + 1] = (w << 32) | h;
    seen_images++;
    seen_images - 1
}

// Size the box; true when the atlas already has the picture at that size.
def image_ready(i: long, key: long, k: long, w: long, h: long) -> bool {
    ctx.images_used = true;
    let iw = SEEN[k * 2 + 1] >> 32;
    let ih = SEEN[k * 2 + 1] & 0xffffffff;
    let ww = w > 0 ? w : h > 0 && ih > 0 ? iw * h / ih : iw;
    let hh = h > 0 ? h : w > 0 && iw > 0 ? ih * w / iw : ih;
    let b = tree.box(i);
    El(i).w(ww).h(hh);
    b.own = START as u8;
    if iw == 0 { return true }
    let at = paint.image_find(tree.mix_id(key, (b.sw as long << 32) | b.sh as long));
    if at < 0 { return false }
    b.image = at + 1;
    true
}

def image_store(i: long, key: long, k: long, w: long, h: long, pixels: long) -> void {
    if image_ready(i, key, k, w, h) { return; }
    let b = tree.box(i);
    let at = paint.image_put(tree.mix_id(key, (b.sw as long << 32) | b.sh as long), pixels, SEEN[k * 2 + 1] >> 32, SEEN[k * 2 + 1] & 0xffffffff, b.sw as long >> 6, b.sh as long >> 6);
    if at >= 0 { b.image = at + 1; } else { ctx.again = true; }
}

// ----------------------------------------------------------------- buttons ----

def button_box(kind: long, key: long) -> long {
    let i = open_box(kind, tree.ROW, CENTER, key);
    let b = tree.box(i);
    flag(b, tree.CLICK | tree.FOCUS | tree.HOVER);
    b.role = access.BUTTON as u8;
    b.main = CENTER as u8;
    b.own = START as u8;
    b.cursor = HAND as u8;
    b.gap = px(7) as i32;
    b.face = font.mono() as u8;
    b.size = (13 * ctx.zoom) as i32;
    b.fg = draw.ink(strong_ink()) as u32;
    round_box(b, theme.radius);
    i
}

/** A button; `icon` goes before the words. Ask it `.clicked()`. */
def button(s: str, icon = "", key = -1) -> El {
    let i = button_box(K_BUTTON, key);
    let b = tree.box(i);
    settle_control(b);
    b.minh = px(36) as i32;
    pad_box(b, 11, 0, 11, 0);
    flag(b, tree.HOT_EDGE);
    b.bgh = draw.ink(theme.hover) as u32;
    b.bc = draw.ink(theme.edge) as u32;
    b.bw = hair(1) as u16;
    if icon != "" { icon_in(icon, 16); }
    if s != "" { words_in(s); }
    shut(i)
}
def icon_in(name: str, size: long) -> void { let k = tree.make(K_ICON, -1); icon_box(tree.box(k), k, font.icon_code(name), size); }
def words_in(s: str) -> long {
    let k = tree.make(K_TEXT, -1);
    tree.text_put(k, s);
    let t = tree.box(k);
    flag(t, tree.NO_WRAP);
    let parent = tree.box(tree.top());
    if parent.name_len == 0 { parent.name_at = t.text; parent.name_len = t.len; }
    k
}

/** The button that does what the page is for. */
def (e: El) primary() -> El {
    let b = the(e);
    let c = theme.accent;
    e.bg(c).color(theme.on_accent).border(c);
    b.bgh = draw.ink(lerp(c, theme.on_accent == 0xffffffff ? 0xff000000 : 0xffffffff, 12)) as u32;
    e
}
/** The button that destroys something. */
def (e: El) danger() -> El {
    let b = the(e);
    let c = theme.bad;
    e.bg(c).color(foreground(c)).border(c);
    b.bgh = draw.ink(lerp(c, theme.dark ? 0xffffffff : 0xff000000, 12)) as u32;
    b.flags = (b.flags & ~tree.HOT_EDGE) as u32;
    e
}
/** Only the words until the pointer is on it. */
def (e: El) ghost() -> El {
    let b = the(e);
    b.bg = 0 as u32;
    b.bg2 = 0 as u32;
    b.bw = 0 as u16;
    b.shadow = 0 as u8;
    e.hover()
}
def (e: El) small() -> El { let b = the(e); b.minh = px(27) as i32; pad_box(b, 10, 0, 10, 0); b.gap = px(5) as i32; e.size(13) }
def (e: El) large() -> El { let b = the(e); b.minh = px(42) as i32; pad_box(b, 20, 0, 20, 0); e.size(15) }

/** A square button with only an icon; say what it does with `.tip(..)`. */
def icon_button(name: str, size = 32, key = -1) -> El {
    let e = button("", icon: name, key: key).ghost();
    let b = the(e);
    pad_box(b, 0, 0, 0, 0);
    b.minh = 0 as i32;
    e.w(size).h(size)
}

/** A line of a menu or a sidebar; `hint` is on the right. */
def item(s: str, icon = "", active = false, hint = "", key = -1) -> El {
    let i = button_box(K_ITEM, key);
    let b = tree.box(i);
    b.main = START as u8;
    b.own = STRETCH as u8;
    b.minh = px(32) as i32;
    b.gap = px(9) as i32;
    pad_box(b, 9, 0, 9, 0);
    El(i).hover();
    if active {
        b.bg = draw.ink(theme.hover) as u32;
        b.bgh = b.bg;
        b.fg = draw.ink(accent_ink()) as u32;
        b.state = access.SELECTED as u8;
        flag(b, tree.ACTIVE);
    }
    if icon != "" { icon_in(icon, 16); }
    let k = words_in(s);
    let t = tree.box(k);
    flag(t, tree.ELLIPSIS);
    t.mw = tree.GROW as u8;
    t.sw = 1 as i32;
    if hint != "" {
        let h = words_in(hint);
        let q = tree.box(h);
        q.size = (12 * ctx.zoom) as i32;
        q.fg = draw.ink(theme.faint) as u32;
    }
    shut(i)
}

// ---------------------------------------------------------------- controls ----

// A clickable row: a mark `size` wide drawn by commands, and its label.
def marked(kind: long, s: str, key: long, w: long, h: long) -> long {
    let i = open_box(kind, tree.ROW, CENTER, key);
    let b = tree.box(i);
    flag(b, tree.CLICK | tree.FOCUS);
    b.cursor = HAND as u8;
    b.gap = px(9) as i32;
    b.minh = px(28) as i32;
    b.role = (kind == K_CHECK ? access.CHECKBOX : kind == K_TOGGLE ? access.SWITCH : access.RADIO) as u8;
    round_box(b, theme.radius);
    settle_control(b);
    let m = tree.make(K_CANVAS, -1);
    let q = tree.box(m);
    El(m).w(w).h(h);
    q.cmd = draw.commands() as i32;
    if s != "" { words_in(s); }
    tree.up();
    ctx.latest = i;
    m
}

def paint_to(m: long) -> void { let q = tree.box(m); q.cmds = (draw.commands() - q.cmd as long) as i32; }

// a rounded rectangle in a mark, tenths of a logical pixel
def dab(x: long, y: long, w: long, h: long, r: long, c: long, edge = -1) -> void {
    let q = draw.command(paint.RECT);
    q.x = (x * ctx.zoom / 10) as i32;
    q.y = (y * ctx.zoom / 10) as i32;
    q.w = (w * ctx.zoom / 10) as i32;
    q.h = (h * ctx.zoom / 10) as i32;
    q.c0 = draw.ink(c) as u32;
    q.c1 = q.c0;
    let k = (r * ctx.zoom / 10) as u16;
    q.r0 = k;
    q.r1 = k;
    q.r2 = k;
    q.r3 = k;
    if edge >= 0 { q.bc = draw.ink(edge) as u32; q.bw = max(ctx.zoom * 5 / 4, 64) as u16; }
}

def stroke(x0: long, y0: long, x1: long, y1: long, w: long, c: long) -> void {
    let q = draw.command(paint.LINE);
    q.x = (x0 * ctx.zoom / 10) as i32;
    q.y = (y0 * ctx.zoom / 10) as i32;
    q.w = ((x1 - x0) * ctx.zoom / 10) as i32;
    q.h = ((y1 - y0) * ctx.zoom / 10) as i32;
    q.p0 = (w * ctx.zoom / 10) as i32;
    q.c0 = draw.ink(c) as u32;
}

/** A box to tick: takes and returns whether it is. */
def checkbox(s: str, on: bool, key = -1) -> bool {
    let m = marked(K_CHECK, s, key, 18, 18);
    let e = El(ctx.latest);
    let now = the(e).id == ctx.click_id ? !on : on;
    access.checked(the(e), now);
    let t = (e.follow(now, 110) * 100.0) as long;
    dab(0, 0, 180, 180, min(theme.radius * 10, 50), lerp(theme.bg, theme.accent, t), lerp(theme.muted, theme.accent, t));
    if t > 20 {
        let c = opacity(theme.on_accent, t);
        stroke(48, 93, 78, 122, 20, c);
        stroke(78, 122, 134, 60, 20, c);
    }
    paint_to(m);
    now
}

/** A switch: takes and returns whether it is on. */
def toggle(s: str, on: bool, key = -1) -> bool {
    let m = marked(K_TOGGLE, s, key, 36, 20);
    let e = El(ctx.latest);
    let now = the(e).id == ctx.click_id ? !on : on;
    access.checked(the(e), now);
    let t = (e.follow(now, 170) * 100.0) as long;
    dab(0, 0, 360, 200, 100, lerp(theme.muted, theme.accent, t));
    dab(20 + 160 * t / 100, 28, 160, 160, 80, 0x27000000);
    dab(20 + 160 * t / 100, 20, 160, 160, 80, 0xffffffff);
    paint_to(m);
    now
}

/** One of several choices: takes the choice, returns `mine` when it is picked. */
def radio(s: str, choice: long, mine: long, key = -1) -> long {
    let m = marked(K_RADIO, s, key, 18, 18);
    let e = El(ctx.latest);
    let now = the(e).id == ctx.click_id ? mine : choice;
    access.checked(the(e), now == mine);
    let t = (e.follow(now == mine, 110) * 100.0) as long;
    dab(0, 0, 180, 180, 90, lerp(theme.bg, theme.accent, t), lerp(theme.muted, theme.accent, t));
    if t > 10 { let r = 34 * t / 100; dab(90 - r, 90 - r, r * 2, r * 2, r, theme.on_accent); }
    paint_to(m);
    now
}

/** A handle to drag between `lo` and `hi`: takes and returns the value. */
def slider(v: long, lo: long, hi: long, key = -1) -> long {
    let result = slide(v as float, lo as float, hi as float, true, key);
    (result < 0.0 ? result - 0.5 : result + 0.5) as long
}
/** A handle to drag between `lo` and `hi`: takes and returns the value. */
def slider(v: float, lo: float, hi: float, key = -1) -> float { slide(v, lo, hi, false, key) }

def slide(v: float, lo: float, hi: float, whole: bool, key: long) -> float {
    let span = hi - lo;
    let i = tree.make(K_SLIDER, key);
    ctx.latest = i;
    let b = tree.box(i);
    flag(b, tree.CLICK | tree.FOCUS | tree.SIZED);
    b.mw = tree.GROW as u8;
    b.sw = 1 as i32;
    b.minw = px(80) as i32;
    b.mh = tree.FIXED as u8;
    b.sh = px(24) as i32;
    b.own = 255 as u8;
    b.cursor = HAND as u8;
    b.role = access.SLIDER as u8;
    round_box(b, theme.radius);
    let s = slot_of(b);
    let knob = 16 * ctx.zoom;
    let room = max(s.w as long - knob, 1);
    let now = v;
    if ctx.press_id == b.id || ctx.up_id == b.id { now = lo + (ctx.mx - s.x as long - knob / 2) as float / room as float * span; }
    if ctx.focus_id == b.id && ctx.key_vk != 0 {
        let step = whole ? 1.0 : span / 100.0;
        if ctx.key_vk == 0x21 { now += span / 10.0; }
        if ctx.key_vk == 0x22 { now -= span / 10.0; }
        if ctx.key_vk == 0x25 || ctx.key_vk == 0x28 { now -= step; }
        if ctx.key_vk == 0x27 || ctx.key_vk == 0x26 { now += step; }
        if ctx.key_vk == 0x24 { now = lo; }
        if ctx.key_vk == 0x23 { now = hi; }
    }
    now = now < lo ? lo : now > hi ? hi : now;
    let fraction = span > 0.0 ? (now - lo) / span : 0.0;
    b.percent = (fraction * 100.0 + 0.5) as long as u8;
    let at = (fraction * room as float) as long * 10 / ctx.zoom;
    let w = s.w as long * 10 / ctx.zoom;
    b.cmd = draw.commands() as i32;
    dab(0, 90, w, 40, 20, lerp(theme.border, theme.text, 6));
    dab(0, 90, at + 80, 40, 20, theme.accent);
    dab(at, 40, 160, 160, 80, 0x27000000);
    dab(at, 30, 160, 160, 80, 0xffffffff, theme.dark ? 0xffffffff : theme.muted);
    if ctx.press_id == b.id { dab(at + 50, 80, 60, 60, 30, theme.accent); }
    paint_to(i);
    now
}

/** A whole number with buttons to step it: takes and returns the value. */
def number(v: long, lo: long, hi: long, step = 1, key = -1) -> long {
    let now = v;
    let e = row(() => {
        if icon_button("minus", 28).accessible("Decrease").disabled(v <= lo).clicked() { now = v - step; }
        text(f"{v}").nowrap().center().medium().min_w(34);
        if icon_button("plus", 28).accessible("Increase").disabled(v >= hi).clicked() { now = v + step; }
    }, key: key).gap(0).pad(2).bg(theme.surface).border(theme.edge).round(theme.radius);
    settle_control(the(e));
    max(min(now, hi), lo)
}

/** How far something has come, 0.0 to 1.0. */
def progress(part: float, c = -1) -> El {
    let i = tree.make(K_PROGRESS, -1);
    ctx.latest = i;
    let b = tree.box(i);
    flag(b, tree.SIZED);
    b.mw = tree.GROW as u8;
    b.sw = 1 as i32;
    b.minw = px(40) as i32;
    b.mh = tree.FIXED as u8;
    b.sh = px(6) as i32;
    let s = slot_of(b);
    let w = s.w as long * 10 / ctx.zoom;
    let p = part < 0.0 ? 0.0 : part > 1.0 ? 1.0 : part;
    b.cmd = draw.commands() as i32;
    b.role = access.PROGRESS as u8;
    b.percent = (p * 100.0 + 0.5) as long as u8;
    let r = min(30, theme.radius * 10);
    dab(0, 0, w, 60, r, theme.border);
    if p > 0.0 { dab(0, 0, max((w as float * p) as long, 10), 60, r, c < 0 ? theme.accent : c); }
    paint_to(i);
    El(i)
}

/** Something is going on, for as long as this is there. */
def spinner(size = 18) -> El {
    let i = tree.make(K_SPIN, -1);
    ctx.latest = i;
    let b = tree.box(i);
    flag(b, tree.SPIN);
    access.describe(b, access.STATUS, "Loading");
    b.fg = draw.ink(theme.accent) as u32;
    El(i).w(size).h(size);
    snug(El(i))
}

/** Pages to choose from: takes and returns the index of the current one. */
def tabs(at: long, names: [str], key = -1) -> long {
    let i = open_box(K_TABS, tree.ROW, STRETCH, key);
    let b = tree.box(i);
    settle_control(b);
    b.role = access.TABLIST as u8;
    b.gap = px(2) as i32;
    let n = len(names);
    let now = n == 0 ? -1 : min(max(at, 0), n - 1);
    let k = 0;
    let next = -1;
    for name in names {
        let t = button_box(K_BUTTON, -1);
        let q = tree.box(t);
        q.role = access.TAB as u8;
        q.minh = px(36) as i32;
        pad_box(q, 11, 0, 11, 0);
        El(t).hover();
        if k == now { flag(q, tree.ACTIVE); q.state = access.SELECTED as u8; }
        else { q.fg = draw.ink(theme.muted) as u32; }
        words_in(name);
        tree.up();
        if q.id == ctx.click_id { now = k; }
        if q.id == ctx.focus_id {
            if ctx.key_vk == 0x25 { next = (k + n - 1) % n; }
            if ctx.key_vk == 0x27 { next = (k + 1) % n; }
            if ctx.key_vk == 0x24 { next = 0; }
            if ctx.key_vk == 0x23 { next = n - 1; }
        }
        k++;
    }
    if next >= 0 {
        let child = b.first as long;
        for j in 0..next { child = tree.box(child).next as long; }
        set_focus(tree.box(child).id, false, true);
        now = next;
    }
    shut(i);
    now
}

// ------------------------------------------------------------- text fields ----

def field(key: long, high: long, left: long) -> long {
    let i = tree.make(K_INPUT, key);
    ctx.latest = i;
    let b = tree.box(i);
    flag(b, tree.CLICK | tree.FOCUS | tree.TYPING | tree.CLIP | tree.HOVER | tree.HOT_EDGE);
    b.role = access.TEXTBOX as u8;
    b.cursor = IBEAM as u8;
    b.mw = tree.GROW as u8;
    b.sw = 1 as i32;
    b.minw = px(120) as i32;
    b.minh = px(high) as i32;
    b.bg = draw.ink(theme.bg) as u32;
    b.bgh = b.bg;
    b.bc = draw.ink(theme.edge) as u32;
    b.bw = hair(1) as u16;
    b.size = (theme.size * ctx.zoom) as i32;
    b.lh = type_set.line_height(theme.size * ctx.zoom) as u16;
    pad_box(b, left, 7, 11, 7);
    round_box(b, theme.radius);
    i
}

// Take this pass's input for field i, holding `s`: true when the text changed.
def edit_field(i: long, s: str, multi: bool, how: long) -> bool {
    let b = tree.box(i);
    let id = b.id;
    let k = slot_of(b);
    let mine = ctx.focus_id == id;
    let aimed = ctx.press_id == id && (ctx.down_now || ctx.mouse & ev.LEFT != 0);
    if !mine && !aimed { return false }
    if mine {
        ctx.typing = true;
        sys.type_at(k.x as long >> 6, k.y as long >> 6, k.w as long >> 6, k.h as long >> 6);
    }
    if !aimed && ctx.text_cp == 0 && !ctx.pasted && ctx.key_vk == 0 { return false }
    if !edit.load(s) { return false }
    let room = k.w as long - b.pl as long - b.pr as long;
    let f = b.face == 255 ? font.REGULAR : b.face as long;
    edit.shape(f, b.size as long, room + 32, b.lh as long);
    if aimed {
        let x = ctx.mx - k.x as long - b.pl as long;
        let to = 0;
        if multi { to = edit.aim_lines(x, ctx.my - k.y as long - b.pt as long + k.sy as long); }
        else { to = aim_line(s, how, f, b.size as long, x + k.sx as long); }
        if ctx.down_now && ctx.clicks % 3 == 2 { edit.aim(k, to, false); edit.select_word(k); }
        else if ctx.down_now && ctx.clicks % 3 == 0 { edit.select_all(k); }
        else if ctx.down_now { edit.aim(k, to, ctx.mods & ev.SHIFT != 0); }
        else if ctx.clicks % 3 == 1 { edit.aim(k, to, true); }
    }
    if mine {
        let acted = true;
        if ctx.text_cp != 0 { if ctx.mods & (ev.CTRL | ev.ALT) != ev.CTRL { edit.type_point(k, ctx.text_cp, multi); } }
        else if ctx.pasted { edit.paste(k, multi); }
        else if ctx.key_vk != 0 { acted = edit.key(k, ctx.key_vk, ctx.key_mods, multi, how == draw.SECRET, max((k.h as long - b.pt as long - b.pb as long) / max(b.lh as long, 64) - 1, 1)); }
        else { acted = aimed; }
        if acted && multi { edit.show_caret(k, k.h as long - b.pt as long - b.pb as long); }
    }
    edit.changed()
}

def aim_line(s: str, how: long, f: long, size: long, x: long) -> long {
    let t = s;
    let p: *long = ptr_from(ptr_addr(&t));
    if how != draw.SECRET { return type_set.byte_at(*p + 8, len(t), f, size, x) }
    let dots = secret_text(s);
    let q: *long = ptr_from(ptr_addr(&dots));
    draw.caret_index(*p + 8, len(t), type_set.byte_at(*q + 8, len(dots), f, size, x), how)
}

def secret_text(s: str) -> str {
    let n = 0;
    for c in s { if c as long & 0xc0 != 0x80 { n++; } }
    let b = mem.zeros(n * 3);
    for i in 0..n { b[i * 3] = 0xe2 as byte; b[i * 3 + 1] = 0x80 as byte; b[i * 3 + 2] = 0xa2 as byte; }
    from_bytes(b)
}

// Show `s` in field i, or the hint when it is empty.
def fill_field(i: long, s: str, hint: str, how: long) -> void {
    let b = tree.box(i);
    let k = slot_of(b);
    if s == "" {
        b.iw = draw.HINT as i32;
        tree.text_put(i, hint);
        b.name_at = b.text;
        b.name_len = b.len;
        return;
    }
    if hint != "" { access.name(b, hint); }
    b.iw = how as i32;
    let t = s;
    let p: *long = ptr_from(ptr_addr(&t));
    b.ax = draw.shown_index(*p + 8, min(max(k.caret as long, 0), len(s)), how) as i32;
    b.ay = draw.shown_index(*p + 8, min(max(k.mark as long, 0), len(s)), how) as i32;
    if how == draw.SECRET { tree.text_put(i, secret_text(s)); } else { tree.text_put(i, s); }
}

/** A line of text to edit: takes and returns it. `last().submitted()` says when Enter
was pressed in it. */
def input(s: str, hint = "", icon = "", secret = false, key = -1) -> str {
    let i = field(key, 40, icon == "" ? 12 : 36);
    let b = tree.box(i);
    flag(b, tree.NO_WRAP);
    if secret { b.state = access.SECRET as u8; }
    if b.parent >= 0 && tree.box(b.parent as long).dir == tree.ROW { b.own = CENTER as u8; }
    let how = secret ? draw.SECRET : draw.BARE;
    if icon != "" {
        tree.down(i);
        let k = tree.make(K_ICON, -1);
        let q = tree.box(k);
        icon_box(q, k, font.icon_code(icon), 16);
        flag(q, tree.FLOAT | tree.NO_HIT);
        q.ax = px(10) as i32;
        q.ay = px(12) as i32;
        q.fg = draw.ink(theme.faint) as u32;
        tree.up();
    }
    if edit_field(i, s, false, how) {
        let t = edit.value();
        fill_field(i, t, hint, how);
        return t
    }
    fill_field(i, s, hint, how);
    s
}

/** Lines of text to edit, at least `rows` high: takes and returns the text. */
def textarea(s: str, hint = "", rows = 4, mono = false, key = -1) -> str {
    let i = field(key, 34, 11);
    let b = tree.box(i);
    flag(b, tree.WRAP | tree.SCROLL_Y);
    b.state = access.MULTILINE as u8;
    if mono { b.face = font.mono() as u8; b.size = (13 * ctx.zoom) as i32; }
    b.lh = (type_set.line_height(b.size as long) + 64) as u16;
    b.mh = tree.FIXED as u8;
    b.sh = (b.lh as long * rows + b.pt as long + b.pb as long) as i32;
    if edit_field(i, s, true, draw.BARE) {
        let t = edit.value();
        fill_field(i, t, hint, draw.BARE);
        return t
    }
    fill_field(i, s, hint, draw.BARE);
    s
}

// ------------------------------------------------------------------ popups ----

def popup_box(key: long, anchor: long, place: long) -> long {
    let i = tree.layer(K_POPUP, key, anchor);
    let b = tree.box(i);
    b.dir = tree.COLUMN as u8;
    b.cross = STRETCH as u8;
    b.place = place as u8;
    b.ay = px(5) as i32;
    b.gap = px(1) as i32;
    b.minw = px(120) as i32;
    b.bg = draw.ink(theme.raised) as u32;
    b.bc = draw.ink(theme.dark ? theme.edge : theme.border) as u32;
    b.bw = hair(1) as u16;
    b.shadow = 3 as u8;
    flag(b, tree.SCROLL_Y);
    pad_box(b, 5, 5, 5, 5);
    round_box(b, theme.radius);
    i
}

/** Close the popup, menu or dialog whose content is being described. */
def close() -> void { ctx.closing = true; }
def closed() -> bool { let was = ctx.closing; ctx.closing = false; was }

// The user pressed outside of a popup and what opened it, or Escape.
def dismissed(id: long, anchor: long) -> bool {
    if ctx.escape { ctx.escape = false; ctx.key_vk = 0; return true }
    ctx.down_now && !hovering(id) && (anchor < 0 || !hovering(tree.box(anchor).id))
}

/** A panel that hangs from the element made last while `open`: takes and returns
whether it is open. A press outside, Escape or `ui.close()` in its body closes it. */
def popup(open: bool, body: () -> void, beside = false) -> bool {
    if !open { return false }
    let anchor = ctx.latest;
    let i = popup_box(tree.box(anchor).id & 0xffffffff, anchor, beside ? flow.SIDE : flow.BELOW);
    let b = tree.box(i);
    b.gap = px(8) as i32;
    pad_box(b, 12, 12, 12, 12);
    tree.down(i);
    body();
    tree.up();
    ctx.latest = anchor;
    let done = closed();
    !dismissed(b.id, anchor) && !done
}

/** Open a menu of `item`s when this element is clicked. Choosing one closes it. */
def (e: El) menu(body: () -> void) -> El {
    let i = e as long;
    let s = slot_of(the(e));
    let opening = e.clicked() || (e.focused() && ctx.key_vk == 0x28 && s.open == 0);
    if opening { s.open = (1 - s.open) as i32; }
    if s.open == 1 {
        let l = menu_open(i, s, flow.BELOW);
        body();
        if opening {
            let by_key = ctx.focus_ring;
            focus_menu(l, 1);
            ctx.focus_ring = by_key;
            ctx.key_vk = 0;
        }
        menu_shut(l, i, s, i);
    }
    access.expanded(the(e), s.open == 1);
    e
}

/** Open a menu of `item`s at the pointer on a right click. */
def (e: El) context_menu(body: () -> void) -> El {
    let s = slot_of(the(e));
    if e.right_clicked() { s.open = 2 as i32; s.tx = ctx.mx as i32; s.ty = ctx.my as i32; ctx.down_now = false; }
    if s.open == 2 {
        let l = menu_open(e as long, s, flow.POINT);
        body();
        menu_shut(l, e as long, s, -1);
    }
    e
}

def menu_open(anchor: long, s: tree.Slot, place: long) -> long {
    let i = popup_box(tree.box(anchor).id & 0xffffffff, place == flow.POINT ? -1 : anchor, place);
    let b = tree.box(i);
    b.minw = px(180) as i32;
    if place == flow.POINT { b.ax = s.tx; b.ay = s.ty; }
    tree.down(i);
    i
}

def focus_menu(i: long, by: long) -> void {
    let first = 0;
    let last_id = 0;
    let before = 0;
    let after = 0;
    let child = tree.box(i).first as long;
    while child >= 0 {
        let q = tree.box(child);
        if focusable(q) {
            if first == 0 { first = q.id; }
            if q.id == ctx.focus_id { before = last_id; }
            if last_id == ctx.focus_id { after = q.id; }
            last_id = q.id;
        }
        child = q.next as long;
    }
    let target = by > 0 ? (after == 0 ? first : after) : (before == 0 ? last_id : before);
    if target != 0 { set_focus(target, false, true); }
}

def menu_shut(i: long, from: long, s: tree.Slot, anchor: long) -> void {
    tree.up();
    ctx.latest = from;
    let id = tree.box(i).id;
    let done = closed();
    let chosen = false;
    let inside = false;
    for j in i + 1..tree.count() {
        let q = tree.box(j);
        if q.id == ctx.click_id { chosen = true; }
        if q.id == ctx.focus_id { inside = true; }
    }
    if done || chosen || dismissed(id, anchor) {
        s.open = 0 as i32;
        if inside || chosen { set_focus(tree.box(from).id, false, ctx.focus_ring); }
    } else if inside && (ctx.key_vk == 0x26 || ctx.key_vk == 0x28) { focus_menu(i, ctx.key_vk == 0x26 ? -1 : 1); }
}

/** One of a list, from a menu: takes and returns the index of the choice. */
def select(at: long, options: [str], key = -1) -> long {
    let i = button_box(K_SELECT, key);
    let b = tree.box(i);
    settle_control(b);
    b.main = START as u8;
    b.role = access.COMBOBOX as u8;
    b.minh = px(36) as i32;
    b.minw = px(140) as i32;
    pad_box(b, 12, 0, 9, 0);
    flag(b, tree.HOT_EDGE);
    b.bg = draw.ink(theme.bg) as u32;
    b.bgh = b.bg;
    b.bc = draw.ink(theme.edge) as u32;
    b.bw = hair(1) as u16;
    let n = len(options);
    let t = tree.box(words_in(at >= 0 && at < n ? options[at] : ""));
    t.mw = tree.GROW as u8;
    t.sw = 1 as i32;
    t.lw = 0 as i32;
    let c = tree.make(K_ICON, -1);
    icon_box(tree.box(c), c, font.icon_code("chevrons-up-down"), 14);
    let ink = draw.ink(theme.faint) as u32;
    let cb = tree.box(c);
    cb.fg = ink;
    shut(i);
    let s = slot_of(b);
    if n == 0 { flag(b, tree.DISABLED); s.open = 0 as i32; return -1 }
    let now = at;
    let go = b.id == ctx.click_id;
    let mine = ctx.focus_id == b.id;
    if mine && (ctx.key_vk == 0x24 || ctx.key_vk == 0x23) {
        let edge = ctx.key_vk == 0x24 ? 0 : n - 1;
        if s.open == 1 { s.caret = edge as i32; } else { now = edge; }
    }
    if mine && ctx.key_vk == 0x28 { if s.open == 1 { s.caret = min(s.caret as long + 1, n - 1) as i32; } else { now = min(at + 1, n - 1); } }
    if mine && ctx.key_vk == 0x26 { if s.open == 1 { s.caret = max(s.caret as long - 1, 0) as i32; } else { now = max(at - 1, 0); } }
    if go {
        if s.open == 1 && ctx.focus_ring { now = s.caret as long; }
        s.open = (1 - s.open) as i32;
        s.caret = min(max(at, 0), n - 1) as i32;
    }
    if s.open == 1 {
        let l = popup_box(b.id & 0xffffffff, i, flow.BELOW);
        let p = tree.box(l);
        p.role = access.LISTBOX as u8;
        p.name_at = b.name_at;
        p.name_len = b.name_len;
        p.ax = 1 as i32;                // at least as wide as the button
        p.maxh = px(320) as i32;
        tree.down(l);
        for k in 0..n {
            let current = k == s.caret;
            let e = item(options[k], active: ctx.focus_ring && current, key: k);
            let q = the(e);
            q.role = access.OPTION as u8;
            if current { q.state = access.SELECTED as u8; }
            if ctx.focus_ring && current && ctx.key_vk != 0 { e.scroll_here(); }
            if k == at { mark_choice(e as long); }
            if q.id == ctx.click_id { now = k; s.open = 0 as i32; set_focus(b.id, false, ctx.focus_ring); }
        }
        tree.up();
        ctx.latest = i;
        if s.open == 1 && (dismissed(p.id, i) || (!mine && ctx.press_id == 0)) { s.open = 0 as i32; }
    }
    access.expanded(b, s.open == 1);
    now
}

def mark_choice(i: long) -> void {
    tree.down(i);
    let c = tree.make(K_ICON, 99);
    let q = tree.box(c);
    icon_box(q, c, font.icon_code("check"), 14);
    q.fg = draw.ink(theme.accent) as u32;
    tree.up();
}

/** A question in front of everything else while `open`: takes and returns whether it is
open. Escape, a press beside it or `ui.close()` in its body closes it. */
def dialog(name: str, open: bool, body: () -> void, width = 420) -> bool {
    if !open { return false }
    let keep = ctx.latest;
    if ctx.modal_count == len(ctx.openers) { heap { ctx.openers += ctx.focus_id; } }
    else if ctx.modal_count >= ctx.saved_openers { ctx.openers[ctx.modal_count] = ctx.focus_id; }
    ctx.modal_count++;
    ctx.saved_openers = max(ctx.saved_openers, ctx.modal_count);
    let l = tree.layer(tree.FILL_OVER, -1, -1);
    let b = tree.box(l);
    b.place = flow.FILL as u8;
    b.dir = tree.STACK as u8;
    b.main = CENTER as u8;
    b.cross = CENTER as u8;
    b.bg = draw.ink(theme.dark ? 0x9f000000 : 0x6f101018) as u32;
    flag(b, tree.CLICK | tree.MODAL);
    access.describe(b, access.DIALOG, name);
    tree.down(l);
    let i = open_box(K_CARD, tree.COLUMN, STRETCH, -1);
    let c = tree.box(i);
    c.mw = tree.FIXED as u8;
    c.sw = px(width) as i32;
    c.maxw = (sys.width() * 64 - px(24)) as i32;
    c.maxh = (sys.height() * 64 - px(24)) as i32;
    c.bg = draw.ink(theme.raised) as u32;
    c.bc = draw.ink(theme.dark ? theme.edge : theme.border) as u32;
    c.bw = hair(1) as u16;
    c.shadow = 3 as u8;
    c.gap = px(12) as i32;
    flag(c, tree.SCROLL_Y | tree.CLICK);
    pad_box(c, 22, 20, 22, 20);
    round_box(c, theme.radius);
    if name != "" { heading(name); }
    body();
    tree.up();
    tree.up();
    ctx.latest = keep;
    if closed() { return false }
    if ctx.escape { ctx.escape = false; ctx.key_vk = 0; return false }
    ctx.click_id != b.id
}

// ------------------------------------------------------------------ toasts ----

/** Say something in the corner of the window for a few seconds. */
def toast(s: str, good = true) -> void {
    let k = 0;
    for i in 1..4 { if ctx.message_end[i] < ctx.message_end[k] { k = i } }
    let n = min(len(s), 255);
    while n > 0 && n < len(s) && s[n] as long & 0xc0 == 0x80 { n--; }
    for i in 0..n { ctx.messages[k * 256 + i] = s[i] }
    ctx.message_len[k] = n;
    ctx.message_end[k] = ctx.clock + 3600000;
    // Resolve when posting, not in the unconditional end-of-frame pass:
    // programs that never toast need neither Medium nor these icons.
    ctx.message_face = font.medium() as u8;
    ctx.message_icon[k] = font.icon_code(good ? "circle-check" : "alert-circle");
    ctx.message_good[k] = good;
    ctx.again = true;
}

def toasts() -> void {
    let any = 0;
    for i in 0..4 { if ctx.message_end[i] > ctx.clock { any++; wake(ctx.message_end[i]); } }
    if any == 0 { return; }
    let l = tree.layer(K_TOAST, 1, -1);
    let b = tree.box(l);
    b.place = flow.CORNER as u8;
    b.dir = tree.COLUMN as u8;
    b.cross = END as u8;
    b.gap = px(8) as i32;
    pad_box(b, 0, 0, 10, 10);
    flag(b, tree.NO_HIT);
    tree.down(l);
    for i in 0..4 {
        if ctx.message_end[i] > ctx.clock {
            let r = open_box(K_ROW, tree.ROW, CENTER, i);
            let e = El(r).bg(theme.raised).border(theme.edge).round(theme.radius).shadow(2).pad(14, 11).max_w(360);
            flag(the(e), tree.NO_HIT);
            icon_glyph(ctx.message_icon[i], 17).color(ctx.message_good[i] ? theme.good : theme.bad);
            let message = text(from_bytes(ctx.messages[i * 256:i * 256 + ctx.message_len[i]])).size(13);
            let m = the(message);
            m.face = ctx.message_face;
            m.role = (ctx.message_good[i] ? access.STATUS : access.ALERT) as u8;
            tree.up();
        }
    }
    tree.up();
}

// -------------------------------------------------------------- components ----

const INFO = 0;
const SUCCESS = 1;
const WARNING = 2;
const ERROR = 3;

/** A persistent message. Errors and warnings are announced immediately. */
def alert(message: str, tone = 0, key = -1) -> El {
    let i = open_box(K_ROW, tree.ROW, START, key);
    let tint = tone == SUCCESS ? theme.good : tone == WARNING ? theme.warn : tone == ERROR ? theme.bad : theme.accent;
    let glyph = tone == SUCCESS ? "circle-check" : tone == WARNING ? "triangle-alert" : tone == ERROR ? "circle-alert" : "info";
    icon(glyph, 18).color(tint);
    let m = the(text(message).grow());
    m.role = (tone == ERROR || tone == WARNING ? access.ALERT : access.STATUS) as u8;
    shut(i).pad(14, 12).gap(10).border(ctx.contrast ? theme.border : opacity(tint, 55)).bg(opacity(tint, 8)).round(theme.radius)
}

/** A loading placeholder. No repaint is requested with reduced motion. */
def skeleton(high = 18, key = -1) -> El {
    let i = tree.make(K_SPACE, key);
    ctx.latest = i;
    let shade = 5;
    if !ctx.still {
        let phase = ctx.clock / 10000 % 160;
        shade += (80 - abs(phase - 80)) / 12;
        ctx.again = true;
    }
    El(i).h(high).wide().round(theme.radius).bg(lerp(theme.surface, theme.text, shade))
}

/** A centred explanation for an empty collection. */
def empty_state(name: str, detail = "", glyph = "inbox", key = -1) -> El {
    let i = open_box(K_COLUMN, tree.COLUMN, CENTER, key);
    icon(glyph, 28).muted();
    heading(name, 3);
    if detail != "" { text(detail).muted().center().max_w(420); }
    shut(i).pad(20, 28).gap(6)
}

/** A selectable filter tag. The check mark carries the state without colour. */
def chip(s: str, on: bool, key = -1) -> bool {
    let e = button(s, icon: on ? "check" : "plus", key: key).small();
    let b = the(e);
    b.role = access.CHECKBOX as u8;
    let now = e.clicked() ? !on : on;
    access.checked(b, now);
    if now { e.border(theme.accent).bg(theme.hover).color(accent_ink()); }
    now
}

def disclosure_header(name: str, open: bool) -> bool {
    let e = button(name, icon: open ? "chevron-down" : "chevron-right").ghost().wide().pack(START);
    let now = e.clicked() ? !open : open;
    if e.focused() && (ctx.key_vk == 0x25 || ctx.key_vk == 0x27) { now = ctx.key_vk == 0x27; }
    access.expanded(the(e), now);
    now
}

/** An expandable section. Left closes, Right opens, Enter or Space toggles. */
def disclosure(name: str, open: bool, body: () -> void, key = -1) -> bool {
    let i = open_box(K_DISCLOSURE, tree.COLUMN, STRETCH, key);
    let now = disclosure_header(name, open);
    if now { column(body).pad_each(14, 0, 14, 12); }
    shut(i).gap(4).border().round(theme.radius);
    now
}

/** One open section at a time. `-1` means all closed. */
def accordion(at: long, names: [str], body: (long) -> void, key = -1) -> long {
    let i = open_box(K_DISCLOSURE, tree.COLUMN, STRETCH, key);
    let now = at >= 0 && at < len(names) ? at : -1;
    for j in 0..len(names) {
        if j > 0 { separator(); }
        let section = open_box(K_DISCLOSURE, tree.COLUMN, STRETCH, j);
        if disclosure_header(names[j], now == j) {
            now = j;
            let panel = open_box(K_COLUMN, tree.COLUMN, STRETCH, 0);
            body(j);
            shut(panel).pad_each(14, 0, 14, 12);
        } else if now == j { now = -1; }
        shut(section).gap(4);
    }
    shut(i).gap(0).border().round(theme.radius);
    now
}

/** A path of links ending in the current location. Returns a clicked index or -1. */
def breadcrumbs(parts: [str], key = -1) -> long {
    let i = open_box(K_ROW, tree.ROW, CENTER, key);
    let chosen = -1;
    for j in 0..len(parts) {
        if j > 0 { icon("chevron-right", 14).muted(); }
        if j + 1 == len(parts) { label(parts[j]); }
        else if link(parts[j]).mono().size(13).pad(2, 4).clicked() { chosen = j; }
    }
    shut(i).wrap().gap(6).accessible("Breadcrumbs");
    chosen
}

/** Navigate zero-based pages. Labels are one-based. No pages returns -1. */
def pagination(at: long, pages: long, key = -1) -> long {
    let i = open_box(K_ROW, tree.ROW, CENTER, key);
    let now = min(max(at, 0), pages - 1);
    if pages <= 0 { now = -1; }
    if icon_button("chevron-left", key: -2).accessible("Previous page").disabled(now <= 0).clicked() { now--; }
    let first = max(0, min(now - 1, pages - 3));
    let end = min(pages, first + 3);
    if first > 0 {
        if button("1", key: 0).small().ghost().clicked() { now = 0; }
        if first > 1 { caption("…"); }
    }
    for j in first..end {
        let e = button(f"{j + 1}", key: j).small();
        if j == now { e.primary(); let b = the(e); b.state = access.SELECTED as u8; }
        else { e.ghost(); }
        if e.clicked() { now = j; }
    }
    if end < pages {
        if end + 1 < pages { caption("…"); }
        if button(f"{pages}", key: pages - 1).small().ghost().clicked() { now = pages - 1; }
    }
    if icon_button("chevron-right", key: -3).accessible("Next page").disabled(now >= pages - 1).clicked() { now++; }
    shut(i).gap(3).wrap().accessible("Pagination");
    now
}

/** A search field with an accessible clear action and Escape to clear. */
def search(query: str, hint = "Search", key = -1) -> str {
    let i = open_box(K_ROW, tree.ROW, CENTER, key);
    let now = input(query, hint: hint, icon: "search");
    let field_el = last();
    if now != "" {
        if (field_el.focused() && ctx.escape) || icon_button("x").accessible("Clear search").clicked() {
            ctx.escape = false;
            ctx.key_vk = 0;
            now = "";
            field_el.focus();
        }
    }
    shut(i).gap(4);
    ctx.latest = field_el as long;
    now
}

// Case insensitive ASCII; non-ASCII sequences match literally. Stop at the
// last visible suggestion rather than allocating a filtered list every frame.
def includes(s: str, query: str) -> bool {
    if query == "" { return true }
    for i in 0..len(s) - len(query) + 1 {
        let j = 0;
        while j < len(query) {
            let a = s[i + j] as long;
            let b = query[j] as long;
            if a >= 'A' && a <= 'Z' { a += 32; }
            if b >= 'A' && b <= 'Z' { b += 32; }
            if a != b { break }
            j++;
        }
        if j == len(query) { return true }
    }
    false
}

/** An editable line with filtered suggestions. Arrow keys move the highlight;
Enter accepts it, Escape keeps the typed value. Free text is allowed. */
def autocomplete(value: str, options: [str], hint = "Search", limit = 8, key = -1) -> str {
    let now = input(value, hint: hint, icon: "search", key: key);
    let i = ctx.latest;
    let b = tree.box(i);
    let s = slot_of(b);
    let mine = ctx.focus_id == b.id;
    if mine && (now != value || (ctx.down_now && ctx.press_id == b.id)) { s.open = 1 as i32; s.v = 0; }
    if mine && ctx.key_vk == 0x28 {
        if s.open != 0 { s.v++; }
        s.open = 1 as i32;
    }
    if mine && ctx.key_vk == 0x26 { s.v = max(0, s.v - 1); }
    if s.open != 0 {
        let l = popup_box(b.id & 0xffffffff, i, flow.BELOW);
        let p = tree.box(l);
        p.role = access.LISTBOX as u8;
        p.name_at = b.name_at;
        p.name_len = b.name_len;
        p.ax = 1 as i32;
        p.maxh = px(320) as i32;
        tree.down(l);
        let matches = 0;
        for j in 0..len(options) {
            if matches >= max(limit, 1) { break }
            if !includes(options[j], now) { continue }
            let e = item(options[j], active: matches == s.v, key: j);
            the(e).role = access.OPTION as u8;
            if ctx.key_vk != 0 && matches == s.v { e.scroll_here(); }
            if e.clicked() || (matches == s.v && ctx.submit_id == b.id) {
                now = options[j];
                ctx.submit_id = 0;
                s.open = 0 as i32;
                s.caret = len(now) as i32;
                s.mark = s.caret;
                set_focus(b.id, true, ctx.focus_ring);
                break
            }
            matches++;
        }
        if matches == 0 { caption("No matches").pad(10, 8); }
        if s.v >= matches && s.v > 0 { s.v = max(0, matches - 1); }
        tree.up();
        if dismissed(p.id, i) || (!mine && ctx.press_id == 0) { s.open = 0 as i32; }
        ctx.latest = i;
    }
    access.expanded(b, s.open != 0);
    now
}

/** A virtual, selectable data grid with a fixed header. `cell` runs only for
visible rows. Give the table a height with `last().h(...)` or let it grow. */
def table(headers: [str], count: long, cell: (long, long) -> str, selected = -1, high = 36, key = -1) -> long {
    let i = open_box(K_TABLE, tree.COLUMN, STRETCH, key);
    tree.box(i).role = access.GRID as u8;
    tree.box(i).ordinal = (max(count, 0) + 1) as i32;
    let head = open_box(K_ROW, tree.ROW, CENTER, 0);
    tree.box(head).role = access.HEADER_ROW as u8;
    tree.box(head).ordinal = 1 as i32;
    for name in headers {
        let c = label(name).grow().truncate();
        the(c).role = access.COLUMN_HEADER as u8;
    }
    shut(head).pad(12, 8).bg(theme.surface);
    separator();
    let now = selected >= 0 && selected < count ? selected : -1;
    let list_id = tree.count();
    let row_height = max(24, high);
    let entry = -1;
    let rows = list(max(count, 0), row_height, j => {
        let r = El(tree.top());
        let b = the(r);
        r.pad(12, 0).hover();
        b.role = access.ROW as u8;
        b.ordinal = (j + 2) as i32;
        if j == now { r.bg(theme.hover); flag(b, tree.ACTIVE); b.state = access.SELECTED as u8; }
        for k in 0..len(headers) {
            let c = text(cell(j, k)).grow().truncate();
            the(c).role = access.CELL as u8;
        }
        if r.clicked() { now = j; }
        if r.focused() && (ctx.key_vk == 0x26 || ctx.key_vk == 0x28 || ctx.key_vk == 0x24 || ctx.key_vk == 0x23) {
            now = ctx.key_vk == 0x24 ? 0 : ctx.key_vk == 0x23 ? count - 1 : min(max(j + (ctx.key_vk == 0x26 ? -1 : 1), 0), count - 1);
            let viewport = slot_of(tree.box(list_id));
            let h = px(row_height);
            let y = min(viewport.sy as long, now * h);
            viewport.ty = max(y, (now + 1) * h - viewport.h as long) as i32;
            viewport.sy = viewport.ty;
            let state = slot_of(tree.box(i));
            state.open = 1 as i32;
            ctx.key_vk = 0;
        }
        let state = slot_of(tree.box(i));
        if state.open != 0 && now == j { set_focus(b.id, false, true); state.open = 0 as i32; }
        // Prefer focus, then the selection. If both are scrolled out of
        // the virtual window, Tab enters at the first rendered row.
        if entry < 0 || b.id == ctx.focus_id || (j == now && tree.box(entry).id != ctx.focus_id) { entry = r as long; }
    });
    if entry >= 0 { flag(tree.box(entry), tree.ROW_STOP); }
    if count == 0 { rows.h(0); empty_state("No rows"); }
    shut(i).gap(0).border().grow();
    now
}

// ------------------------------------------------------------ stateful mode ----

/** A retained set of pages and named values. App state survives page changes
and conditional rendering. Names are shared across the app, not positional. */
type App = {
    numbers: {str => long}, strings: {str => str},
    pages: {str => () -> void}, current: str, history: [str]
};

def new App() { { numbers: {}, strings: {}, pages: {}, current: "", history: [] } }

/** Register or replace a page. The first registered page is the initial one. */
def (a: App) page(name: str, render: () -> void) -> void {
    if len(a.pages) == 0 { a.current = name; }
    a.pages[name] = render;
    redraw();
}

def (a: App) route() -> str { a.current }

/** Move to a registered page; an unknown name leaves the current page intact. */
def (a: App) navigate(name: str) -> bool {
    if !(name in a.pages) { return false }
    if name != a.current {
        a.history += a.current;
        a.current = name;
        focus_nothing();
        redraw();
    }
    true
}

/** Return to the preceding page. False at the start of history. */
def (a: App) back() -> bool {
    if len(a.history) == 0 { return false }
    a.current = a.history.pop()!;
    focus_nothing();
    redraw();
    true
}

def widget_key(name: str) -> long {
    let h = 0x1b873593;
    for c in name { h = (h ^ c as long) * 0x100000001b3; }
    h & 0x7fffffffffffffff
}

/** Describe just the active page, inside a stable scope. Use in a custom shell. */
def (a: App) view() -> void {
    if let some(render) = a.pages[a.current] {
        let i = open_box(K_PAGE, tree.COLUMN, STRETCH, widget_key(a.current));
        render();
        shut(i).wide().grow().gap(ctx.page_gap);
    }
}

/** Run the active page until the window closes. */
def (a: App) run() -> void { while frame() { a.view(); } }

/** Read or initialize a named number. Use zero and one for a flag. */
def (a: App) get(name: str, first = 0) -> long {
    if let some(v) = a.numbers[name] { return v }
    a.numbers[name] = first;
    first
}

/** Read or initialize named text. */
def (a: App) value(name: str, first = "") -> str {
    if let some(v) = a.strings[name] { return v }
    a.strings[name] = first;
    first
}

def (a: App) set(name: str, v: long) -> void {
    if let some(old) = a.numbers[name] { if old == v { return; } }
    a.numbers[name] = v;
    redraw();
}

def (a: App) set_text(name: str, v: str) -> void {
    if let some(old) = a.strings[name] { if old == v { return; } }
    a.strings[name] = v;
    redraw();
}

/** Forget one name, including both numeric and text values. */
def (a: App) reset(name: str) -> void {
    a.numbers.remove(name);
    a.strings.remove(name);
    redraw();
}

/** Forget all values. Pages and navigation history stay registered. */
def (a: App) clear() -> void {
    a.numbers.clear();
    a.strings.clear();
    redraw();
}

def (a: App) input(name: str, hint = "", first = "", secret = false) -> str {
    let now = input(a.value(name, first), hint: hint, secret: secret, key: widget_key(name));
    if hint == "" { last().accessible(name); }
    a.set_text(name, now);
    now
}

def (a: App) toggle(name: str, label: str, first = false) -> bool {
    let now = toggle(label, a.get(name, first ? 1 : 0) != 0, key: widget_key(name));
    a.set(name, now ? 1 : 0);
    now
}

def (a: App) checkbox(name: str, label: str, first = false) -> bool {
    let now = checkbox(label, a.get(name, first ? 1 : 0) != 0, key: widget_key(name));
    a.set(name, now ? 1 : 0);
    now
}

def (a: App) tabs(name: str, labels: [str], first = 0) -> long {
    let now = tabs(a.get(name, first), labels, key: widget_key(name));
    last().accessible(name);
    a.set(name, now);
    now
}

def (a: App) select(name: str, options: [str], first = 0) -> long {
    let now = select(a.get(name, first), options, key: widget_key(name));
    last().accessible(name);
    a.set(name, now);
    now
}

def (a: App) slider(name: str, lo: long, hi: long, first = 0) -> long {
    let now = slider(a.get(name, first), lo, hi, key: widget_key(name));
    last().accessible(name);
    a.set(name, now);
    now
}

def (a: App) disclosure(name: str, label: str, body: () -> void, first = false) -> bool {
    let now = disclosure(label, a.get(name, first ? 1 : 0) != 0, body, key: widget_key(name));
    a.set(name, now ? 1 : 0);
    now
}

// ------------------------------------------------------------------- state ----

/** `to`, but a change of it takes about `ms` to arrive: for animating anything. It starts
there, or at `from`: `ui.smooth(1.0, from: 0.0)` is an entrance. */
def smooth(to: float, ms = 200, from = -1.0e30, key = -1) -> float {
    let s = tree.slot(tree.cell(K_SMOOTH, key));
    let goal = (to * 65536.0) as long;
    if ctx.still || ms <= 0 { s.v = goal; s.count = 1 as i32; return to }
    if s.count == 0 { s.v = from < -1.0e29 ? goal : (from * 65536.0) as long; s.count = 1 as i32; }
    if s.v == goal { s.count = 1 as i32; return to }
    let step = s.count == 2 ? min(ctx.clock - s.t, 40000) : 16000;
    s.t = ctx.clock;
    s.count = 2 as i32;
    ctx.again = true;
    if step == 0 { return s.v as float / 65536.0 }      // the same frame, described again
    let left = goal - s.v;
    let move = left * min(step * 3 / max(ms, 1), 1000) / 1000;
    s.v = move == 0 || abs(left - move) < abs(goal) / 2000 + 64 ? goal : s.v + move;
    s.v as float / 65536.0
}
/** The value being dragged, or -1: for showing where it can go. */
def dragging() -> long { ctx.dropping ? -1 : ctx.carried }

/** A number (or an index, or a truth) that belongs to this place in the window, for a
component that wants to remember something its caller need not know about. It starts
as `first` and is forgotten when the place is no longer described. */
def state(first = 0, key = -1) -> Cell {
    let i = tree.cell(K_CELL, key);
    let s = tree.slot(i);
    if s.count == 0 { s.count = 1 as i32; s.v = first; }
    Cell(i)
}
def (c: Cell) get() -> long { tree.slot(c as long).v }
def (c: Cell) set(v: long) -> void { let s = tree.slot(c as long); if s.v != v { s.v = v; ctx.again = true; } }
def (c: Cell) on() -> bool { tree.slot(c as long).v != 0 }
def (c: Cell) flip() -> void { let s = tree.slot(c as long); s.v = s.v == 0 ? 1 : 0; ctx.again = true; }

// ------------------------------------------------------------------ canvas ----

/** A picture of your own, `high` pixels high and as wide as there is room (or `wide`).
`body` draws on it, in logical pixels from its top left corner. */
def canvas(high: long, body: (Canvas) -> void, wide = 0) -> El {
    let i = tree.make(K_CANVAS, -1);
    let b = tree.box(i);
    flag(b, tree.SIZED | tree.CLIP);
    if wide > 0 { El(i).w(wide); } else { b.mw = tree.GROW as u8; b.sw = 1 as i32; }
    if high > 0 { El(i).h(high); } else { b.mh = tree.GROW as u8; b.sh = 1 as i32; }
    record(i, body);
    ctx.latest = i;
    El(i)
}

/** Draw over the background of a row, column, stack or grid, before its children.
Clips the drawing to the box without changing layout or hit testing. */
def (e: El) backdrop(body: (Canvas) -> void) -> El {
    // In a discarded growth pass the last slot may already have been
    // reused by a child. Only inspect the kind on a complete pass.
    if tree.crowded() { return e }
    let b = the(e);
    assert b.kind >= K_ROW && b.kind <= K_GRID, "backdrop requires a layout container";
    flag(b, tree.SIZED | tree.BACKDROP);
    record(e as long, body);
    e
}

def record(i: long, body: (Canvas) -> void) -> void {
    let b = tree.box(i);
    let s = slot_of(b);
    b.cmd = draw.commands() as i32;
    if s.w > 0 && s.h > 0 { body(Canvas(i)); }
    paint_to(i);
}

def pt(v: float) -> i32 { let k = v * ctx.zoom as float; (k < 0.0 ? k - 0.5 : k + 0.5) as long as i32 }

def (c: Canvas) width() -> float { slot_of(tree.box(c as long)).w as float / ctx.zoom as float }
def (c: Canvas) height() -> float { slot_of(tree.box(c as long)).h as float / ctx.zoom as float }
/** The pointer's place on the canvas. */
def (c: Canvas) pointer_x() -> float { (ctx.mx - slot_of(tree.box(c as long)).x as long) as float / ctx.zoom as float }
def (c: Canvas) pointer_y() -> float { (ctx.my - slot_of(tree.box(c as long)).y as long) as float / ctx.zoom as float }
def (c: Canvas) hovered() -> bool { El(c as long).hovered() }

/** Stamp a bitmap at its natural logical size. One atlas entry per source
and version, shared across all placements. Bump version after editing pixels. */
def (c: Canvas) blit(im: img.Image, x: float, y: float, version = 0) -> void {
    let w = im.w;
    let h = im.h;
    if w <= 0 || h <= 0 || w > paint.IMAGES || h > paint.IMAGES || im.px.length < 4 * w * h { return; }
    let data = ptr_addr(&im.px[0]);
    let key = tree.mix_id(tree.mix_id(data, version + 1), (w << 38) | (h << 6));
    ctx.images_used = true;
    let slot = paint.image_find(key);
    if slot < 0 { slot = paint.image_put(key, data, w, h, w, h); }
    if slot < 0 { ctx.again = true; return; }
    let q = draw.command(paint.IMAGE);
    q.x = pt(x);
    q.y = pt(y);
    q.w = px(w) as i32;
    q.h = px(h) as i32;
    q.u = paint.image_x(slot) as u16;
    q.v = paint.image_y(slot) as u16;
    q.uw = w as u16;
    q.uh = h as u16;
    q.c0 = 0xffffffff as u32;
}

def (c: Canvas) line(x0: float, y0: float, x1: float, y1: float, color: long, width = 1.5) -> void {
    let q = draw.command(paint.LINE);
    q.x = pt(x0);
    q.y = pt(y0);
    q.w = (pt(x1) as long - q.x as long) as i32;
    q.h = (pt(y1) as long - q.y as long) as i32;
    q.p0 = pt(width);
    q.c0 = draw.ink(color) as u32;
}

def (c: Canvas) rect(x: float, y: float, w: float, h: float, color: long, round = 0.0) -> void {
    let q = draw.command(paint.RECT);
    q.x = pt(x);
    q.y = pt(y);
    q.w = pt(w);
    q.h = pt(h);
    q.c0 = draw.ink(color) as u32;
    q.c1 = q.c0;
    let r = max(min(pt(round) as long, min(q.w as long, q.h as long) / 2), 0) as u16;
    q.r0 = r;
    q.r1 = r;
    q.r2 = r;
    q.r3 = r;
}

/** A rectangle that goes from one colour to another, downwards. */
def (c: Canvas) gradient(x: float, y: float, w: float, h: float, top: long, bottom: long, round = 0.0) -> void {
    c.rect(x, y, w, h, top, round);
    let q = draw.command_last();
    q.c1 = draw.ink(bottom) as u32;
}

def (c: Canvas) circle(x: float, y: float, r: float, color: long) -> void { c.rect(x - r, y - r, r * 2.0, r * 2.0, color, r); }

/** A ring, or the part of one that starts at `from` and goes `turn` round (in whole
turns, clockwise from the top). */
def (c: Canvas) ring(x: float, y: float, r: float, color: long, width = 4.0, from = 0.0, turn = 1.0) -> void {
    if turn <= 0.0 { return; }
    let q = draw.command(paint.ARC);
    q.x = pt(x - r);
    q.y = pt(y - r);
    q.w = pt(r * 2.0);
    q.h = q.w;
    q.p0 = pt(width);
    q.c0 = draw.ink(color) as u32;
    let part = turn >= 1.0 ? 0xffff : min((turn * 65536.0) as long, 0xfffe);
    let start = ((from * 65536.0) as long) & 0xffff;
    q.p1 = (start | (part << 16)) as i32;
}

/** Words with their baseline at y; x is their START, CENTER or END. */
def (c: Canvas) text(s: str, x: float, y: float, color: long, size = 12, align = 0) -> void {
    let at = tree.text_room(s);
    if at < 0 { return; }
    let q = draw.command(draw.TEXT_CMD);
    q.x = pt(x);
    q.y = (pt(y) as long + 32 >> 6 << 6) as i32;
    q.p0 = at as i32;
    q.u = len(s) as u16;
    q.p1 = (size * ctx.zoom) as i32;
    q.uw = font.REGULAR as u16;
    q.uh = align as u16;
    q.c0 = draw.ink(color) as u32;
}

/** What is under the line from x0, y0 to x1, y1, down to `floor`: `top` fades into
`bottom`, which is reached there. */
def (c: Canvas) area(x0: float, y0: float, x1: float, y1: float, floor: float, top: long, bottom: long) -> void {
    let q = draw.command(paint.AREA);
    q.x = (pt(x0) as long + 32 >> 6 << 6) as i32;
    q.w = ((pt(x1) as long + 32 >> 6 << 6) - q.x as long) as i32;
    q.y = 0 as i32;
    q.h = pt(floor);
    q.p0 = pt(y0);
    q.p1 = pt(y1);
    q.c0 = draw.ink(top) as u32;
    q.c1 = draw.ink(bottom) as u32;
}

// The value at x (in steps between points) of a smooth curve that never overshoots.
def curve(v: [float], x: float) -> float {
    let n = len(v);
    let i = max(min(x as long, n - 2), 0);
    let t = x - i as float;
    let d1 = v[i + 1] - v[i];
    let d0 = i > 0 ? v[i] - v[i - 1] : d1;
    let d2 = i + 2 < n ? v[i + 2] - v[i + 1] : d1;
    let m0 = d0 * d1 <= 0.0 ? 0.0 : 2.0 * d0 * d1 / (d0 + d1);
    let m1 = d1 * d2 <= 0.0 ? 0.0 : 2.0 * d1 * d2 / (d1 + d2);
    let t2 = t * t;
    let t3 = t2 * t;
    v[i] * (2.0 * t3 - 3.0 * t2 + 1.0) + m0 * (t3 - 2.0 * t2 + t) + v[i + 1] * (3.0 * t2 - 2.0 * t3) + m1 * (t3 - t2)
}

/** A line through `values`, smooth, with a soft fill below. */
def plot(values: [float], high = 160, color = -1, fill = true) -> El {
    let k = color < 0 ? theme.accent : color;
    canvas(high, c => {
        let n = len(values);
        if n < 2 { return; }
        let lo = values[0];
        let hi = values[0];
        for v in values { if v < lo { lo = v } if v > hi { hi = v } }
        let w = c.width();
        let h = c.height();
        let span = hi - lo <= 0.0 ? 1.0 : hi - lo;
        let foot = fill ? h : h - 3.0;
        let scale = (h - (fill ? h * 0.18 : 6.0) - 3.0) / span;
        let base = h - (fill ? h * 0.15 : 3.0);
        // a step of a few device pixels, so that it is smooth at any size
        let steps = max((w / 4.0) as long, 1);
        let px0 = 0.0;
        let py0 = base - (values[0] - lo) * scale;
        for i in 1..steps + 1 {
            let x = w * i as float / steps as float;
            let y = base - (curve(values, x / w * (n - 1) as float) - lo) * scale;
            if fill { c.area(px0, py0, x, y, foot, opacity(k, 26), opacity(k, 0)); }
            px0 = x;
            py0 = y;
        }
        px0 = 0.0;
        py0 = base - (values[0] - lo) * scale;
        for i in 1..steps + 1 {
            let x = w * i as float / steps as float;
            let y = base - (curve(values, x / w * (n - 1) as float) - lo) * scale;
            c.line(px0, py0, x, y, k, 2.0);
            px0 = x;
            py0 = y;
        }
        if c.hovered() {
            // the nearest point
            let at = max(min((c.pointer_x() / w * (n - 1) as float + 0.5) as long, n - 1), 0);
            let x = w * at as float / (n - 1) as float;
            let y = base - (values[at] - lo) * scale;
            c.line(x, 0.0, x, h, opacity(theme.muted, 35), 1.0);
            c.circle(x, y, 5.0, theme.surface);
            c.circle(x, y, 3.5, k);
        }
    })
}

/** A column for each of `values`, with a name under each when there are any. */
def bars(values: [float], names: [str], high = 160, color = -1) -> El {
    let k = color < 0 ? theme.accent : color;
    canvas(high, c => {
        let n = len(values);
        if n == 0 { return; }
        let hi = 0.0;
        for v in values { if v > hi { hi = v } }
        let named = len(names) >= n;
        let h = c.height() - (named ? 20.0 : 0.0);
        let each = c.width() / n as float;
        let w = each * 0.62 > 44.0 ? 44.0 : each * 0.62;
        let over = c.hovered() && c.pointer_x() >= 0.0 ? (c.pointer_x() / each) as long : -1;
        for i in 0..n {
            let t = hi <= 0.0 ? 0.0 : values[i] / hi * (h - 4.0);
            let x = each * i as float + (each - w) / 2.0;
            c.gradient(x, h - t, w, t, i == over ? lerp(k, theme.text, 15) : k, opacity(k, 70), 4.0);
            if named { c.text(names[i], x + w / 2.0, h + 16.0, theme.muted, 11, align: CENTER); }
        }
    })
}

// ------------------------------------------------------------------- tests ----
//
// A headless window runs a program the way a person would:
//     ui.headless(400, 300);
//     .. a frame ..; ui.send_click("Save"); .. a frame ..

/** The first element of the last frame that shows `s`: its middle in device pixels,
x << 32 | y, or -1. */
def find(s: str) -> long {
    let t = s;
    let p: *long = ptr_from(ptr_addr(&t));
    for i in 0..tree.count() {
        let b = tree.box(i);
        let k = slot_of(b);
        if k.w > 0 && k.h > 0 {
            let match_text = b.len == len(s) && equal_text(b.text as long, *p + 8, len(s));
            let match_name = b.name_len > 0 && b.name_len == len(s) && equal_text(b.name_at as long, *p + 8, len(s));
            if match_text || match_name { return ((k.x as long + k.w as long / 2 >> 6) << 32) | (k.y as long + k.h as long / 2 >> 6) }
        }
    };
    -1
}

def equal_text(at: long, p: long, n: long) -> bool {
    let from = tree.text_at(at);
    for j in 0..n { if mem.load8(from + j) != mem.load8(p + j) { return false } }
    true
}

def send_move(x: long, y: long) -> void { ev.push(ev.MOVE, x, y); }
def send_press(x: long, y: long, right = false) -> void { ev.push(ev.BUTTON, x, y, right ? ev.RIGHT : ev.LEFT, 1); }
def send_release(x: long, y: long, right = false) -> void { ev.push(ev.BUTTON, x, y, right ? ev.RIGHT : ev.LEFT, 0); }
/** Click the element that shows `s`; false when there is none. */
def send_click(s: str) -> bool {
    let at = find(s);
    if at < 0 { return false }
    send_move(at >> 32, at & 0xffffffff);
    send_press(at >> 32, at & 0xffffffff);
    send_release(at >> 32, at & 0xffffffff);
    true
}
def send_text(s: str) -> void { queue_text(ctx.events, s); }
def queue_text(q: ev.Queue, s: str) -> void {
    let t = s;
    let p: *long = ptr_from(ptr_addr(&t));
    let at = *p + 8;
    let end = at + len(t);
    while at < end { at = type_set.step(at, end); ev.enqueue(q, ev.TEXT, type_set.point(), 0); }
}
/** Press and release a key, named as for `key`. */
def send_key(combo: str) -> void { queue_key(ctx.events, combo); }
def queue_key(q: ev.Queue, combo: str) -> void {
    let m = 0;
    let from = 0;
    for i in 0..len(combo) {
        if combo[i] == '+' && i > from {
            let c = combo[from];
            m = m | (c == 'c' ? ev.CTRL : c == 'a' ? ev.ALT : c == 's' && combo[from + 1] == 'h' ? ev.SHIFT : ev.SUPER);
            from = i + 1;
        }
    }
    let vk = key_code(combo, from);
    if vk == 0 { return; }
    if vk < 0 { ev.enqueue(q, ev.TEXT, -vk, m); return; }
    ev.enqueue(q, ev.KEY, vk, 1, m);
    ev.enqueue(q, ev.KEY, vk, 0, 0);    // release the entire synthetic chord
}
def send_wheel(dy: long) -> void { ev.wheel(ctx.events, ctx.mx >> 6, ctx.my >> 6, dy); }

/** Write what the window shows to a PNG file. */
def screenshot(path: str) -> bool {
    if ctx.offscreen { return false }
    let ok = false;
    region { ok = save_picture(path); }
    ok
}

def save_picture(path: str) -> bool {
    let w = sys.width();
    let h = sys.height();
    let im = img.create(w, h);
    let to = ptr_addr(&im.px[0]);
    if sys.read_back(to) { return im.save(path) is Ok<void> }
    let from: *u32 = ptr_from(sys.pixels());
    let q: *u32 = ptr_from(to);
    for i in 0..w * h {
        let c = *from as long;
        *q = (((c >> 16) & 255) | (c & 0xff00) | ((c & 255) << 16) | 0xff000000) as u32;
        q += 1;
        from += 1;
    }
    im.save(path) is Ok<void>
}
