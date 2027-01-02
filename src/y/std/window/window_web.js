// std/window/window_web.js -- the browser's half of window.web.y: one canvas that fills
// the page, DOM input in std.window's raw event format, and waits paced by the display.
// window.web.y evaluates this on open; it registers the window.* host functions.
(() => {
  const host = globalThis.__ywebHost;
  if (!host || typeof host.register !== 'function' || typeof document === 'undefined') return 'no';
  const previous = globalThis.__ywindow;
  if (previous) {
    if (previous.host === host) return 'ok';
    previous.close(); // the page ran the program again
  }
  const KEY = 1, TEXT = 2, MOVE = 3, BUTTON = 4, WHEEL = 5, RESIZE = 6, FOCUS = 7, EXPOSE = 9, SUSPEND = 10, FULLSCREEN = 11;
  const mac = /Mac|iP(hone|ad|od)/.test(navigator.platform || navigator.userAgent);
  const utf8 = new TextDecoder();
  let canvas = null, abort = null, resizes = null, queue = [], wake = null;
  let painted = false, ticks = [], frame = 0;
  let held = 0, down = new Map(), width = 0, height = 0, scale = 1, full = false, hidden = false;

  function push(kind, a = 0, b = 0, c = 0, d = 0) {
    const last = queue[queue.length - 1];
    if (last && last[0] === kind) {
      if (kind === MOVE || kind === RESIZE || kind === EXPOSE) queue.pop();
      else if (kind === WHEEL) { c += last[3]; d += last[4]; queue.pop(); }
    }
    queue.push([kind, a, b, c, d]);
    if (wake) { const w = wake; wake = null; w(); }
  }

  // ---- input ----
  // Commands use the platform's own modifier: Command on a Mac is CTRL here.
  const mods = (e) => (e.shiftKey ? 1 : 0) | ((mac ? e.metaKey : e.ctrlKey) ? 2 : 0) | (e.altKey ? 4 : 0) | ((mac ? e.ctrlKey : e.metaKey) ? 8 : 0);
  const CTRL = mac ? 91 : 17, SUPER = mac ? 17 : 91;
  const CODES = {
    Backspace: 8, Tab: 9, Enter: 13, NumpadEnter: 13, Escape: 27, Space: 32, PageUp: 33, PageDown: 34, End: 35, Home: 36,
    ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Insert: 45, Delete: 46,
    ShiftLeft: 16, ShiftRight: 16, ControlLeft: CTRL, ControlRight: CTRL, AltLeft: 18, AltRight: 18, MetaLeft: SUPER, MetaRight: SUPER,
    Semicolon: 186, Equal: 187, Comma: 188, Minus: 189, Period: 190, Slash: 191, Backquote: 192,
    BracketLeft: 219, Backslash: 220, BracketRight: 221, Quote: 222,
  };
  const SIGNS = { ';': 186, '=': 187, ',': 188, '-': 189, '.': 190, '/': 191, '`': 192, '[': 219, '\\': 220, ']': 221, "'": 222 };
  // The layout's letter or sign first, then the physical key.
  function virtual(e) {
    if (/^[a-z]$/i.test(e.key)) return e.key.toUpperCase().charCodeAt(0);
    if (!e.code.startsWith('Numpad') && SIGNS[e.key]) return SIGNS[e.key];
    if (CODES[e.code]) return CODES[e.code];
    let m;
    if ((m = /^Key([A-Z])$/.exec(e.code)) || (m = /^Digit([0-9])$/.exec(e.code))) return m[1].charCodeAt(0);
    if ((m = /^Numpad([0-9])$/.exec(e.code))) return 96 + Number(m[1]);
    if ((m = /^F([0-9]+)$/.exec(e.code))) return 111 + Number(m[1]);
    return CODES[e.key] || 0;
  }
  // Reload, tabs, the address bar and developer tools stay the browser's.
  const reserved = (e) => e.code === 'F5' || (mods(e) & 10) !== 0 && (e.shiftKey || /^[rtwnlq]$/i.test(e.key));
  function editing(e) { // another control on a custom page has the keyboard
    const t = e.target;
    return t !== canvas && t instanceof Element && t.matches('input, textarea, select, button, [contenteditable]');
  }
  function press(e) {
    if (e.isComposing || e.key === 'Dead' || e.key === 'Process' || editing(e) || reserved(e)) return;
    const k = virtual(e), m = mods(e);
    if (k) { down.set(e.code, k); push(KEY, k, 1, m, e.repeat ? 1 : 0); }
    const alt = e.getModifierState && e.getModifierState('AltGraph');
    if ((m & 10) === 0 || alt) for (const ch of [...e.key].length === 1 ? e.key : '') push(TEXT, ch.codePointAt(0), m);
    e.preventDefault();
  }
  // Release what was pressed, even if the layout or modifiers changed since.
  function release(e) {
    const k = down.get(e.code);
    if (k === undefined) return;
    down.delete(e.code);
    push(KEY, k, 0, mods(e));
    // macOS reports no keyup for a letter released while Command is down.
    if (mac && /^Meta/.test(e.code)) {
      for (const [code, key] of down) if (/^(Key|Digit)/.test(code)) { down.delete(code); push(KEY, key, 0, mods(e)); }
    }
  }
  const at = (e) => {
    const r = canvas.getBoundingClientRect();
    return [Math.floor((e.clientX - r.left) * width / (r.width || 1)), Math.floor((e.clientY - r.top) * height / (r.height || 1))];
  };
  // DOM masks already agree with LEFT, RIGHT and MIDDLE. Chorded buttons
  // arrive as pointermove, so compare the whole mask every time.
  function pointer(e) {
    if (!canvas) return;
    const [x, y] = at(e), now = e.type === 'pointercancel' ? 0 : e.buttons & 7, changed = now ^ held;
    if (!changed) { push(MOVE, x, y); return; }
    held = now;
    for (const bit of [1, 2, 4]) if (changed & bit) push(BUTTON, x, y, bit, now & bit ? 1 : 0);
  }
  function blur() { held = 0; down.clear(); push(FOCUS, 0); }

  function measure(entry) {
    const r = canvas.getBoundingClientRect(), box = entry && entry.devicePixelContentBoxSize && entry.devicePixelContentBoxSize[0];
    const ratio = Math.min(8, Math.max(0.5, devicePixelRatio || 1));
    // The box is exact where rounding isn't. Emulated displays report it in CSS pixels.
    const exact = (css, side) => { const n = Math.round(css * ratio); return Math.max(1, box && Math.abs(box[side] - n) <= 1 ? box[side] : n); };
    const w = exact(r.width, 'inlineSize'), h = exact(r.height, 'blockSize');
    if (w === width && h === height && ratio === scale) return;
    width = w; height = h; scale = ratio;
    push(RESIZE, w, h, Math.round(ratio * 64));
  }

  function listen(signal) {
    addEventListener('keydown', press, { signal });
    addEventListener('keyup', release, { signal });
    canvas.addEventListener('pointerdown', (e) => {
      e.preventDefault(); // also keeps middle-click from starting autoscroll
      canvas.focus({ preventScroll: true });
      try { canvas.setPointerCapture(e.pointerId); } catch (err) { /* the pointer is already gone */ }
      pointer(e);
    }, { signal });
    for (const kind of ['pointermove', 'pointerup', 'pointercancel']) canvas.addEventListener(kind, pointer, { signal });
    canvas.addEventListener('pointerleave', () => { if (!held) push(MOVE, -1, -1); }, { signal });
    for (const kind of ['contextmenu', 'auxclick', 'dragstart']) canvas.addEventListener(kind, (e) => e.preventDefault(), { signal });
    canvas.addEventListener('wheel', (e) => {
      e.preventDefault();
      // A wheel notch is 56 logical pixels on native targets and about 100 here.
      const k = (e.deltaMode === 1 ? 33 : e.deltaMode === 2 ? innerHeight : 1) * 0.56 * 64;
      push(WHEEL, ...at(e), Math.round(e.deltaX * k), Math.round(e.deltaY * k));
    }, { passive: false, signal });
    addEventListener('blur', blur, { signal });
    addEventListener('focus', () => push(FOCUS, 1), { signal });
    document.addEventListener('visibilitychange', () => {
      const now = document.visibilityState === 'hidden';
      if (now === hidden) return;
      hidden = now;
      if (hidden) blur();
      push(SUSPEND, hidden ? 1 : 0);
      if (!hidden && document.hasFocus()) push(FOCUS, 1);
    }, { signal });
    document.addEventListener('fullscreenchange', () => {
      const now = document.fullscreenElement !== null;
      if (now === full) return;
      full = now;
      // Where supported, Esc reaches the program and holding it leaves.
      if (navigator.keyboard && navigator.keyboard.lock) {
        if (full) navigator.keyboard.lock(['Escape']).catch(() => {}); else navigator.keyboard.unlock();
      }
      push(FULLSCREEN, full ? 1 : 0);
    }, { signal });
    resizes = new ResizeObserver((entries) => measure(entries[entries.length - 1]));
    try { resizes.observe(canvas, { box: 'device-pixel-content-box' }); } catch (e) { resizes.observe(canvas); }
    // Moving between displays can change density without changing the CSS size.
    addEventListener('resize', () => measure(), { signal });
  }

  function close() {
    if (abort) abort.abort();
    if (resizes) resizes.disconnect();
    if (frame) cancelAnimationFrame(frame);
    if (canvas) canvas.remove();
    canvas = page.canvas = abort = resizes = null;
    queue = []; painted = false; frame = 0;
    held = 0; down.clear(); width = height = 0; scale = 1; full = hidden = false;
    for (const t of ticks.splice(0)) t();
    if (wake) { const w = wake; wake = null; w(); }
  }

  function drain(to, room) {
    const n = Math.min(queue.length, room);
    const out = new BigInt64Array(host.memory.buffer, to, n * 5);
    for (let i = 0; i < n; i++) for (let k = 0; k < 5; k++) out[i * 5 + k] = BigInt(queue[i][k]);
    queue.splice(0, n);
    return n;
  }

  // The presentation device draws to this canvas and reports each frame.
  const page = globalThis.__ywindow = {
    host, canvas: null, close,
    paint() {
      if (painted || !canvas) return;
      painted = true;
      frame = requestAnimationFrame(() => {
        frame = 0;
        painted = false;
        for (const t of ticks.splice(0)) t();
      });
    },
  };

  const text = (p, n) => utf8.decode(new Uint8Array(host.memory.buffer, p, n).slice());
  const on = (name, fn) => host.register('window.' + name, (args) => fn(...args.map(Number)));
  // title, out -> width, height, scale in 64ths, focused
  on('open', (p, n, out) => {
    if (canvas) return 0;
    if (n) document.title = text(p, n);
    canvas = page.canvas = document.createElement('canvas');
    canvas.id = 'ywindow';
    canvas.tabIndex = 0;
    canvas.setAttribute('aria-label', document.title);
    canvas.style.cssText = 'position:fixed;inset:0;width:100%;height:100%;display:block;outline:none;touch-action:none;user-select:none';
    (document.getElementById('stage') || document.body).append(canvas);
    if (globalThis.__ywebGuiOpened) globalThis.__ywebGuiOpened();
    const old = document.getElementById('ycanvas');
    if (old) old.style.display = 'none';
    abort = new AbortController();
    hidden = document.visibilityState === 'hidden';
    measure();
    queue = [];
    listen(abort.signal);
    canvas.focus({ preventScroll: true });
    new BigInt64Array(host.memory.buffer, out, 4).set([width, height, Math.round(scale * 64), document.hasFocus() ? 1 : 0].map(BigInt));
    return 1;
  });
  // After a presented frame, hold the program until the display wants another.
  on('poll', (to, room) => (painted ? new Promise((done) => ticks.push(() => done(drain(to, room)))) : drain(to, room)));
  on('wait', (ms) => (queue.length || !canvas ? 0 : new Promise((done) => {
    let timer = 0;
    const end = () => { clearTimeout(timer); if (wake === end) wake = null; done(0); };
    wake = end;
    if (ms >= 0) timer = setTimeout(end, Math.min(ms, 1e9));
  })));
  on('title', (p, n) => { document.title = text(p, n); if (canvas) canvas.setAttribute('aria-label', document.title); });
  on('cursor', (i) => { if (canvas) canvas.style.cursor = ['default', 'pointer', 'text', 'crosshair'][i] || 'default'; });
  // A browser grants this only soon after a key or click. fullscreenchange
  // reports the actual state; a refusal changes nothing.
  on('fullscreen', (enabled) => {
    const root = document.documentElement;
    const asked = enabled ? root.requestFullscreen && root.requestFullscreen({ navigationUI: 'hide' })
      : document.fullscreenElement && document.exitFullscreen();
    if (asked) asked.catch(() => {});
  });
  on('close', close);
  return 'ok';
})()
