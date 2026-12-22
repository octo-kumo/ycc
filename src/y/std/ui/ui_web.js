// std/ui/ui_web.js -- the browser's half of ui_web.y: a canvas that fills the page, drawn
// with WebGL 2 (or 2D when there is none), and DOM events turned into ui events.
// ui_web.y evaluates this once; it registers the ui.* host functions and answers "ok".
(() => {
  const host = globalThis.__ywebHost;
  if (typeof document === 'undefined' || !host) return 'no';
  if (globalThis.__yui) return 'ok';
  const KEY = 1, TEXT = 2, MOVE = 3, BUTTON = 4, WHEEL = 5, RESIZE = 6, FOCUS = 7, PASTE = 10;
  const mac = /Mac|iP(hone|ad|od)/.test(navigator.platform || navigator.userAgent);
  const utf8 = new TextDecoder(), toUtf8 = new TextEncoder();
  let canvas, field, gl, flat, prog, uSize, buffer, texture = [], fresh = true, lost = false;
  let queue = [], wake = null, pasted = new Uint8Array(0), pasteAt = 0, scale = 1, typing = false;

  const bytes = (p, n) => new Uint8Array(host.memory.buffer, Number(p), Number(n));
  const str = (p, n) => utf8.decode(bytes(p, n).slice());

  function push(kind, a = 0, b = 0, c = 0, d = 0) {
    const last = queue[queue.length - 1];
    if (last && last[0] === kind && (kind === MOVE || kind === RESIZE)) queue.pop();
    if (queue.length < 400) queue.push([kind, a, b, c, d].map(Math.round));
    if (wake) { const w = wake; wake = null; w(); }
  }

  // ---- input ----
  const mods = (e) => (e.shiftKey ? 1 : 0) | ((mac ? e.metaKey : e.ctrlKey) ? 2 : 0) | (e.altKey ? 4 : 0) | ((mac ? e.ctrlKey : e.metaKey) ? 8 : 0);
  const NAMED = {
    Backspace: 8, Tab: 9, Enter: 13, NumpadEnter: 13, Escape: 27, Space: 32, PageUp: 33, PageDown: 34, End: 35, Home: 36,
    ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Insert: 45, Delete: 46,
    ShiftLeft: 16, ShiftRight: 16, ControlLeft: 17, ControlRight: 17, AltLeft: 18, AltRight: 18,
  };
  function vk(e) {
    if (NAMED[e.code]) return NAMED[e.code];
    if (/^[a-z]$/i.test(e.key)) return e.key.toUpperCase().charCodeAt(0);
    let m;
    if ((m = /^Key([A-Z])$/.exec(e.code)) && !/^[\x20-\x7e]$/.test(e.key)) return m[1].charCodeAt(0);
    if ((m = /^(?:Digit|Numpad)([0-9])$/.exec(e.code))) return m[1].charCodeAt(0);
    if ((m = /^F([0-9]+)$/.exec(e.code))) return 111 + Number(m[1]);
    return NAMED[e.key] || 0;
  }
  const typed = (s) => { for (const ch of s) push(TEXT, ch.codePointAt(0)); };
  function onKey(e, down) {
    if (e.isComposing || e.keyCode === 229) return;
    const k = vk(e), m = mods(e);
    if (k) push(KEY, k, down ? 1 : 0, m, e.repeat ? 1 : 0);
    if (!down) return;
    const letter = e.key.length === 1 || [...e.key].length === 1;
    const command = (m & 10) !== 0 && !(e.getModifierState && e.getModifierState('AltGraph'));
    if (command) {
      // the browser's own copy and paste events carry the clipboard; reload stays the browser's
      if (k === 86) { pasteAt = performance.now(); return; }
      if (k === 82 || k === 84 || k === 87 || k === 78 || (m & 8)) return;
      e.preventDefault();
    } else if (letter) {
      if (document.activeElement !== field) { typed(e.key); e.preventDefault(); }
    } else if (!/^F(5|11|12)$/.test(e.code)) e.preventDefault();
  }
  const at = (e) => { const r = canvas.getBoundingClientRect(); return [(e.clientX - r.left) * scale, (e.clientY - r.top) * scale]; };
  const button = (e) => (e.button === 2 ? 2 : e.button === 1 ? 4 : 1);
  let touch = null, fling = 0;

  function listen() {
    addEventListener('keydown', (e) => onKey(e, true));
    addEventListener('keyup', (e) => onKey(e, false));
    field.addEventListener('input', (e) => { if (!e.isComposing) { typed(field.value); field.value = ''; } });
    field.addEventListener('compositionend', () => { typed(field.value); field.value = ''; });
    addEventListener('paste', (e) => {
      const t = e.clipboardData && e.clipboardData.getData('text/plain');
      if (t) { pasted = toUtf8.encode(t); push(PASTE); }
      e.preventDefault();
    });
    canvas.addEventListener('contextmenu', (e) => e.preventDefault());
    canvas.addEventListener('pointerdown', (e) => {
      const [x, y] = at(e);
      canvas.setPointerCapture(e.pointerId);
      cancelAnimationFrame(fling);
      // keep the focus where typing goes; the browser would move it to the page
      e.preventDefault();
      if (typing) field.focus({ preventScroll: true }); else canvas.focus({ preventScroll: true });
      if (e.pointerType === 'touch') { touch = { x, y, px: x, py: y, mode: 0, v: 0, t: e.timeStamp }; push(MOVE, x, y); return; }
      push(MOVE, x, y);
      push(BUTTON, x, y, button(e), 1);
    });
    canvas.addEventListener('pointermove', (e) => {
      const [x, y] = at(e);
      if (!touch) { push(MOVE, x, y); return; }
      // a finger scrolls when it goes up or down, and drags when it goes sideways
      if (touch.mode === 0 && Math.hypot(x - touch.x, y - touch.y) > 8 * scale) {
        touch.mode = Math.abs(y - touch.y) > Math.abs(x - touch.x) ? 1 : 2;
        if (touch.mode === 2) push(BUTTON, touch.x, touch.y, 1, 1);
      }
      if (touch.mode === 1) {
        const dy = (touch.py - y) / scale;
        push(WHEEL, touch.x, touch.y, 0, dy * 64);
        touch.v = 0.6 * touch.v + 0.4 * dy / Math.max(e.timeStamp - touch.t, 1);
      }
      if (touch.mode === 2) push(MOVE, x, y);
      touch.px = x; touch.py = y; touch.t = e.timeStamp;
    });
    const up = (e) => {
      const [x, y] = at(e);
      if (!touch) { push(BUTTON, x, y, button(e), 0); return; }
      const t = touch;
      touch = null;
      if (t.mode === 0) { push(BUTTON, t.x, t.y, 1, 1); push(BUTTON, t.x, t.y, 1, 0); if (typing) field.focus(); }
      if (t.mode === 2) push(BUTTON, x, y, 1, 0);
      if (t.mode === 1) {
        let v = t.v, last = performance.now();
        const step = (now) => {
          const dt = Math.min(now - last, 40);
          last = now;
          push(WHEEL, t.x, t.y, 0, v * dt * 64);
          v *= Math.exp(-dt / 320);
          if (Math.abs(v) > 0.03) fling = requestAnimationFrame(step);
        };
        fling = requestAnimationFrame(step);
      }
    };
    canvas.addEventListener('pointerup', up);
    canvas.addEventListener('pointercancel', () => { if (touch && touch.mode === 2) push(BUTTON, touch.x, touch.y, 1, 0); touch = null; });
    canvas.addEventListener('pointerleave', () => { if (!touch) push(MOVE, -1000, -1000); });
    canvas.addEventListener('wheel', (e) => {
      e.preventDefault();
      const k = (e.deltaMode === 1 ? 32 : e.deltaMode === 2 ? innerHeight : 1) * 64;
      push(WHEEL, ...at(e), e.deltaX * k, e.deltaY * k);
    }, { passive: false });
    addEventListener('blur', () => push(FOCUS, 0));
    addEventListener('focus', () => push(FOCUS, 1));
    const fit = () => {
      scale = Math.max(devicePixelRatio || 1, 0.25);
      const r = canvas.getBoundingClientRect();
      push(RESIZE, Math.max(r.width * scale, 1), Math.max(r.height * scale, 1), scale * 64);
    };
    new ResizeObserver(fit).observe(canvas);
    addEventListener('resize', fit);
    fit();
  }

  // ---- drawing ----
  function shader(kind, src) {
    const s = gl.createShader(kind);
    gl.shaderSource(s, src);
    gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(s));
    return s;
  }
  let source = '';
  function setup() {
    prog = gl.createProgram();
    gl.attachShader(prog, shader(gl.VERTEX_SHADER, '#version 300 es\n#define VERTEX\n' + source));
    gl.attachShader(prog, shader(gl.FRAGMENT_SHADER, '#version 300 es\n#define FRAGMENT\n' + source));
    gl.linkProgram(prog);
    gl.useProgram(prog);
    uSize = gl.getUniformLocation(prog, 'u_size');
    gl.uniform1i(gl.getUniformLocation(prog, 'u_glyphs'), 0);
    gl.uniform1i(gl.getUniformLocation(prog, 'u_images'), 1);
    buffer = gl.createBuffer();
    gl.bindVertexArray(gl.createVertexArray());
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    // the 64 bytes of a Quad: see ui_paint.y
    const F = [[4, gl.INT, 0], [4, gl.SHORT, 16], [4, gl.UNSIGNED_SHORT, 24], [4, gl.UNSIGNED_BYTE, 32], [4, gl.UNSIGNED_BYTE, 36],
      [4, gl.UNSIGNED_BYTE, 40], [4, gl.UNSIGNED_SHORT, 44], [2, gl.UNSIGNED_SHORT, 52]];
    F.forEach(([n, type, off], i) => {
      gl.enableVertexAttribArray(i);
      gl.vertexAttribPointer(i, n, type, type === gl.UNSIGNED_BYTE, 64, off);
      gl.vertexAttribDivisor(i, 1);
    });
    gl.enableVertexAttribArray(8);
    gl.vertexAttribIPointer(8, 2, gl.INT, 64, 56);
    gl.vertexAttribDivisor(8, 1);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    [[gl.R8, 1024], [gl.RGBA8, 2048]].forEach(([format, side], i) => {
      gl.activeTexture(gl.TEXTURE0 + i);
      gl.bindTexture(gl.TEXTURE_2D, texture[i] = gl.createTexture());
      for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.NEAREST], [gl.TEXTURE_MAG_FILTER, gl.NEAREST], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
      gl.texStorage2D(gl.TEXTURE_2D, 1, format, side, side);
    });
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    fresh = true;
  }

  const api = {
    // title, shader -> 1 WebGL 2, 2 a plain canvas, 0 nothing
    open(t, tn, s, sn) {
      document.title = str(t, tn) || document.title;
      source = str(s, sn);
      const stage = document.getElementById('stage') || document.body;
      const style = document.createElement('style');
      style.textContent = 'html,body{margin:0;height:100%;overflow:hidden;overscroll-behavior:none}'
        + '#yui{position:fixed;inset:0;width:100%;height:100%;display:block;outline:none;touch-action:none}'
        + '#yui-type{position:fixed;opacity:0;border:0;padding:0;margin:0;outline:none;resize:none;font-size:16px;pointer-events:none;width:1px;height:1em;left:0;top:0}';
      document.head.appendChild(style);
      canvas = document.createElement('canvas');
      canvas.id = 'yui';
      canvas.tabIndex = 0;
      field = document.createElement('textarea');
      field.id = 'yui-type';
      for (const k of ['autocapitalize', 'autocomplete', 'autocorrect']) field.setAttribute(k, 'off');
      field.spellcheck = false;
      field.tabIndex = -1;
      stage.append(canvas, field);
      const old = document.getElementById('ycanvas');
      if (globalThis.__ywebGuiOpened) globalThis.__ywebGuiOpened();
      if (old) old.style.display = 'none';
      if (new URLSearchParams(location.search).get('ui') !== 'soft') {
        gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false, powerPreference: 'low-power' });
      }
      if (gl) {
        try { setup(); } catch (e) { console.error('ui: ' + e.message); return 0; }
        canvas.addEventListener('webglcontextlost', (e) => { e.preventDefault(); lost = true; });
        canvas.addEventListener('webglcontextrestored', () => { setup(); lost = false; push(9); });
      } else flat = canvas.getContext('2d', { alpha: false });
      listen();
      canvas.focus({ preventScroll: true });
      return gl ? 1 : flat ? 2 : 0;
    },
    // a Promise parks the program until input, the time, or the display's next frame
    wait(ms) {
      if (queue.length) return 0;
      return new Promise((done) => {
        let timer = 0, tick = 0;
        const end = () => { clearTimeout(timer); cancelAnimationFrame(tick); if (wake === end) wake = null; done(0n); };
        const n = Number(ms);
        if (n >= 0) { wake = end; timer = setTimeout(end, Math.min(n, 1e9)); }
        else { tick = requestAnimationFrame(end); timer = setTimeout(end, document.hidden ? 200 : 40); }
      });
    },
    poll(to, room) {
      const n = Math.min(queue.length, Number(room));
      const out = new BigInt64Array(host.memory.buffer, Number(to), n * 5);
      for (let i = 0; i < n; i++) queue[i].forEach((v, k) => { out[i * 5 + k] = BigInt(v); });
      queue.splice(0, n);
      return n;
    },
    // -> 1 when both atlases have to be sent whole next time
    frame(list, count, w, h, bg, glyphs, y0, y1, images, z0, z1) {
      if (lost) return 1;
      [w, h, bg, y0, y1, z0, z1, glyphs, images] = [w, h, bg, y0, y1, z0, z1, glyphs, images].map(Number);
      if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
      gl.viewport(0, 0, w, h);
      gl.clearColor(((bg >> 16) & 255) / 255, ((bg >> 8) & 255) / 255, (bg & 255) / 255, 1);
      gl.clear(gl.COLOR_BUFFER_BIT);
      gl.uniform2i(uSize, w, h);
      if (fresh) { y0 = 0; y1 = 1024; z0 = 0; z1 = 2048; fresh = false; }
      if (y0 < y1) { gl.activeTexture(gl.TEXTURE0); gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, y0, 1024, y1 - y0, gl.RED, gl.UNSIGNED_BYTE, bytes(glyphs + y0 * 1024, (y1 - y0) * 1024)); }
      if (z0 < z1) { gl.activeTexture(gl.TEXTURE1); gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, z0, 2048, z1 - z0, gl.RGBA, gl.UNSIGNED_BYTE, bytes(images + z0 * 8192, (z1 - z0) * 8192)); }
      gl.bufferData(gl.ARRAY_BUFFER, bytes(list, Number(count) * 64), gl.STREAM_DRAW);
      gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, Number(count));
      return 0;
    },
    // software pixels, 0xXXRRGGBB
    pixels(from, stride, w, h, x0, y0, x1, y1) {
      [from, stride, w, h, x0, y0, x1, y1] = [from, stride, w, h, x0, y0, x1, y1].map(Number);
      if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
      const part = flat.createImageData(x1 - x0, y1 - y0), out = new Uint32Array(part.data.buffer);
      let k = 0;
      for (let y = y0; y < y1; y++) {
        const row = new Uint32Array(host.memory.buffer, from + (y * stride + x0) * 4, x1 - x0);
        for (let x = 0; x < row.length; x++) { const c = row[x]; out[k++] = 0xff000000 | ((c & 255) << 16) | (c & 0xff00) | ((c >> 16) & 255); }
      }
      flat.putImageData(part, x0, y0);
      return 0;
    },
    title(p, n) { document.title = str(p, n); return 0; },
    cursor(i) { canvas.style.cursor = ['default', 'pointer', 'text', 'ew-resize', 'ns-resize', 'move', 'not-allowed'][Number(i)] || 'default'; return 0; },
    dark(on) { document.documentElement.style.colorScheme = Number(on) ? 'dark' : 'light'; return 0; },
    // the text field in use, for input methods and on-screen keyboards
    type(x, y, w, h) {
      const on = Number(w) > 0;
      if (on) { field.style.left = Number(x) / scale + 'px'; field.style.top = Number(y) / scale + 'px'; field.style.height = Number(h) / scale + 'px'; }
      if (on !== typing) { typing = on; if (on) field.focus({ preventScroll: true }); else { field.blur(); canvas.focus({ preventScroll: true }); } }
      return 0;
    },
    copy(p, n) {
      const t = str(p, n);
      const old = () => { field.value = t; field.select(); document.execCommand('copy'); field.value = ''; };
      if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(t).catch(old); else old();
      return 0;
    },
    paste() {
      // after Ctrl+V the paste event brings the text by itself
      if (performance.now() - pasteAt < 500) return 0;
      if (navigator.clipboard && navigator.clipboard.readText) navigator.clipboard.readText().then((t) => { pasted = toUtf8.encode(t); push(PASTE); }, () => {});
      return 0;
    },
    pasted(to, room) { const n = Math.min(pasted.length, Number(room)); bytes(to, n).set(pasted.subarray(0, n)); return n; },
    link(p, n) { const a = document.createElement('a'); a.href = str(p, n); a.target = '_blank'; a.rel = 'noopener'; a.click(); return 0; },
    // the coverage of a character we have no outline for: w | h << 12 | (dx + 2048) << 24 | (dy + 2048) << 36
    // (`colour`: its R G B A pixels instead, for emoji)
    glyph(cp, size, to, room, colour) {
      const px = Number(size) / 64;
      const g = api.pad || (api.pad = document.createElement('canvas').getContext('2d', { willReadFrequently: true }));
      const s = String.fromCodePoint(Number(cp));
      const side = Math.ceil(px * 1.6) + 4;
      g.canvas.width = side;
      g.canvas.height = side;
      g.font = px + 'px system-ui, sans-serif';
      g.fillStyle = '#000';
      const wide = Number(cp) >= 0x2e80 ? px : px * 5 / 8;
      const x = Math.floor((side - g.measureText(s).width) / 2), y = Math.round(side * 0.72);
      g.fillText(s, x, y);
      const n = side * side * (Number(colour) ? 4 : 1);
      if (n > Number(room)) return 0;
      const a = g.getImageData(0, 0, side, side).data, out = bytes(to, n);
      if (Number(colour)) out.set(a); else for (let i = 0; i < n; i++) out[i] = a[i * 4 + 3];
      const dx = Math.round((wide - side) / 2);
      return side + side * 4096 + (dx + 2048) * 2 ** 24 + (2048 - y) * 2 ** 36;
    },
    close() { canvas.remove(); field.remove(); return 0; },
  };
  for (const name of ['open', 'wait', 'poll', 'frame', 'pixels', 'title', 'cursor', 'dark', 'type', 'copy', 'paste', 'pasted', 'link', 'glyph', 'close']) {
    host.register('ui.' + name, (args) => { const r = api[name](...args); return typeof r === 'number' ? BigInt(r) : r; });
  }
  globalThis.__yui = { push };
  return 'ok';
})()
