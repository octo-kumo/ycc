// src/web/browser.js — what the page (page.js) and an embedding page (embed.js)
// share: the browser's half of std/web, stdin typed by a person, and the check
// that this browser can run a Y module at all.

// -- the web.* host functions (W8/S10) ---------------------------------------
//
// The page is platform "browser": param reads location.search, eval runs the
// code as an expression first (so "1 + 1" is 2) and as a function body second
// (so "return 7" is 7), open_url is one window.open, and fetch is the page's
// own fetch: a status outside 2xx or a network error is none in Y.

function browserEval(js) {
  try {
    return new Function('return (' + js + '\n)')();
  } catch (e) {
    if (!(e && e.name === 'SyntaxError')) throw e;
    return new Function(js)();
  }
}

function browserParam(name) {
  try {
    return new URLSearchParams(location.search).get(name);
  } catch (e) {
    return null;
  }
}

function browserOpenUrl(url) {
  const w = window.open(url, '_blank');
  if (!w) return false;
  try { w.opener = null; } catch (e) { /* cross-origin */ }
  return true;
}

async function browserFetchBytes(url) {
  try {
    const res = await fetch(url, { cache: 'no-cache' });
    if (!res.ok) return null;
    return new Uint8Array(await res.arrayBuffer());
  } catch (e) {
    return null;
  }
}

function browserDownload(name, bytes) {
  const url = URL.createObjectURL(new Blob([bytes]));
  const a = document.createElement('a');
  a.href = url;
  a.download = name;
  a.click();
  // The browser reads the blob after this task.
  setTimeout(() => URL.revokeObjectURL(url), 60000);
  return true;
}

/** installWeb's options for a browser page; `more` overrides some of them. */
export function webPlatform(more = {}) {
  return {
    platform: 'browser',
    param: browserParam,
    eval: browserEval,
    log: (text) => console.log(text),
    openUrl: browserOpenUrl,
    fetchBytes: browserFetchBytes,
    download: browserDownload,
    ...more,
  };
}

function bytesOf(value) {
  return value instanceof Uint8Array ? value : new TextEncoder().encode(String(value));
}

export class ConsoleStdin {
  constructor() {
    this.chunks = [];
    this.pos = 0;
    this.eof = false;
    this.waiters = [];
  }

  _wake() {
    const waiters = this.waiters;
    this.waiters = [];
    for (const wake of waiters) wake();
  }

  waitPromise() {
    if (this.hasData() || this.eof) return Promise.resolve();
    return new Promise((resolve) => this.waiters.push(resolve));
  }

  push(text) {
    if (text === null || text === undefined) return;
    this.chunks.push(bytesOf(text));
    this._wake();
  }

  close() {
    this.eof = true;
    this._wake();
  }

  hasData() {
    return this.pos < this._length();
  }

  _length() {
    let n = 0;
    for (const c of this.chunks) n += c.length;
    return n;
  }

  read(n) {
    if (!this.hasData()) return this.eof ? new Uint8Array(0) : { block: { kind: 'stdin-console', stdin: this } };
    const out = new Uint8Array(Math.min(n, this._length() - this.pos));
    let off = 0;
    while (off < out.length && this.chunks.length > 0) {
      const first = this.chunks[0];
      const take = Math.min(first.length, out.length - off);
      out.set(first.subarray(0, take), off);
      off += take;
      if (take === first.length) this.chunks.shift();
      else this.chunks[0] = first.subarray(take);
    }
    return out;
  }
}

// -- the feature check -------------------------------------------------------

// The feature check's 30-byte module: one void function whose body is
// "return_call 0" plus an empty custom section.  WebAssembly.validate compiles
// it, so a browser without the tail-call proposal rejects it before we fetch
// anything.
const RETURN_CALL_MODULE = new Uint8Array([
  0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00, // magic + version
  0x01, 0x04, 0x01, 0x60, 0x00, 0x00,             // type: () -> ()
  0x03, 0x02, 0x01, 0x00,                         // function 0 has type 0
  0x0a, 0x06, 0x01, 0x04, 0x00, 0x12, 0x00, 0x0b, // code: return_call 0
  0x00, 0x02, 0x00, 0x00,                         // empty custom section
]);

const I64_IDENTITY_MODULE = new Uint8Array([
  0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00,
  0x01, 0x06, 0x01, 0x60, 0x01, 0x7e, 0x01, 0x7e, // (i64) -> i64
  0x03, 0x02, 0x01, 0x00,
  0x07, 0x05, 0x01, 0x01, 0x66, 0x00, 0x00,       // export "f"
  0x0a, 0x06, 0x01, 0x04, 0x00, 0x20, 0x00, 0x0b, // local.get 0
]);

const TAIL_CALL_ERROR =
  'This browser lacks WebAssembly tail calls (Chromium 112+, Firefox 121+, Safari 18.2+).';

export function checkFeatures() {
  try {
    if (typeof BigInt !== 'function') {
      return { ok: false, message: 'This browser lacks BigInt.\n' + TAIL_CALL_ERROR };
    }
    const okCall = WebAssembly.validate(RETURN_CALL_MODULE);
    if (!okCall) return { ok: false, message: TAIL_CALL_ERROR };
    // validate() may only parse on an older engine; constructing the module
    // proves the engine compiled the tail call.
    try {
      new WebAssembly.Module(RETURN_CALL_MODULE);
    } catch (e) {
      return { ok: false, message: TAIL_CALL_ERROR };
    }
    const mod = new WebAssembly.Module(I64_IDENTITY_MODULE);
    const inst = new WebAssembly.Instance(mod);
    if (inst.exports.f(1234567890123n) !== 1234567890123n) {
      return { ok: false, message: 'This browser does not integrate BigInt with WebAssembly.\n' + TAIL_CALL_ERROR };
    }
    return { ok: true, message: '' };
  } catch (e) {
    return { ok: false, message: TAIL_CALL_ERROR + (e && e.message ? '\n' + e.message : '') };
  }
}
