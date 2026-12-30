// std/ui/ui_web.js -- the browser's half of ui_web.y: a canvas that fills the page, drawn
// with WebGL 2 (or 2D when there is none), DOM events turned into ui events, and a
// semantic DOM mirror for assistive technology.
// ui_web.y evaluates this once; it registers the ui.* host functions and answers "ok".
(() => {
  const host = globalThis.__ywebHost;
  if (typeof document === 'undefined' || !host) return 'no';
  if (globalThis.__yui) return 'ok';
  const KEY = 1, TEXT = 2, MOVE = 3, BUTTON = 4, WHEEL = 5, RESIZE = 6, FOCUS = 7, EXPOSE = 9, PASTE = 10, SEMANTICS = 11;
  const F_DISABLED = 1, F_FOCUSED = 2, F_CHECKED = 4, F_SELECTED = 8, F_EXPANDED = 16, F_EXPANDABLE = 32,
    F_MULTILINE = 64, F_SECRET = 128, F_SKIP_TAB = 256;
  const ROLES = ['', 'button', 'link', 'checkbox', 'switch', 'radio', 'textbox', 'combobox', 'tab', 'slider',
    'progressbar', 'heading', '', 'status', 'img', 'dialog', 'tablist', 'group', 'alert',
    'grid', 'row', 'gridcell', 'columnheader', 'row', 'listbox', 'option', 'separator'];
  const TEXT_ROLES = new Set([1, 2, 3, 4, 5, 8, 11, 12, 13, 18, 21, 22, 25]);
  const LABEL_ROLES = new Set([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 14, 15, 16, 17, 19, 20, 24, 26]);
  const INTERACTIVE_ROLES = new Set([1, 2, 3, 4, 5, 6, 7, 8, 9, 20, 25, 26]);
  const GROUP_ROLES = new Set([15, 16, 17, 19, 20, 23, 24]);
  const mac = /Mac|iP(hone|ad|od)/.test(navigator.platform || navigator.userAgent);
  const utf8 = new TextDecoder(), toUtf8 = new TextEncoder();
  let canvas = null, field = null, semRoot = null, styleEl = null;
  let gl = null, flat = null, prog = null, uSize = null, buffer = null, vao = null, texture = [];
  let lost = false, fresh = true, restored = false, sizeW = 0, sizeH = 0, imageRows = 0;
  let queue = [], wake = null, pendingWait = null, pasted = new Uint8Array(0), pasteAt = 0, scale = 1, typing = false;
  let touch = null, fling = 0, abort = null, resizeObs = null;
  let semById = new Map(), semOrder = [], semByEl = new WeakMap(), semFocused = null, semEver = false;
  let typingEl = null, typeX = 0, typeY = 0, typeH = 0, suppressFocus = null;
  let pixelsPart = null, pixelsView = null, pixelsW = 0, pixelsH = 0, pixelsSrc = null, pixelsBuf = null;
  let motion = null, contrastQuery = null, forcedQuery = null, source = '';

  const bytes = (p, n) => new Uint8Array(host.memory.buffer, Number(p), Number(n));
  const str = (p, n) => {
    p = Number(p); n = Number(n);
    if (n <= 0 || p <= 0) return '';
    const buf = host.memory.buffer;
    if (p + n > buf.byteLength) return '';
    return utf8.decode(new Uint8Array(buf, p, n));
  };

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
    if (e.isComposing || e.keyCode === 229 || e.key === 'Dead' || e.key === 'Process') return;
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

  function focusEl(el) {
    if (!el || document.activeElement === el) return;
    suppressFocus = el;
    try { el.focus({ preventScroll: true }); } finally { if (suppressFocus === el) suppressFocus = null; }
  }
  function markFieldHidden(hidden) {
    if (!field) return;
    if (hidden) field.setAttribute('aria-hidden', 'true');
    else field.removeAttribute('aria-hidden');
  }
  function placeTyping(el) {
    if (!el) return;
    el.style.left = typeX / scale + 'px';
    el.style.top = typeY / scale + 'px';
    el.style.height = typeH / scale + 'px';
    if (el !== field) el.classList.add('yui-typing');
  }
  function unplaceTyping(el) {
    if (!el || el === field) return;
    el.classList.remove('yui-typing');
    el.style.left = '';
    el.style.top = '';
    el.style.height = '';
  }
  function activeTypeEl() {
    const active = document.activeElement;
    const rec = active && semByEl.get(active);
    if (rec && rec.role === 6) return active;
    if (semFocused && semFocused.role === 6 && semFocused.el) return semFocused.el;
    return field;
  }
  function focusTyping() {
    const el = activeTypeEl();
    if (!el || document.activeElement === el) return;
    if (el === field) markFieldHidden(false);
    focusEl(el);
    if (el !== field) markFieldHidden(true);
  }

  // ---- semantic DOM mirror ----
  function semKind(role, flags) {
    if (role !== 6) return 'div';
    if (flags & F_SECRET) return 'input:password';
    return flags & F_MULTILINE ? 'textarea' : 'input:text';
  }
  function semElement(kind) {
    if (kind === 'div') return document.createElement('div');
    const el = document.createElement(kind === 'textarea' ? 'textarea' : 'input');
    if (kind === 'input:password') el.type = 'password';
    else if (kind === 'input:text') el.type = 'text';
    if (kind === 'textarea') el.rows = 1;
    el.spellcheck = false;
    el.autocomplete = 'off';
    el.setAttribute('autocapitalize', 'off');
    el.setAttribute('autocorrect', 'off');
    return el;
  }
  function semRecord(id) {
    const u = BigInt.asUintN(64, id);
    return { id, lo: Number(u & 0xffffffffn), hi: Number(u >> 32n), el: null, kind: '', attrs: {},
      role: 0, value: '', text: null, composing: false };
  }
  function setAttr(rec, name, value) {
    if (value === undefined) value = null;
    if (rec.attrs[name] === value) return;
    rec.attrs[name] = value;
    if (value === null) rec.el.removeAttribute(name);
    else rec.el.setAttribute(name, value);
  }
  function setText(rec, text) {
    if (rec.text === text) return;
    rec.text = text;
    rec.el.textContent = text;
  }
  function ensureKind(rec, role, flags) {
    const kind = semKind(role, flags);
    if (rec.kind === kind) return;
    const old = rec.el;
    const el = semElement(kind);
    el.id = 'yui-' + BigInt.asUintN(64, rec.id).toString(36);
    rec.el = el;
    rec.kind = kind;
    rec.attrs = {};
    rec.text = null;
    rec.composing = false;
    semByEl.set(el, rec);
    if (old) old.replaceWith(el);
  }
  function updateSem(rec, role, flags, name, value, ordinal) {
    ensureKind(rec, role, flags);
    const el = rec.el, kind = rec.kind;
    if (rec.role !== role) el.classList.toggle('yui-group', GROUP_ROLES.has(role));
    rec.role = role;
    rec.childCount = 0;
    rec.combo = role === 7 || (role === 6 && (flags & F_EXPANDABLE) !== 0);
    rec.listId = rec.activeId = null;
    setAttr(rec, 'role', rec.combo ? 'combobox' : ROLES[role] || null);
    setAttr(rec, 'aria-label', LABEL_ROLES.has(role) && name ? name : null);
    let text = '';
    if (role === 7) text = (flags & F_SECRET) ? '' : value;
    else if (TEXT_ROLES.has(role)) text = name;
    if (kind === 'div') setText(rec, text);
    const disabled = (flags & F_DISABLED) !== 0;
    setAttr(rec, 'aria-disabled', disabled ? 'true' : null);
    setAttr(rec, 'aria-checked', (role === 3 || role === 4 || role === 5) ? ((flags & F_CHECKED) ? 'true' : 'false') : null);
    setAttr(rec, 'aria-selected', role === 8 || role === 20 || role === 25 ? ((flags & F_SELECTED) ? 'true' : 'false') : null);
    setAttr(rec, 'aria-current', role === 1 && (flags & F_SELECTED) ? 'true' : null);
    const expandable = role === 7 || (flags & (F_EXPANDED | F_EXPANDABLE)) !== 0;
    setAttr(rec, 'aria-expanded', expandable ? ((flags & F_EXPANDED) ? 'true' : 'false') : null);
    setAttr(rec, 'aria-haspopup', rec.combo ? 'listbox' : null);
    setAttr(rec, 'aria-autocomplete', rec.combo && role === 6 ? 'list' : null);
    setAttr(rec, 'aria-multiline', role === 6 && (flags & F_MULTILINE) ? 'true' : null);
    setAttr(rec, 'aria-level', role === 11 ? String(ordinal) : null);
    setAttr(rec, 'aria-rowcount', role === 19 ? String(ordinal) : null);
    setAttr(rec, 'aria-rowindex', role === 20 || role === 23 ? String(ordinal) : null);
    setAttr(rec, 'aria-orientation', role === 26 ? 'vertical' : null);
    if (role === 9 || role === 10 || role === 26) {
      const v = Number(value);
      setAttr(rec, 'aria-valuemin', '0');
      setAttr(rec, 'aria-valuemax', '100');
      if (value !== '' && Number.isFinite(v)) {
        setAttr(rec, 'aria-valuenow', String(Math.min(100, Math.max(0, v))));
        setAttr(rec, 'aria-valuetext', null);
      } else {
        setAttr(rec, 'aria-valuenow', null);
        setAttr(rec, 'aria-valuetext', value || null);
      }
    } else {
      setAttr(rec, 'aria-valuemin', null);
      setAttr(rec, 'aria-valuemax', null);
      setAttr(rec, 'aria-valuenow', null);
      setAttr(rec, 'aria-valuetext', null);
    }
    setAttr(rec, 'aria-modal', role === 15 ? 'true' : null);
    setAttr(rec, 'aria-live', role === 13 ? 'polite' : role === 18 ? 'assertive' : null);
    setAttr(rec, 'aria-atomic', role === 13 || role === 18 ? 'true' : null);
    const skip = disabled || (flags & F_SKIP_TAB) !== 0;
    setAttr(rec, 'tabindex', INTERACTIVE_ROLES.has(role) ? (skip ? '-1' : '0') : null);
    if (role === 6) {
      const secret = (flags & F_SECRET) !== 0;
      rec.value = secret ? '' : value;
      if (el.value !== rec.value && !(el === document.activeElement && rec.composing)) el.value = rec.value;
    } else {
      rec.value = value;
    }
  }
  function stopTypingLocal() {
    if (typingEl) unplaceTyping(typingEl);
    typingEl = null;
    typing = false;
  }
  function syncFocus(target) {
    const prev = semFocused;
    semFocused = target;
    if (target) {
      if (target.role === 6) {
        if (typing) {
          if (typingEl && typingEl !== target.el) unplaceTyping(typingEl);
          placeTyping(target.el);
          typingEl = target.el;
        }
        focusEl(target.el);
        if (document.activeElement !== field) markFieldHidden(true);
      } else {
        if (typing) stopTypingLocal();
        focusEl(target.el);
        if (document.activeElement !== field) markFieldHidden(true);
      }
      return;
    }
    if (prev) {
      if (typingEl === prev.el && !typing) {
        unplaceTyping(prev.el);
        typingEl = null;
      }
      if (document.activeElement === prev.el && !typing && canvas) canvas.focus({ preventScroll: true });
    }
  }
  function applySemantics(nodes, count) {
    if (!semRoot) return;
    semEver = true;
    const n = Math.max(0, Math.floor(Number(count) || 0));
    const base = Number(nodes);
    const buf = host.memory.buffer;
    if (n > 0 && (base <= 0 || base + n * 64 > buf.byteLength)) return;
    const oldActive = document.activeElement;
    const seen = new Set();
    const next = [];
    let focused = null, rootCount = 0;
    if (n > 0) {
      const view = new DataView(buf, base, n * 64);
      for (let i = 0; i < n; i++) {
        const o = i * 64;
        const id = view.getBigInt64(o, true);
        if (seen.has(id)) { next.push(semById.get(id)); continue; }
        seen.add(id);
        const role = Number(view.getBigInt64(o + 8, true));
        const flags = Number(view.getBigInt64(o + 16, true));
        const name = str(view.getBigInt64(o + 24, true), view.getBigInt64(o + 32, true));
        const value = (flags & F_SECRET) ? '' : str(view.getBigInt64(o + 40, true), view.getBigInt64(o + 48, true));
        const ordinal = view.getUint32(o + 56, true);
        const owner = next[view.getUint32(o + 60, true) - 1];
        let rec = semById.get(id);
        if (!rec) {
          rec = semRecord(id);
          semById.set(id, rec);
        }
        updateSem(rec, role, flags, name, value, ordinal);
        // A popup belongs to its combobox, but an <input> cannot contain
        // elements. Place it beside the control, connected by aria-controls.
        const parent = owner?.combo ? owner.parent : owner;
        rec.parent = parent;
        if (role === 24 && owner?.combo) {
          rec.control = owner;
          owner.listId = rec.el.id;
        }
        if (role === 25 && (flags & F_SELECTED) && parent?.control) parent.control.activeId = rec.el.id;
        const container = parent ? parent.el : semRoot;
        const pos = parent ? parent.childCount++ : rootCount++;
        const before = container.children[pos];
        if (before !== rec.el) container.insertBefore(rec.el, before || null);
        next.push(rec);
        if ((flags & F_FOCUSED) !== 0 && !focused) focused = rec;
      }
    }
    for (const rec of semOrder) {
      if (!seen.has(rec.id)) {
        rec.el.remove();
        semById.delete(rec.id);
      }
    }
    semOrder = next;
    for (const rec of next) {
      if (rec.combo || rec.attrs['aria-controls']) {
        setAttr(rec, 'aria-controls', rec.listId);
        setAttr(rec, 'aria-activedescendant', rec.activeId);
      }
    }
    syncFocus(focused);
    if (document.activeElement === field) markFieldHidden(false);
    else if (semEver) markFieldHidden(true);
    if (canvas && document.activeElement === document.body && oldActive && oldActive !== document.body && !oldActive.isConnected) {
      canvas.focus({ preventScroll: true });
    }
  }
  function listenSem(signal) {
    semRoot.addEventListener('focusin', (e) => {
      const el = e.target;
      if (suppressFocus === el) { suppressFocus = null; return; }
      const rec = semByEl.get(el);
      if (rec) push(SEMANTICS, rec.lo, rec.hi, 0, 0);
    }, { signal });
    semRoot.addEventListener('click', (e) => {
      const rec = semByEl.get(e.target.closest('[tabindex]'));
      if (!rec) return;
      e.preventDefault();
      push(SEMANTICS, rec.lo, rec.hi, 1, 0);
    }, { signal });
    semRoot.addEventListener('compositionstart', (e) => {
      const rec = semByEl.get(e.target);
      if (rec) rec.composing = true;
    }, { signal });
    semRoot.addEventListener('compositionend', (e) => {
      const rec = semByEl.get(e.target);
      if (!rec) return;
      rec.composing = false;
      if (e.data) typed(e.data);
      if (rec.el.value !== rec.value) rec.el.value = rec.value;
    }, { signal });
    semRoot.addEventListener('input', (e) => {
      const rec = semByEl.get(e.target);
      if (!rec || rec.kind === 'div' || e.isComposing || rec.composing) return;
      const el = rec.el, prev = rec.value, next = el.value;
      if (next === prev) return;
      let i = 0;
      const min = Math.min(prev.length, next.length);
      while (i < min && prev.charCodeAt(i) === next.charCodeAt(i)) i++;
      let j = 0;
      while (j < prev.length - i && j < next.length - i && prev.charCodeAt(prev.length - 1 - j) === next.charCodeAt(next.length - 1 - j)) j++;
      const removed = prev.slice(i, prev.length - j);
      const added = next.slice(i, next.length - j);
      if (removed) for (const ch of removed) push(KEY, 8, 1, 0, 0);
      if (added) typed(added);
      el.value = prev;
    }, { signal });
  }

  // ---- page lifecycle ----
  function cleanup() {
    if (abort) { abort.abort(); abort = null; }
    if (resizeObs) { resizeObs.disconnect(); resizeObs = null; }
    if (fling) { cancelAnimationFrame(fling); fling = 0; }
    if (wake) { const w = wake; wake = null; try { w(); } catch (e) { /* gone */ } }
    if (pendingWait && pendingWait !== wake) { const w = pendingWait; pendingWait = null; try { w(); } catch (e) { /* gone */ } }
    if (gl) {
      try {
        if (prog) gl.deleteProgram(prog);
        if (buffer) gl.deleteBuffer(buffer);
        if (vao) gl.deleteVertexArray(vao);
        for (const t of texture) if (t) gl.deleteTexture(t);
        const ext = gl.getExtension('WEBGL_lose_context');
        if (ext) ext.loseContext();
      } catch (e) { /* context may already be gone */ }
    }
    if (semRoot) { semRoot.remove(); semRoot = null; }
    if (canvas) { canvas.remove(); canvas = null; }
    if (field) { field.remove(); field = null; }
    if (styleEl) { styleEl.remove(); styleEl = null; }
    gl = null; flat = null; prog = null; uSize = null; buffer = null; vao = null; texture = [];
    lost = false; fresh = true; restored = false; sizeW = 0; sizeH = 0; imageRows = 0;
    queue = []; wake = null; pendingWait = null; pasted = new Uint8Array(0); pasteAt = 0; scale = 1; typing = false;
    touch = null; fling = 0;
    semById = new Map(); semOrder = []; semByEl = new WeakMap(); semFocused = null; semEver = false;
    typingEl = null; typeX = 0; typeY = 0; typeH = 0; suppressFocus = null;
    pixelsPart = null; pixelsView = null; pixelsW = 0; pixelsH = 0; pixelsSrc = null; pixelsBuf = null;
  }
  function ensureStyle() {
    if (styleEl) return;
    styleEl = document.createElement('style');
    styleEl.id = 'yui-style';
    styleEl.textContent = 'html,body{margin:0;height:100%;overflow:hidden;overscroll-behavior:none}'
      + '#yui{position:fixed;inset:0;width:100%;height:100%;display:block;outline:none;touch-action:none}'
      + '#yui-type{position:fixed;opacity:0;border:0;padding:0;margin:0;outline:none;resize:none;font-size:16px;pointer-events:none;width:1px;height:1em;left:0;top:0}'
      + '#yui-sem{position:fixed;inset:0;overflow:hidden;pointer-events:none;z-index:1}'
      + '#yui-sem :not(.yui-group){position:absolute;left:0;top:0;width:1px;height:1px;margin:-1px;padding:0;border:0;overflow:hidden;clip:rect(0 0 0 0);clip-path:inset(50%);white-space:nowrap;pointer-events:none}'
      + '#yui-sem .yui-typing{left:0;top:0;width:1px;height:1em;margin:0;clip:auto;clip-path:none;opacity:0;overflow:hidden;white-space:pre;font-size:16px;resize:none}';
    document.head.appendChild(styleEl);
  }

  function listen(signal) {
    addEventListener('keydown', (e) => onKey(e, true), { signal });
    addEventListener('keyup', (e) => onKey(e, false), { signal });
    field.addEventListener('input', (e) => { if (!e.isComposing) { typed(field.value); field.value = ''; } }, { signal });
    field.addEventListener('compositionend', () => { typed(field.value); field.value = ''; }, { signal });
    addEventListener('paste', (e) => {
      const t = e.clipboardData && e.clipboardData.getData('text/plain');
      if (t) { pasted = toUtf8.encode(t); push(PASTE); }
      e.preventDefault();
    }, { signal });
    canvas.addEventListener('contextmenu', (e) => e.preventDefault(), { signal });
    canvas.addEventListener('pointerdown', (e) => {
      const [x, y] = at(e);
      canvas.setPointerCapture(e.pointerId);
      cancelAnimationFrame(fling);
      // keep the focus where typing goes; the browser would move it to the page
      e.preventDefault();
      if (typing) focusTyping(); else canvas.focus({ preventScroll: true });
      if (e.pointerType === 'touch') { touch = { x, y, px: x, py: y, mode: 0, v: 0, t: e.timeStamp }; push(MOVE, x, y); return; }
      push(MOVE, x, y);
      push(BUTTON, x, y, button(e), 1);
    }, { signal });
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
    }, { signal });
    const up = (e) => {
      const [x, y] = at(e);
      if (!touch) { push(BUTTON, x, y, button(e), 0); return; }
      const t = touch;
      touch = null;
      if (t.mode === 0) { push(BUTTON, t.x, t.y, 1, 1); push(BUTTON, t.x, t.y, 1, 0); if (typing) focusTyping(); }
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
    canvas.addEventListener('pointerup', up, { signal });
    canvas.addEventListener('pointercancel', () => { if (touch && touch.mode === 2) push(BUTTON, touch.x, touch.y, 1, 0); touch = null; }, { signal });
    canvas.addEventListener('pointerleave', () => { if (!touch) push(MOVE, -1000, -1000); }, { signal });
    canvas.addEventListener('wheel', (e) => {
      e.preventDefault();
      const k = (e.deltaMode === 1 ? 32 : e.deltaMode === 2 ? innerHeight : 1) * 64;
      push(WHEEL, ...at(e), e.deltaX * k, e.deltaY * k);
    }, { passive: false, signal });
    addEventListener('blur', () => push(FOCUS, 0), { signal });
    addEventListener('focus', () => push(FOCUS, 1), { signal });
    const fit = () => {
      scale = Math.max(devicePixelRatio || 1, 0.25);
      const r = canvas.getBoundingClientRect();
      push(RESIZE, Math.max(r.width * scale, 1), Math.max(r.height * scale, 1), scale * 64);
      if (typing && typingEl) placeTyping(typingEl);
    };
    resizeObs = new ResizeObserver(fit);
    resizeObs.observe(canvas);
    addEventListener('resize', fit, { signal });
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
  function setup() {
    prog = gl.createProgram();
    const vs = shader(gl.VERTEX_SHADER, '#version 300 es\n#define VERTEX\n' + source);
    const fs = shader(gl.FRAGMENT_SHADER, '#version 300 es\n#define FRAGMENT\n' + source);
    gl.attachShader(prog, vs);
    gl.attachShader(prog, fs);
    gl.linkProgram(prog);
    gl.deleteShader(vs);
    gl.deleteShader(fs);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS) && !gl.isContextLost()) throw new Error(gl.getProgramInfoLog(prog) || 'link failed');
    gl.useProgram(prog);
    uSize = gl.getUniformLocation(prog, 'u_size');
    gl.uniform1i(gl.getUniformLocation(prog, 'u_glyphs'), 0);
    gl.uniform1i(gl.getUniformLocation(prog, 'u_images'), 1);
    buffer = gl.createBuffer();
    vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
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
    texture = [];
    imageRows = 0;
    for (let i = 0; i < 2; i++) {
      gl.activeTexture(gl.TEXTURE0 + i);
      gl.bindTexture(gl.TEXTURE_2D, texture[i] = gl.createTexture());
      for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.NEAREST], [gl.TEXTURE_MAG_FILTER, gl.NEAREST], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
      if (i === 0) gl.texStorage2D(gl.TEXTURE_2D, 1, gl.R8, 1024, 1024);
      // A complete sampler without allocating a 16 MiB atlas for text-only pages.
      else gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    }
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    fresh = true;
    sizeW = 0;
    sizeH = 0;
  }
  function uploadGlyph(src, y0, y1) {
    gl.activeTexture(gl.TEXTURE0);
    gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, y0, 1024, y1 - y0, gl.RED, gl.UNSIGNED_BYTE, bytes(src + y0 * 1024, (y1 - y0) * 1024));
  }
  function uploadImage(src, y0, y1) {
    gl.activeTexture(gl.TEXTURE1);
    if (imageRows < y1) {
      imageRows = Math.max(16, imageRows);
      while (imageRows < y1) imageRows *= 2;
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 2048, imageRows, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
      y0 = 0; // the complete shelf prefix lives in Y memory
    }
    gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, y0, 2048, y1 - y0, gl.RGBA, gl.UNSIGNED_BYTE, bytes(src + y0 * 8192, (y1 - y0) * 8192));
  }

  const api = {
    // title, shader -> 1 WebGL 2, 2 a plain canvas, 0 nothing
    open(t, tn, s, sn, prefer) {
      if (canvas || field || semRoot) cleanup();
      pendingWait = null;
      document.title = str(t, tn) || document.title;
      source = str(s, sn);
      ensureStyle();
      const stage = document.getElementById('stage') || document.body;
      canvas = document.createElement('canvas');
      canvas.id = 'yui';
      canvas.tabIndex = 0;
      field = document.createElement('textarea');
      field.id = 'yui-type';
      for (const k of ['autocapitalize', 'autocomplete', 'autocorrect']) field.setAttribute(k, 'off');
      field.spellcheck = false;
      field.tabIndex = -1;
      field.setAttribute('aria-hidden', 'true');
      semRoot = document.createElement('div');
      semRoot.id = 'yui-sem';
      stage.append(canvas, field, semRoot);
      abort = new AbortController();
      const old = document.getElementById('ycanvas');
      if (globalThis.__ywebGuiOpened) globalThis.__ywebGuiOpened();
      if (old) old.style.display = 'none';
      const wantsGpu = prefer === undefined || Number(prefer) !== 0;
      if (wantsGpu && new URLSearchParams(location.search).get('ui') !== 'soft') {
        gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false, stencil: false });
      }
      if (gl) {
        try { setup(); } catch (e) {
          console.warn('ui: WebGL setup failed, switching to software: ' + e.message);
          cleanup();
          return api.open(t, tn, s, sn, 0);
        }
        canvas.addEventListener('webglcontextlost', (e) => { e.preventDefault(); lost = true; }, { signal: abort.signal });
        canvas.addEventListener('webglcontextrestored', () => {
          restored = true;
          try { setup(); lost = false; restored = false; push(EXPOSE); }
          catch (e) { console.error('ui: ' + e.message); }
        }, { signal: abort.signal });
      } else {
        flat = canvas.getContext('2d', { alpha: false });
        if (!flat) { cleanup(); return 0; }
      }
      listen(abort.signal);
      listenSem(abort.signal);
      canvas.focus({ preventScroll: true });
      return gl ? 1 : 2;
    },
    // a Promise parks the program until input, the time, or the display's next frame
    wait(ms) {
      if (queue.length) return 0;
      return new Promise((done) => {
        let timer = 0, tick = 0;
        const end = () => {
          clearTimeout(timer); cancelAnimationFrame(tick);
          if (wake === end) wake = null;
          if (pendingWait === end) pendingWait = null;
          done(0n);
        };
        pendingWait = end;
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
    // -> 1 when the textures have to be restored next time
    frame(list, count, w, h, bg, glyphs, y0, y1, images, z0, z1, glyphUsedY1, imageUsedY1) {
      list = Number(list); count = Number(count); w = Number(w); h = Number(h); bg = Number(bg);
      glyphs = Number(glyphs); y0 = Number(y0); y1 = Number(y1);
      images = Number(images); z0 = Number(z0); z1 = Number(z1);
      const glyphUsed = Number(glyphUsedY1);
      const imageUsed = Number(imageUsedY1);
      if (!gl) return 1;
      if (lost) {
        if (restored && !gl.isContextLost()) {
          try { setup(); lost = false; restored = false; push(EXPOSE); }
          catch (e) { console.error('ui: ' + e.message); return 1; }
        } else return 1;
      }
      if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; sizeW = 0; }
      if (sizeW !== w || sizeH !== h) { gl.viewport(0, 0, w, h); gl.uniform2i(uSize, w, h); sizeW = w; sizeH = h; }
      gl.clearColor(((bg >> 16) & 255) / 255, ((bg >> 8) & 255) / 255, (bg & 255) / 255, 1);
      gl.clear(gl.COLOR_BUFFER_BIT);
      if ((fresh && glyphUsed > 0) || y0 < y1) {
        const a = fresh ? 0 : y0;
        const b = fresh ? (glyphUsed > 0 ? glyphUsed : y1) : y1;
        if (a < b) uploadGlyph(glyphs, a, b);
      }
      if ((fresh && imageUsed > 0) || z0 < z1) {
        const a = fresh ? 0 : z0;
        const b = fresh ? (imageUsed > 0 ? imageUsed : z1) : z1;
        if (a < b) uploadImage(images, a, b);
      }
      fresh = false;
      if (count > 0) {
        gl.bufferData(gl.ARRAY_BUFFER, bytes(list, count * 64), gl.STREAM_DRAW);
        gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, count);
      }
      return 0;
    },
    // software pixels, 0xXXRRGGBB
    pixels(from, stride, w, h, x0, y0, x1, y1) {
      from = Number(from); stride = Number(stride); w = Number(w); h = Number(h);
      x0 = Number(x0); y0 = Number(y0); x1 = Number(x1); y1 = Number(y1);
      if (!canvas || !flat) return 0;
      if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
      const dw = x1 - x0, dh = y1 - y0;
      if (dw <= 0 || dh <= 0) return 0;
      if (!pixelsPart || pixelsW !== dw || pixelsH !== dh) {
        pixelsPart = flat.createImageData(dw, dh);
        pixelsView = new Uint32Array(pixelsPart.data.buffer);
        pixelsW = dw; pixelsH = dh;
      }
      if (pixelsBuf !== host.memory.buffer) { pixelsBuf = host.memory.buffer; pixelsSrc = new Uint32Array(pixelsBuf); }
      const out = pixelsView, src = pixelsSrc, base = (from >>> 2);
      let k = 0;
      for (let y = y0; y < y1; y++) {
        const row = base + y * stride + x0;
        for (let x = 0; x < dw; x++) {
          const c = src[row + x];
          out[k++] = 0xff000000 | ((c & 255) << 16) | (c & 0xff00) | ((c >> 16) & 255);
        }
      }
      flat.putImageData(pixelsPart, x0, y0);
      return 0;
    },
    title(p, n) { document.title = str(p, n); return 0; },
    cursor(i) { canvas.style.cursor = ['default', 'pointer', 'text', 'ew-resize', 'ns-resize', 'move', 'not-allowed'][Number(i)] || 'default'; return 0; },
    dark(on) { document.documentElement.style.colorScheme = Number(on) ? 'dark' : 'light'; return 0; },
    // the text field in use, for input methods and on-screen keyboards
    type(x, y, w, h) {
      x = Number(x); y = Number(y); w = Number(w); h = Number(h);
      if (w > 0) {
        typeX = x; typeY = y; typeH = h;
        const el = activeTypeEl();
        if (typingEl && typingEl !== el) unplaceTyping(typingEl);
        typingEl = el;
        if (el === field) markFieldHidden(false);
        placeTyping(el);
        if (!typing || document.activeElement !== el) {
          typing = true;
          focusEl(el);
        } else typing = true;
        if (document.activeElement !== field) markFieldHidden(true);
      } else if (typing) {
        const old = typingEl;
        typing = false;
        typingEl = null;
        if (old) {
          unplaceTyping(old);
          if (document.activeElement === old) {
            old.blur();
            if (canvas) canvas.focus({ preventScroll: true });
          }
        }
        if (document.activeElement !== field) markFieldHidden(true);
      }
      return 0;
    },
    copy(p, n) {
      const t = str(p, n);
      const old = () => {
        if (!field) return;
        field.value = t; field.select(); document.execCommand('copy'); field.value = '';
      };
      if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(t).catch(old); else old();
      return 0;
    },
    paste() {
      // after Ctrl+V the paste event brings the text by itself
      if (performance.now() - pasteAt < 500) return 0;
      if (navigator.clipboard && navigator.clipboard.readText) navigator.clipboard.readText().then((t) => {
        if (!canvas) return;
        pasted = toUtf8.encode(t);
        push(PASTE);
      }, () => {});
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
    semantics(nodes, count) { applySemantics(nodes, count); return 0; },
    reduced() {
      if (typeof matchMedia !== 'function') return 0;
      if (!motion) motion = matchMedia('(prefers-reduced-motion: reduce)');
      return motion.matches ? 1 : 0;
    },
    contrast() {
      if (typeof matchMedia !== 'function') return 0;
      if (!contrastQuery) contrastQuery = matchMedia('(prefers-contrast: more)');
      if (!forcedQuery) forcedQuery = matchMedia('(forced-colors: active)');
      return contrastQuery.matches || forcedQuery.matches ? 1 : 0;
    },
    close() { cleanup(); return 0; },
  };
  for (const name of ['open', 'wait', 'poll', 'frame', 'pixels', 'title', 'cursor', 'dark', 'type', 'copy', 'paste', 'pasted', 'link', 'glyph', 'close', 'semantics', 'reduced', 'contrast']) {
    host.register('ui.' + name, (args) => { const r = api[name](...args); return typeof r === 'number' ? BigInt(r) : r; });
  }
  globalThis.__yui = { push };
  return 'ok';
})()
