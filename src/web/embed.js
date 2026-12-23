// src/web/embed.js — ycc and the programs it builds, inside another page.
//
// tools/web-release.py links this module and its imports into one classic
// script and puts it in the release asset ycc-web.js, beside the compiler.
// A page that loads the asset (the utilbox playground does) needs to know
// nothing about the host: it talks to the two roles below in messages. That
// makes the messages the contract. A page written today has to work with
// tomorrow's release, so add fields and events freely, but give PROTOCOL a new
// number before changing what an existing one means.
//
// The compiler, in a Worker:   Yweb.serveCompiler(self)
//   <- { type: 'init', wasm }                      ycc.wasm's bytes
//   -> { type: 'ready' } | { type: 'failed', message }
//   <- { type: 'run', id, args, files: {path: text|bytes}, want: [path] }
//   -> { type: 'done', id, status, stdout, stderr, files: {path: bytes}, ms }
//      Paths are relative to the compiler's working directory. Every run starts
//      from an empty one.
//   <- { type: 'lsp', files }          a language server for the files under
//                                      file:///src, until 'lsp-stop'
//   <- { type: 'lsp-files', files }    files on its disk changed; null: removed
//   <- { type: 'lsp-send', message }   -> { type: 'lsp-message', message }
//                                      -> { type: 'lsp-exit', status }
//
// A program, in a frame of its own:   Yweb.serveProgram(window, post)
//   -> { type: 'ready', protocol, problem }        problem: why it cannot run here
//   <- { type: 'start', wasm, args, env, files, stdin, tty: {cols, rows}, muted }
//   -> { type: 'started', threads, gui, audio }
//   -> { type: 'output', fd, data }                <- { type: 'ack', bytes }
//   -> { type: 'tty', raw, echo }                  the program changed the terminal
//   -> { type: 'input', wanted }                   it waits, or no longer waits, for stdin
//   <- { type: 'stdin', data } | { type: 'eof' } | { type: 'tty-size', cols, rows }
//   -> { type: 'window', state, kind, width, height, title }
//      state: open, title, size, close; kind: gui (pixels), ui (std/ui). The page
//      gives the frame that size, and a frame that changes size resizes the window.
//   <- { type: 'window-close' } | { type: 'focus' }
//   -> { type: 'audio', state, rate, channels, peaks }     state: open, play, close
//   <- { type: 'mute', on } | { type: 'pause', on }
//   -> { type: 'log', text }                       web.log
//   -> { type: 'files', files: [{ path, size }] }  what it wrote; size -1: removed
//   <- { type: 'read', id, path }      -> { type: 'file', id, path, data }
//   -> { type: 'stats', threads, memory }
//   -> { type: 'exit', status, signal, message, ms }

import { Host, validateModule, findCustomSection } from './core.js';
import { MemFs } from './memfs.js';
import { CanvasDisplay, installGui } from './gui.js';
import { installAudio } from './audio.js';
import { installWeb } from './web.js';
import { ConsoleStdin, checkFeatures, webPlatform } from './browser.js';
import { Tty } from './tty.js';
import { U8 } from './bytes.js';

export const PROTOCOL = 1;

const HOME = '/home/web';
const utf8 = new TextDecoder();
const toBytes = (v) => (typeof v === 'string' ? new TextEncoder().encode(v) : new Uint8Array(v));

function install(fs, root, files) {
  for (const [path, data] of Object.entries(files || {})) {
    fs.importRecord(root + '/' + path.replace(/^\/+/, ''), { data: toBytes(data) });
  }
}

function join(parts) {
  let n = 0;
  for (const p of parts) n += p.length;
  const out = new Uint8Array(n);
  let at = 0;
  for (const p of parts) { out.set(p, at); at += p.length; }
  return out;
}

const environment = (more = {}) => {
  const env = { HOME, USER: 'web', LOGNAME: 'web', PATH: '/bin', LANG: 'C.UTF-8', TZ: 'UTC', ...more };
  return Object.keys(env).map((k) => k + '=' + env[k]);
};

// -- the compiler -------------------------------------------------------------

class Compiler {
  constructor(wasm) {
    this.checked = validateModule(wasm);
    if (!this.checked.ok) throw new Error(this.checked.errors.join('; '));
    // ycc reads its std pack from the end of /proc/self/exe. In a module that
    // is the custom section "ypack", and the pack finds itself from its end.
    this.pack = findCustomSection(wasm, 'ypack') || new Uint8Array(0);
  }

  host(args, files, opts) {
    const fs = new MemFs();
    fs.importRecord('/bin/ycc', { data: this.pack, mode: 0o755 });
    install(fs, '/src', files);
    return new Host(this.checked, {
      argv: ['/bin/ycc', ...args], env: environment({ PWD: '/src' }), cwd: '/src', fs, fuel: 0x7fffffff, ...opts,
    });
  }

  run({ args, files, want }) {
    const out = [], err = [];
    const from = performance.now();
    const host = this.host(args, files, {
      stdin: () => new Uint8Array(0),
      stdout: (b) => out.push(Uint8Array.from(b)),
      stderr: (b) => err.push(Uint8Array.from(b)),
    });
    let status;
    try {
      status = host.run();
    } catch (e) {
      status = 134;
      err.push(toBytes('ycc: ' + (e && e.message ? e.message : e) + '\n'));
    }
    if (host.sched.message) err.push(toBytes('ycc: ' + host.sched.message + '\n'));
    const made = {};
    for (const path of want || []) {
      const rec = host.vfs.fs.record('/src/' + path);
      if (rec && rec.kind === 'file') made[path] = Uint8Array.from(rec.data);
    }
    return { status, stdout: utf8.decode(join(out)), stderr: utf8.decode(join(err)), files: made, ms: performance.now() - from };
  }
}

// `ycc lsp` on stdio: JSON-RPC values in, JSON-RPC values out. It forks a worker
// and a process for every check, which the host does (Host.sysFork).
class LanguageServer {
  constructor(compiler, { files }, post) {
    this.input = new ConsoleStdin();
    this.buffer = new Uint8Array(0);
    this.post = post;
    this.host = compiler.host(['lsp', '--stdio'], files, {
      console: this.input,
      stdout: (b) => this.receive(b),
      stderr: () => {},
      fuel: 4000000,
    });
    this.host.runAsync().then(
      (status) => post({ type: 'lsp-exit', status }),
      () => post({ type: 'lsp-exit', status: 134 }),
    );
  }

  send(message) {
    const body = toBytes(JSON.stringify(message));
    this.input.push(join([toBytes('Content-Length: ' + body.length + '\r\n\r\n'), body]));
    this.host.notifyFd();
  }

  files(files) {
    const { fs } = this.host.vfs;
    for (const [path, data] of Object.entries(files)) {
      if (data !== null) install(fs, '/src', { [path]: data });
      else if (fs.record('/src/' + path)) fs.unlinkSync('/src/' + path);
    }
  }

  receive(bytes) {
    this.buffer = join([this.buffer, bytes]);
    for (;;) {
      const text = utf8.decode(this.buffer.subarray(0, 200));
      const m = /^(?:[^\r\n]+\r\n)*?Content-Length: (\d+)\r\n(?:[^\r\n]+\r\n)*\r\n/i.exec(text);
      if (!m) return;
      const end = m[0].length + Number(m[1]);
      if (this.buffer.length < end) return;
      const body = utf8.decode(this.buffer.subarray(m[0].length, end));
      this.buffer = this.buffer.slice(end);
      this.post({ type: 'lsp-message', message: JSON.parse(body) });
    }
  }

  stop() {
    this.input.close();
    this.host.notifyFd();
  }
}

export function serveCompiler(port) {
  let compiler = null;
  let server = null;
  const post = (m, move) => port.postMessage(m, move || []);
  port.onmessage = ({ data: m }) => {
    if (m.type === 'init') {
      try {
        const able = checkFeatures();
        if (!able.ok) throw new Error(able.message);
        compiler = new Compiler(new Uint8Array(m.wasm));
        post({ type: 'ready' });
      } catch (e) {
        post({ type: 'failed', message: String(e && e.message ? e.message : e) });
      }
    } else if (m.type === 'run') {
      let r;
      try {
        r = compiler.run(m);
      } catch (e) {
        r = { status: 134, stdout: '', stderr: 'ycc: ' + (e && e.message ? e.message : e) + '\n', files: {}, ms: 0 };
      }
      post({ type: 'done', id: m.id, ...r }, Object.values(r.files).map((b) => b.buffer));
    } else if (m.type === 'lsp') {
      server = new LanguageServer(compiler, m, post);
    } else if (m.type === 'lsp-files') {
      if (server) server.files(m.files);
    } else if (m.type === 'lsp-send') {
      if (server) server.send(m.message);
    } else if (m.type === 'lsp-stop') {
      if (server) server.stop();
      server = null;
    }
  };
}

// -- a program ----------------------------------------------------------------

// The frame is the window: the program's first size is what the page is asked
// to give the frame, and from then on the frame's size is the window's.
class FrameDisplay extends CanvasDisplay {
  constructor(opts) {
    super({ ...opts, config: { canvas: 'fixed', zoom: '1' } });
    this.tell = opts.tell;
    addEventListener('resize', () => this.follow());
  }

  open(win, req) {
    const size = super.open(win, req);
    this.asked = size.width + 'x' + size.height;
    this.tell({ state: 'open', kind: 'gui', title: req.title, ...size });
    return size;
  }

  // The frame reaches the size asked for a moment after 'open'; only a size
  // the program did not ask for is the user resizing.
  follow() {
    if (!this.win || !this.gui) return;
    const w = innerWidth, h = innerHeight;
    if (w < 1 || h < 1) return;
    if (this.asked) { if (this.asked === w + 'x' + h) this.asked = ''; return; }
    if (w === this.win.width && h === this.win.height) return;
    this.canvas.width = w;
    this.canvas.height = h;
    this.gui.displayResize(this.win, w, h);
    this.applyLayout();
  }

  resize(win, w, h) {
    super.resize(win, w, h);
    this.asked = w + 'x' + h;
    this.tell({ state: 'size', width: w, height: h });
  }

  title(win, text) {
    super.title(win, text);
    this.tell({ state: 'title', title: text });
  }

  close(win) {
    super.close(win);
    this.tell({ state: 'close' });
  }
}

// Output the page has not taken yet. Past this the program waits, so a loop
// that prints for ever cannot fill the page's queue.
const UNREAD_MAX = 1 << 20;

class Program {
  constructor(page, post) {
    this.page = page;
    this.post = post;
    this.input = new ConsoleStdin();
    this.pending = [];
    this.unread = 0;
    this.room = null;
    this.changed = new Map();
    this.flushTimer = 0;
    this.wanted = false;
    this.host = null;
    this.uiOpen = false;
  }

  emit(fd, bytes) {
    const last = this.pending[this.pending.length - 1];
    if (last && last.fd === fd) last.parts.push(Uint8Array.from(bytes));
    else this.pending.push({ fd, parts: [Uint8Array.from(bytes)] });
    this.unread += bytes.length;
    if (!this.flushTimer) this.flushTimer = setTimeout(() => this.flush(), 12);
  }

  flush() {
    clearTimeout(this.flushTimer);
    this.flushTimer = 0;
    for (const { fd, parts } of this.pending) {
      const data = join(parts);
      this.post({ type: 'output', fd, data }, [data.buffer]);
    }
    this.pending = [];
    if (this.changed.size) {
      const files = [...this.changed].map(([path, size]) => ({ path, size }));
      this.changed.clear();
      this.post({ type: 'files', files });
    }
  }

  // MemFs reports each change here (its `store`); only the program's own
  // directory is worth showing.
  noteFile(path) {
    const rec = this.fs.nodes.get(path);
    if (rec && rec.kind !== 'file') return;
    this.changed.set(path.startsWith(HOME + '/') ? path.slice(HOME.length + 1) : path, rec ? rec.size : -1);
    if (!this.flushTimer) this.flushTimer = setTimeout(() => this.flush(), 12);
  }

  // The scheduler's turn of the event loop between slices.
  async breathe() {
    if (this.unread > UNREAD_MAX) {
      this.flush();
      await new Promise((resolve) => { this.room = resolve; });
      return;
    }
    const waits = this.host.sched.threads.some((t) => t.state === 'blocked' && t.wait && t.wait.kind === 'stdin-console');
    this.setWanted(waits && !this.input.hasData() && !this.input.eof);
    await new Promise((resolve) => { this.turn = resolve; this.channel.port2.postMessage(0); });
  }

  setWanted(on) {
    if (on === this.wanted) return;
    this.wanted = on;
    this.flush();
    this.post({ type: 'input', wanted: on });
  }

  tellWindow(m) {
    this.flush();
    this.post({ type: 'window', ...m });
  }

  // std/ui draws on a canvas of its own (ui_web.js) and calls this once.
  watchUi() {
    this.uiOpen = true;
    const doc = this.page.document;
    this.tellWindow({ state: 'open', kind: 'ui', title: doc.title, width: 0, height: 0 });
    let title = doc.title;
    new MutationObserver(() => {
      if (doc.title !== title) { title = doc.title; this.tellWindow({ state: 'title', title }); }
      if (this.uiOpen && !doc.getElementById('yui')) { this.uiOpen = false; this.tellWindow({ state: 'close' }); }
    }).observe(doc.documentElement, { childList: true, subtree: true, characterData: true });
  }

  watchAudio(audio) {
    const open = audio.open.bind(audio), write = audio.write.bind(audio), close = audio.close.bind(audio);
    audio.open = (rate, channels) => {
      const h = open(rate, channels);
      if (h > 0) this.post({ type: 'audio', state: 'open', rate: Number(rate), channels: Number(channels) });
      return h;
    };
    // One peak per 512 samples of what is written: enough to draw a waveform.
    audio.write = (h, ptr, len) => {
      const n = Number(len) >> 1;
      const bytes = this.host.memoryBytes(Number(ptr), n * 2);
      if (bytes) {
        const pcm = new DataView(bytes.buffer, bytes.byteOffset, n * 2);
        const peaks = new Float32Array(Math.ceil(n / 512));
        for (let i = 0; i < n; i++) {
          const v = Math.abs(pcm.getInt16(i * 2, true)) / 32768;
          if (v > peaks[i >> 9]) peaks[i >> 9] = v;
        }
        this.post({ type: 'audio', state: 'play', peaks });
      }
      return write(h, ptr, len);
    };
    audio.close = (h) => { this.post({ type: 'audio', state: 'close' }); return close(h); };
  }

  async start(m) {
    const page = this.page;
    const from = performance.now();
    this.channel = new MessageChannel();
    this.channel.port1.onmessage = () => this.turn();
    this.fs = new MemFs({ persistRoot: '/', store: { changed: (path) => this.noteFile(path) } });
    const store = this.fs.store;
    this.fs.store = null; // the files it starts with are not news
    install(this.fs, HOME, m.files);
    this.fs.store = store;
    if (m.stdin !== undefined && m.stdin !== null) { this.input.push(m.stdin); this.input.close(); }
    if (m.tty) this.tty = new Tty({ ...m.tty, onMode: (t) => { this.flush(); this.post({ type: 'tty', raw: t.raw, echo: t.echo }); } });
    let status = 134, message = '';
    try {
      const host = this.host = new Host(new Uint8Array(m.wasm), {
        argv: m.args && m.args.length ? m.args : ['program'],
        env: environment({ PWD: HOME, ...(m.tty ? { TERM: 'xterm-256color', COLORTERM: 'truecolor' } : {}), ...m.env }),
        cwd: HOME,
        fs: this.fs,
        console: this.input,
        tty: this.tty,
        stdout: (b) => this.emit(1, b),
        stderr: (b) => this.emit(2, b),
        platform: { yieldLoop: () => this.breathe() },
      });
      host.audio = installAudio(host, { browser: true, muted: !!m.muted });
      host.audio.gesture(); // the page starts a program from a click
      this.watchAudio(host.audio);
      installWeb(host, webPlatform({ log: (text) => { this.flush(); this.post({ type: 'log', text }); } }));
      const display = new FrameDisplay({
        canvas: page.document.getElementById('ycanvas'),
        stage: page.document.getElementById('stage'),
        tell: (w) => this.tellWindow(w),
      });
      host.gui = installGui(host, display);
      display.bind(host.gui);
      // The names ui_web.js looks for (std/ui).
      page.__ywebHost = host;
      page.__ywebGuiOpened = () => this.watchUi();
      const { threads, gui, audio } = host.info;
      this.post({ type: 'started', threads: !!threads, gui: !!gui, audio: !!audio });
      const stats = setInterval(() => this.post({ type: 'stats', threads: host.sched.liveCount(), memory: host.memory.buffer.byteLength }), 500);
      try {
        status = await host.runAsync();
      } finally {
        clearInterval(stats);
      }
      message = host.sched.message || '';
    } catch (e) {
      message = String(e && e.message ? e.message : e);
    }
    this.flush();
    this.post({
      type: 'exit', status, message, ms: performance.now() - from,
      signal: this.host && this.host.trapped ? this.host.trapSignal || 11 : 0,
    });
  }

  receive(m) {
    const host = this.host;
    switch (m.type) {
      case 'start': this.start(m); break;
      case 'ack':
        this.unread -= m.bytes;
        if (this.room && this.unread <= UNREAD_MAX / 2) { const go = this.room; this.room = null; go(); }
        break;
      case 'stdin': this.setWanted(false); this.input.push(m.data); if (host) host.notifyFd(); break;
      case 'eof': this.setWanted(false); this.input.close(); if (host) host.notifyFd(); break;
      case 'tty-size': if (this.tty) this.tty.resize(m.cols, m.rows); break;
      case 'window-close':
        if (host && host.gui && host.gui.display.win) host.gui.display.pagehide();
        else if (this.page.__yui) this.page.__yui.push(8);
        break;
      case 'focus': {
        const canvas = this.page.document.getElementById(this.uiOpen ? 'yui' : 'ycanvas');
        if (canvas) canvas.focus({ preventScroll: true });
        break;
      }
      case 'mute': if (host && host.audio) host.audio.setMuted(m.on); break;
      case 'pause': if (host) host.setHidden(m.on); break;
      case 'read': {
        const rec = this.fs && this.fs.record(m.path.startsWith('/') ? m.path : HOME + '/' + m.path);
        const data = rec && rec.kind === 'file' ? Uint8Array.from(rec.data) : null;
        this.post({ type: 'file', id: m.id, path: m.path, data }, data ? [data.buffer] : []);
        break;
      }
      default: // a newer page: what it asks for is not in this release
    }
  }
}

const STAGE = '<style>html,body{margin:0;height:100%;overflow:hidden;background:#000}'
  + '#stage{position:fixed;inset:0}#ycanvas{display:none;outline:none}#ycanvas.visible{display:block}</style>'
  + '<div id="stage"><canvas id="ycanvas" tabindex="0"></canvas></div>';

export function serveProgram(page, post) {
  const able = checkFeatures();
  page.document.body.innerHTML = STAGE;
  const program = new Program(page, post);
  post({ type: 'ready', protocol: PROTOCOL, problem: able.ok ? '' : able.message });
  return (m) => program.receive(m);
}
