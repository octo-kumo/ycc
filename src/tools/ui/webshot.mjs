// src/tools/ui/webshot.mjs SITE_DIR[?query] STEP...: run a web build in headless Chromium.
// Run: bun src/tools/ui/webshot.mjs SITE_DIR[?query] STEP...
// Steps: wait:MS  shot:FILE  move:X,Y  click:X,Y  wheel:X,Y,DY  type:TEXT  key:NAME  eval:JS
//        size:W,H,SCALE  touch:X,Y,DY
// CHROME names the browser; by default the newest one Playwright has downloaded.
import http from 'node:http';
import { spawn } from 'node:child_process';
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync, existsSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join, normalize } from 'node:path';

const [target, ...steps] = process.argv.slice(2);
const [dir, query = ''] = target.split('?');
const cache = join(homedir(), '.cache/ms-playwright');
const chrome = process.env.CHROME || readdirSync(cache).filter((n) => n.startsWith('chromium_headless_shell-')).sort().reverse()
  .map((n) => join(cache, n, 'chrome-headless-shell-linux64/chrome-headless-shell')).find(existsSync);
const TYPES = { html: 'text/html', js: 'text/javascript', wasm: 'application/wasm', css: 'text/css' };
const server = http.createServer((q, r) => {
  const path = normalize(new URL(q.url, 'http://x').pathname).replace(/^\/+/, '') || 'index.html';
  const file = join(dir, path);
  if (path.startsWith('..') || !existsSync(file)) { r.writeHead(404).end(); return; }
  r.writeHead(200, { 'content-type': TYPES[path.split('.').pop()] || 'application/octet-stream' }).end(readFileSync(file));
});
await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
const profile = mkdtempSync(join(tmpdir(), 'webshot.'));
const child = spawn(chrome, ['--headless', '--no-sandbox', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--use-angle=swiftshader',
  '--enable-unsafe-swiftshader', '--window-size=1180,760', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
let code = 0;
const limit = setTimeout(() => { console.error('webshot: time is up'); done(1); }, 50000);
function done(c) { clearTimeout(limit); child.kill(); server.close(); setTimeout(() => { rmSync(profile, { recursive: true, force: true }); process.exit(c); }, 200); }
const url = await new Promise((ok) => { let s = ''; child.stderr.on('data', (d) => { s += d; const m = /ws:\/\/\S+/.exec(s); if (m) ok(m[0]); }); });
const base = 'http://' + new URL(url).host;
const page = (await (await fetch(base + '/json')).json()).find((t) => t.type === 'page');
const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((ok) => ws.addEventListener('open', ok));
let id = 0;
const calls = new Map();
ws.addEventListener('message', (e) => {
  const m = JSON.parse(e.data);
  if (m.id) { calls.get(m.id)(m.result || m.error); calls.delete(m.id); }
  else if (m.method === 'Runtime.consoleAPICalled') console.log('console:', m.params.args.map((a) => a.value ?? a.description).join(' '));
  else if (m.method === 'Runtime.exceptionThrown') { console.log('exception:', m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text); code = 1; }
});
const cdp = (method, params = {}) => new Promise((ok) => { calls.set(++id, ok); ws.send(JSON.stringify({ id, method, params })); });
const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));
const mouse = (type, x, y, more = {}) => cdp('Input.dispatchMouseEvent', { type, x, y, ...more });
const KEYS = { Enter: 13, Tab: 9, Backspace: 8, Escape: 27, ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Home: 36, End: 35, Delete: 46 };
await cdp('Runtime.enable');
await cdp('Page.enable');
await cdp('Emulation.setDeviceMetricsOverride', { width: 1180, height: 760, deviceScaleFactor: 1, mobile: false });
await cdp('Page.navigate', { url: `http://127.0.0.1:${server.address().port}/?${query}` });
await sleep(1200);
for (const step of steps) {
  const [op, ...rest] = step.split(':');
  const arg = rest.join(':');
  const n = arg.split(',').map(Number);
  if (op === 'wait') await sleep(n[0]);
  else if (op === 'shot') writeFileSync(arg, Buffer.from((await cdp('Page.captureScreenshot', { format: 'png' })).data, 'base64'));
  else if (op === 'move') await mouse('mouseMoved', n[0], n[1]);
  else if (op === 'click') {
    await mouse('mouseMoved', n[0], n[1]);
    await mouse('mousePressed', n[0], n[1], { button: 'left', clickCount: 1 });
    await mouse('mouseReleased', n[0], n[1], { button: 'left', clickCount: 1 });
  } else if (op === 'wheel') await mouse('mouseWheel', n[0], n[1], { deltaX: 0, deltaY: n[2] });
  else if (op === 'type') for (const ch of arg) await cdp('Input.dispatchKeyEvent', { type: 'keyDown', text: ch, key: ch, unmodifiedText: ch }).then(() => cdp('Input.dispatchKeyEvent', { type: 'keyUp', key: ch }));
  else if (op === 'key') {
    const parts = arg.split('+');
    const key = parts.pop();
    const modifiers = parts.includes('ctrl') ? 2 : 0;
    const code = KEYS[key] ? key : 'Key' + key.toUpperCase();
    const vk = KEYS[key] || key.toUpperCase().charCodeAt(0);
    await cdp('Input.dispatchKeyEvent', { type: 'rawKeyDown', key, code, windowsVirtualKeyCode: vk, modifiers, commands: key === 'v' && modifiers ? ['paste'] : [] });
    await cdp('Input.dispatchKeyEvent', { type: 'keyUp', key, code, windowsVirtualKeyCode: vk, modifiers });
  } else if (op === 'size') await cdp('Emulation.setDeviceMetricsOverride', { width: n[0], height: n[1], deviceScaleFactor: n[2] || 1, mobile: false });
  else if (op === 'touch') {
    await cdp('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: n[0], y: n[1] }] });
    for (let i = 1; i <= 8 && n[2]; i++) { await cdp('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: n[0], y: n[1] + n[2] * i / 8 }] }); await sleep(16); }
    await cdp('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  } else if (op === 'eval') console.log('eval:', JSON.stringify((await cdp('Runtime.evaluate', { expression: arg, returnByValue: true, awaitPromise: true })).result?.value));
  await sleep(120);
}
done(code);
