// src/web/page.js — the browser platform and page for a Y web module.
//
// It reads the page config, loads NAME.wasm and an optional files.bin, builds
// memfs.js over store.js, and runs the same core.js host the Bun CLI uses.
// The page is the application: a program that opens a gui window gets the
// whole viewport, and a program without one gets the console (stdin/stdout/
// stderr); [web] console = "show" or "hide" overrides that.  ?ytest=1 turns
// the page into a test device: on exit document.title and <pre id=ytest>
// become "YDONE status=<n> out=<base64 stdout>".
//
// No requestAnimationFrame: the scheduler is paced by the host's
// MessageChannel slice.  The site writer links this page and its imports into
// one inline module in index.html, so a site is index.html + NAME.wasm.

import { Host } from './core.js';
import { MemFs } from './memfs.js';
import { Store } from './store.js';
import { CanvasDisplay, installGui } from './gui.js';
import { installAudio } from './audio.js';
import { installWeb } from './web.js';
import { ConsoleStdin, checkFeatures, webPlatform } from './browser.js';

const DEFAULTS = {
  title: '',
  id: '',
  start: 'auto',
  canvas: 'fixed',
  zoom: '1',
  smooth: 'false',
  console: 'auto',
  persist: 'home',
  files: [],
  args: [],
  url_args: 'true',
  env: {},
  stack: '8M',
  pause_hidden: 'true',
  single: 'false',
  template: '',
  module: '',
  module_base64: '',
  files_bin: '',
  files_base64: '',
  bundle: '',
  name: '',
  fuel: '',
};

function toBase64(bytes) {
  let binary = '';
  const chunk = 0x8000;
  for (let off = 0; off < bytes.length; off += chunk) {
    binary += String.fromCharCode.apply(null, bytes.subarray(off, Math.min(bytes.length, off + chunk)));
  }
  return btoa(binary);
}

function fromBase64(text) {
  const binary = atob(String(text));
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

function readConfig() {
  const el = document.getElementById('yweb-config');
  let cfg = {};
  if (el) {
    try {
      cfg = JSON.parse(el.textContent || '{}');
    } catch (e) {
      cfg = {};
    }
  }
  const out = { ...DEFAULTS };
  for (const key of Object.keys(DEFAULTS)) {
    if (cfg[key] !== undefined) out[key] = cfg[key];
  }
  out.args = Array.isArray(out.args) ? out.args.map(String) : out.args ? [String(out.args)] : [];
  out.files = Array.isArray(out.files) ? out.files.map(String) : out.files ? [String(out.files)] : [];
  out.env = out.env && typeof out.env === 'object' && !Array.isArray(out.env) ? out.env : {};
  for (const key of ['start', 'canvas', 'zoom', 'console', 'persist', 'url_args', 'pause_hidden', 'smooth', 'single']) {
    out[key] = String(out[key]);
  }
  return out;
}

async function boot() {
  const cfg = readConfig();
  const params = new URLSearchParams(location.search);
  const ytest = params.get('ytest') === '1';
  const perf = params.get('perf') === '1';
  const body = document.body;
  const placeholder = (value) => typeof value === 'string' && (value.includes('{{') || value.trim() === '');

  // Title and module can be substituted in the HTML or given by the driver in
  // the config JSON (S13's page contract).  ?module= is the test fallback.
  let moduleName = String(cfg.module || '');
  if (placeholder(moduleName)) moduleName = String(body.dataset.module || '');
  if (placeholder(moduleName)) moduleName = String(params.get('module') || '');
  const title = !placeholder(cfg.title)
    ? String(cfg.title)
    : (!placeholder(cfg.name) ? String(cfg.name) : (moduleName ? moduleName.replace(/\.wasm$/, '') : document.title));
  document.title = title;

  // URL overrides (S13).  ?arg= is accepted only when url_args is true.
  const urlArgs = cfg.url_args === 'true' || cfg.url_args === '1' ? params.getAll('arg') : [];
  if (params.get('zoom') !== null) cfg.zoom = params.get('zoom');
  if (params.get('console') !== null) cfg.console = params.get('console');
  if (params.get('fuel') !== null) cfg.fuel = params.get('fuel');
  const trace = params.get('trace') === '1';
  const pauseHidden = cfg.pause_hidden !== 'false';
  const persistHome = cfg.persist !== 'none';
  const storeId = String(cfg.id || title || 'default');

  const consoleOut = document.getElementById('console-out');
  const consolePanel = document.getElementById('console');
  const banner = document.getElementById('banner');
  const overlay = document.getElementById('start-overlay');
  const startButton = document.getElementById('start-button');
  const featureError = document.getElementById('feature-error');
  const statusLine = document.getElementById('status-line');
  let stdin = new ConsoleStdin();
  let sawGesture = false;
  let guiSeen = false;
  let consoleVisible = false;
  let consoleTimer = 0;

  // Feature check before anything is fetched (S13).
  const feature = checkFeatures();
  if (!feature.ok) {
    if (featureError) {
      featureError.hidden = false;
      featureError.textContent = feature.message;
    }
    if (overlay) overlay.hidden = true;
    if (statusLine) statusLine.textContent = 'unsupported browser';
    document.documentElement.dataset.yweb = 'feature-error';
    return;
  }
  document.documentElement.dataset.yweb = 'ready';

  // The canvas is the web gui's display.  It exists before
  // the first host so gui.open can size it and so applyZoom has a target.
  const canvasEl = document.getElementById('ycanvas');
  const stageEl = document.getElementById('stage');
  let canvasDisplay = null;
  if (canvasEl) {
    canvasDisplay = new CanvasDisplay({
      canvas: canvasEl,
      stage: stageEl,
      config: cfg,
      onOpen: guiOpened,
      onZoom: (n) => {
        document.documentElement.style.setProperty('--yzoom', String(n));
      },
    });
  }

  let outBytes = 0;
  let outTextBytes = [];
  let errTextBytes = [];
  let outDec = new TextDecoder();
  let errDec = new TextDecoder();
  let host = null;
  let store = null;
  let memfs = null;
  let running = false;
  let moduleBytes = null;
  let filesBytes = null;

  function appendConsole(text, cls) {
    if (!consoleOut || text === '') return;
    const span = document.createElement('span');
    if (cls) span.className = cls;
    span.textContent = text;
    consoleOut.appendChild(span);
    // Bound the DOM; the raw stdout stays in outChunks for ?ytest=.
    if (consoleOut.textContent.length > 800000) {
      consoleOut.textContent = consoleOut.textContent.slice(-400000);
    }
    consoleOut.scrollTop = consoleOut.scrollHeight;
  }

  function streamStdout(bytes) {
    const copy = Uint8Array.from(bytes);
    if (cfg.console === 'auto' && !guiSeen && !consoleVisible) showTextConsole();
    outBytes += copy.length;
    // ?ytest= has its own buffer; keep both for the panel and the title.
    if (outBytes <= 8 * 1024 * 1024) {
      outTextBytes.push(copy);
    }
    appendConsole(outDec.decode(copy, { stream: true }), null);
  }

  function streamStderr(bytes) {
    const copy = Uint8Array.from(bytes);
    if (cfg.console === 'auto' && !guiSeen && !consoleVisible) showTextConsole();
    if (errTextBytes.length < 1024 * 1024) errTextBytes.push(copy);
    const text = errDec.decode(copy, { stream: true });
    appendConsole(text, 'err');
    for (const line of text.split('\n')) if (line !== '') console.error('[ywerr] ' + line);
  }

  // stdin: the panel's input line, or ?stdin= in test mode.
  const stdinPrefill = params.get('stdin');
  function resetStdin() {
    stdin = new ConsoleStdin();
    if (stdinPrefill !== null) {
      stdin.push(stdinPrefill);
      stdin.close();
    }
  }
  resetStdin();

  async function fetchOptional(name) {
    if (!name) return null;
    try {
      const res = await fetch(name, { cache: 'no-cache' });
      if (!res.ok) return null;
      return new Uint8Array(await res.arrayBuffer());
    } catch (e) {
      return null;
    }
  }

  async function loadInputs() {
    if (moduleBytes === null) {
      if (cfg.module_base64) {
        moduleBytes = fromBase64(cfg.module_base64);
      } else {
        if (placeholder(moduleName)) throw new Error('the page has no module name');
        const res = await fetch(moduleName, { cache: 'no-cache' });
        if (!res.ok) throw new Error('cannot load ' + moduleName + ' (' + res.status + ')');
        moduleBytes = new Uint8Array(await res.arrayBuffer());
      }
    }
    if (filesBytes === null) {
      if (cfg.files_base64) filesBytes = fromBase64(cfg.files_base64);
      else if (cfg.bundle) filesBytes = await fetchOptional(String(cfg.bundle));
      else if (cfg.files_bin) filesBytes = await fetchOptional(String(cfg.files_bin));
      else if (cfg.files && cfg.files.length > 0) filesBytes = await fetchOptional('files.bin');
    }
  }

  async function makeHost() {
    store = new Store({ id: storeId });
    if (persistHome) await store.open();
    let records = new Map();
    if (persistHome && store.available) records = await store.load();
    memfs = new MemFs({ files: filesBytes, records });
    if (persistHome) {
      store.attach(memfs);
      memfs.store = store;
    }
    store.onstate = (error) => {
      if (error) notice('Not saved in this browser: ' + error);
      else if (banner && banner.className === 'notice') banner.hidden = true;
    };
    if (persistHome && !store.available) {
      notice('Saves will not persist: ' + (store.error || 'IndexedDB is unavailable.'));
    }
    const env = [
      'HOME=/home/web', 'USER=web', 'LOGNAME=web', 'PATH=/bin',
      'PWD=/app', 'LANG=C.UTF-8', 'TZ=UTC',
    ];
    for (const key of Object.keys(cfg.env)) env.push(key + '=' + String(cfg.env[key]));
    const fuelRaw = cfg.fuel === '' ? 1000000 : Number(cfg.fuel);
    const fuel = Number.isFinite(fuelRaw) && fuelRaw > 0 ? Math.floor(fuelRaw) : 1000000;
    const argv = [title || 'a.out', ...cfg.args.map(String), ...urlArgs];
    host = new Host(moduleBytes, {
      argv,
      env,
      cwd: '/app',
      fs: memfs,
      console: stdin,
      stdout: streamStdout,
      stderr: streamStderr,
      fuel,
      trace,
    });
    if (perf) {
      host.sched.perf = true;
      globalThis.__ywebPerf = () => {
        const xs = host.sched.sliceMs.slice().sort((a, b) => a - b);
        if (xs.length === 0) return { n: 0, p50: 0, p95: 0, max: 0 };
        const q = (f) => xs[Math.min(xs.length - 1, Math.floor(f * xs.length))];
        return { n: xs.length, p50: q(0.5), p95: q(0.95), max: xs[xs.length - 1] };
      };
    }
    // W7/S12: the AudioContext is created lazily by the first audio.open; the
    // platform also owns the gesture hook, the mute gain and pause_hidden.
    host.audio = installAudio(host, { browser: true });
    if (sawGesture) host.audio.gesture();
    globalThis.__ywebAudio = () => (host && host.audio ? host.audio.stats() : null);
    // W8/S10: the web.* names over the page's own location, eval, window.open,
    // fetch, downloads and storage. A page that asks for durable files also
    // asks the browser not to evict them.
    let asked = false;
    host.web = installWeb(host, webPlatform({
      persist: async () => {
        if (!persistHome || !store || !(await store.settled())) return false;
        if (!asked && navigator.storage && navigator.storage.persist) {
          asked = true;
          navigator.storage.persist().catch(() => {});
        }
        return true;
      },
    }));
    if (persistHome) host.vfs.store = store;
    if (canvasDisplay) {
      host.gui = installGui(host, canvasDisplay);
      canvasDisplay.bind(host.gui);
    }
    host.onGuiOpen = guiOpened;
    globalThis.__ywebHost = host;
    globalThis.__yweb = { host, store, memfs, status: null };
  }

  function applyZoom(value) {
    // The canvas display owns the effective zoom: "auto" is the largest
    // integer that fits the stage (or 1 in fit mode), and it sets the CSS size.
    let n = 1;
    if (canvasDisplay) n = canvasDisplay.setZoom(value);
    else {
      const zoom = String(value);
      n = zoom === 'auto' ? 1 : Math.max(1, Math.min(8, Number(zoom) || 1));
    }
    document.documentElement.style.setProperty('--yzoom', String(n));
    const canvas = document.getElementById('ycanvas');
    if (canvas) canvas.style.imageRendering = cfg.smooth === 'true' ? 'auto' : 'pixelated';
  }

  // A page has no shell: the application fills it.  The one piece of
  // furniture a non-gui program needs is its console.  "auto" shows it on the
  // first byte of output, or after a short grace period for a program that
  // only waits on stdin; a gui window cancels both and takes the page.
  function hideConsole() {
    consoleVisible = false;
    if (consolePanel) {
      consolePanel.hidden = true;
      consolePanel.classList.remove('overlay');
    }
    body.classList.remove('text-mode');
  }

  function showTextConsole() {
    if (cfg.console !== 'auto' || guiSeen || !consolePanel) return;
    consoleVisible = true;
    consolePanel.hidden = false;
    consolePanel.classList.remove('overlay');
    body.classList.add('text-mode');
  }

  function showOverlayConsole() {
    if (!consolePanel) return;
    consoleVisible = true;
    consolePanel.hidden = false;
    consolePanel.classList.add('overlay');
    body.classList.remove('text-mode');
  }

  function applyConsole(value) {
    if (!consolePanel) return;
    const mode = String(value);
    if (mode === 'hide') hideConsole();
    else if (mode === 'show') showOverlayConsole();
    else hideConsole();
  }

  // W6's gui.js calls this on the first gui.open: the canvas becomes visible,
  // and "auto" takes the console away now that the app has a window.
  function guiOpened() {
    const canvas = document.getElementById('ycanvas');
    if (canvas) canvas.classList.add('visible');
    if (consoleTimer) { clearTimeout(consoleTimer); consoleTimer = 0; }
    guiSeen = true;
    if (cfg.console !== 'show') hideConsole();
  }
  globalThis.__ywebGuiOpened = guiOpened;

  // A message beside a running program. The reader can put it away.
  function notice(text) {
    if (!banner) return;
    banner.hidden = false;
    banner.className = 'notice';
    banner.textContent = text + ' ';
    const close = document.createElement('button');
    close.textContent = 'Dismiss';
    close.addEventListener('click', () => { banner.hidden = true; });
    banner.appendChild(close);
  }

  function showBanner(text, kind) {
    if (!banner) return;
    banner.hidden = false;
    banner.className = kind || '';
    banner.textContent = text;
    let again = document.getElementById('run-again');
    if (!again) {
      again = document.createElement('button');
      again.id = 'run-again';
      again.textContent = 'Run again';
      // A canvas whose WebGL context was lost cannot be drawn to again.
      again.addEventListener('click', () => { if (guiSeen) location.reload(); else restart(); });
      banner.appendChild(document.createTextNode(' '));
      banner.appendChild(again);
    }
  }

  async function finish(status) {
    running = false;
    if (consoleTimer) { clearTimeout(consoleTimer); consoleTimer = 0; }
    if (persistHome && store) {
      try { await store.flush(); } catch (e) { /* a closed private store */ }
    }
    const trapped = !!(host && host.trapped);
    const message = host && host.sched && host.sched.message ? host.sched.message : '';
    if (trapped || message) {
      const detail = message || (host && host.trapSignal ? 'signal ' + host.trapSignal : 'status ' + status);
      showBanner('Trap: ' + detail, 'trap');
    } else if (status !== 0 && guiSeen && !consoleVisible && !ytest) {
      // The console is hidden behind the window; its last words say why.
      const said = errTextBytes.map((b) => new TextDecoder().decode(b)).join('').trim().split('\n').pop();
      showBanner(said || 'Program exited (status ' + status + ')', 'trap stopped');
    } else if (consoleVisible || ytest) {
      showBanner('Program exited (status ' + status + ')', 'exit');
    }
    if (statusLine) statusLine.textContent = 'status ' + status;
    document.documentElement.dataset.yweb = (trapped || message) ? 'trap' : 'exit';
    if (globalThis.__yweb) globalThis.__yweb.status = status;
    if (ytest) {
      const out = [];
      for (const b of outTextBytes) out.push(b);
      let total = 0;
      for (const b of out) total += b.length;
      const all = new Uint8Array(total);
      let off = 0;
      for (const b of out) { all.set(b, off); off += b.length; }
      let titleText = 'YDONE status=' + status + ' out=' + toBase64(all);
      if (perf && host && host.sched && host.sched.sliceMs.length > 0) {
        const xs = host.sched.sliceMs.slice().sort((a, b) => a - b);
        const q = (f) => xs[Math.min(xs.length - 1, Math.floor(f * xs.length))];
        const line = ' perf n=' + xs.length + ' p50=' + q(0.5).toFixed(3)
          + ' p95=' + q(0.95).toFixed(3) + ' max=' + xs[xs.length - 1].toFixed(3);
        titleText += line;
        let pp = document.getElementById('perf');
        if (!pp) {
          pp = document.createElement('pre');
          pp.id = 'perf';
          document.body.appendChild(pp);
        }
        pp.textContent = line;
      }
      document.title = titleText;
      let pre = document.getElementById('ytest');
      if (!pre) {
        pre = document.createElement('pre');
        pre.id = 'ytest';
        document.body.appendChild(pre);
      }
      pre.textContent = titleText;
      document.documentElement.dataset.yweb = 'done';
      globalThis.__ywebDone = { status, out: toBase64(all) };
    }
  }

  async function start() {
    if (running) return;
    if (overlay) overlay.hidden = true;
    if (banner) banner.hidden = true;
    if (featureError) featureError.hidden = true;
    running = true;
    appendConsole('', null);
    if (statusLine) statusLine.textContent = 'running';
    try {
      await loadInputs();
      applyConsole(cfg.console);
      await makeHost();
      if (cfg.console === 'auto') {
        consoleTimer = setTimeout(() => { if (!guiSeen) showTextConsole(); }, 300);
      };
      // The click is the gesture audio needs; W6's canvas takes focus too.
      const canvas = document.getElementById('ycanvas');
      if (canvas && typeof canvas.focus === 'function') { try { canvas.focus(); } catch (e) {} }
      // Audio's gesture hook is the capture listener below: only a real
      // pointerdown/keydown resumes the context, not an automatic start.
      document.documentElement.dataset.yweb = 'running';
      const status = await host.runAsync();
      await finish(status);
    } catch (e) {
      running = false;
      const message = e && e.message ? e.message : String(e);
      if (statusLine) statusLine.textContent = 'error';
      showBanner('Error: ' + message, 'trap');
      document.documentElement.dataset.yweb = 'error';
      if (ytest) {
        const titleText = 'YDONE status=134 out=';
        document.title = titleText;
        let pre = document.getElementById('ytest');
        if (!pre) { pre = document.createElement('pre'); pre.id = 'ytest'; document.body.appendChild(pre); }
        pre.textContent = titleText;
        globalThis.__ywebDone = { status: 134, out: '' };
      }
    }
  }

  async function restart() {
    if (running) return;
    // A new Store + MemFs reloads /home/web; moduleBytes stay cached.
    outBytes = 0;
    outTextBytes = [];
    errTextBytes = [];
    outDec = new TextDecoder();
    errDec = new TextDecoder();
    resetStdin();
    if (consoleOut) consoleOut.textContent = '';
    if (banner) banner.hidden = true;
    await start();
  }

  const stdinForm = document.getElementById('stdin-form');
  const stdinLine = document.getElementById('stdin-line');
  if (stdinForm) {
    stdinForm.addEventListener('submit', (ev) => {
      ev.preventDefault();
      if (!stdinLine) return;
      stdin.push(stdinLine.value + '\n');
      stdinLine.value = '';
      if (host) host.notifyFd();
    });
  }
  const eofButton = document.getElementById('stdin-eof');
  if (eofButton) eofButton.addEventListener('click', () => {
    stdin.close();
    if (host) host.notifyFd();
  });

  // W7/S12: the first pointerdown or keydown anywhere resumes the AudioContext
  // and drops any queue beyond 100 ms.  Capture runs before the canvas's own
  // handlers, so the resume is requested before audio starts piling up.
  const noteGesture = () => {
    sawGesture = true;
    if (host && host.audio) host.audio.gesture();
  };
  if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
    window.addEventListener('pointerdown', noteGesture, true);
    window.addEventListener('keydown', noteGesture, true);
  }

  // pause_hidden: freeze CLOCK_MONOTONIC and the scheduler, suspend audio, and
  // flush /home/web before the tab goes away.  The last part runs even when
  // pause_hidden is false.
  document.addEventListener('visibilitychange', () => {
    const hidden = document.visibilityState === 'hidden';
    if (pauseHidden && host) host.setHidden(hidden);
    if (hidden && persistHome && store) store.flush().catch(() => {});
  });
  globalThis.__ywebSetHidden = (hidden) => {
    if (pauseHidden && host) host.setHidden(!!hidden);
  };

  applyZoom(cfg.zoom);
  applyConsole(cfg.console);

  const wantClick = cfg.start === 'click' && !ytest;
  if (wantClick && overlay) {
    overlay.hidden = false;
    if (startButton) startButton.addEventListener('click', () => { start(); });
  } else {
    await start();
  }
}

boot().catch((e) => {
  const message = e && e.message ? e.message : String(e);
  const err = document.getElementById('feature-error');
  if (err) { err.hidden = false; err.textContent = 'Error: ' + message; }
  document.documentElement.dataset.yweb = 'error';
});
