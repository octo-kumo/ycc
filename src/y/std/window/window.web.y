// The browser window: one canvas that fills the page. The page, not the
// program, chooses its size. See window_web.js for input and frame pacing.
//
// Programs link precompiled units by function number, so an overlay only adds
// declarations after the base ones: no imports here. Base functions can't name
// a variable declared below them, and reach the page's state with a call.

def x_open(title: str, width: long, height: long, scale: long) -> Result<Window, Error> {
    if !web_start() { fail { message: "a window needs a browser page" } }
    let page = web_page();
    if web_call("window.open", web_text(title), len(title), ptr_addr(&page.block[0])) != 1 { fail { message: "a page has one window" } }
    references++;
    page.density = page.block[2];
    let zoom = scale == 0 ? page.density : scale;
    let w = create(title, width, height, zoom, 1);
    w.px = page.block[0];
    w.py = page.block[1];
    if page.block[3] { emit(w, FOCUS, 1) }
    w
}

def x_destroy(w: Window, native_gone: bool) -> void {
    web_call("window.close");
    references--;
}

def name_window(w: Window) -> void { web_call("window.title", web_text(w.title), len(w.title)); }

// The page owns its size and visibility.
def x_resize(w: Window, width: long, height: long) -> void { }
def x_visible(w: Window, visible: bool) -> void { }

def x_cursor(w: Window, cursor: long) -> bool { web_call("window.cursor", cursor); true }

def x_fullscreen(w: Window, enabled: bool) -> void { web_call("window.fullscreen", enabled ? 1 : 0); }

// Parks the thread until the next display refresh if a frame was presented
// since the last one, so a redraw loop runs once per refresh.
def x_pump() -> void {
    if references == 0 { return; }
    let page = web_page();
    let more = true;
    while more {
        let n = web_call("window.poll", ptr_addr(&page.block[0]), 64);
        let some(w) = web_window() else { return; }
        for i in 0..n {
            let k = 5 * i;
            let scale = page.block[k + 3];
            if page.block[k] == RESIZE {
                // Keep a density set by the program until the display's changes.
                if scale == page.density { scale = w.zoom } else { page.density = scale }
            }
            emit(w, page.block[k], page.block[k + 1], page.block[k + 2], scale, page.block[k + 4]);
        }
        more = n == 64;
    }
}

def web_window() -> Window? {
    for w in windows { if w.handle != 0 { return some(w) } }
    none
}

def x_wait(delay: long) -> bool { web_call("window.wait", delay) >= 0 }

/** Request one later redraw. Each window retains its earliest pending deadline.
Frames start on a display refresh, so accept the one just before the deadline
instead of missing it by a fraction of a millisecond. */
def (w: Window) invalidate_after(ms: long) -> void {
    if w.closed { return; }
    if ms <= 4 { w.invalidate(); return; }
    let due = clock_us() + min(ms, 2147483647) * 1000 - (w.simulated ? 0 : 4000);
    if w.deadline == 0 || due < w.deadline { w.deadline = due; }
}

// ----- The page -----

embed WEB_SCRIPT from "window_web.js";

type WebPage = { block: [long], density: long, handles: { str => long } };
let web_shared: WebPage = { block: [], density: 64, handles: {} };

// The event block holds 64 events of five numbers.
def web_page() -> WebPage {
    while len(web_shared.block) < 320 { web_shared.block += 0; }
    web_shared
}

// The address of a string's bytes, after its length word.
def web_text(s: str) -> long { let t = s; let p: *long = ptr_from(ptr_addr(&t)); *p + 8 }

// Call a host function, resolving its name once. Zero without one.
def web_call(name: str, a = 0, b = 0, c = 0, d = 0) -> long {
    let handle = web_shared.handles[name] ?? 0;
    if handle == 0 {
        let p: *byte = ptr_from(web_text(name));
        handle = os_call("y_os_host_sym", p, len(name));
        if handle <= 0 { return 0 }
        web_shared.handles[name] = handle;
    }
    let args: [long; 4] = [a, b, c, d];
    os_call("y_os_host_call", handle, &args[0], 4)
}

// Loads the script when a program opens a window, so a headless one never does.
def web_start() -> bool {
    let out: [byte; 16] = [0; 16];
    web_call("web.eval", web_text(WEB_SCRIPT), len(WEB_SCRIPT), ptr_addr(&out[0]), len(out)) == 2 && out[0] == 'o'
}
