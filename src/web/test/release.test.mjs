// The browser release asset, used the way a page uses it: load the script,
// start the compiler it carries, build every example, ask its language server.
//   node --disable-wasm-trap-handler src/web/test/release.test.mjs DIR/ycc-web.js
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { gunzipSync } from 'node:zlib';

const unpack = (text) => gunzipSync(Buffer.from(text, 'base64'));
let release = null;
vm.runInNewContext(readFileSync(process.argv[2], 'utf8'), { yccRelease: (r) => { release = r; } });
assert.ok(release, 'the script calls yccRelease');
assert.equal(release.format, 1);
assert.match(release.version, /^v\d+\.\d+\.\d+/);
const Yweb = (0, eval)(unpack(release.files['embed.js']).toString() + '\nYweb;');
assert.equal(Yweb.PROTOCOL, release.protocol);
const examples = JSON.parse(unpack(release.files['examples.json']).toString());

const { port1, port2 } = new MessageChannel();
const waiting = new Map();
const got = (key, value) => { waiting.get(key)?.(value); waiting.delete(key); };
const until = (key) => new Promise((ok) => waiting.set(key, ok));
let ids = 0;
port1.onmessage = ({ data: m }) => {
  if (m.type === 'ready' || m.type === 'failed') got('init', m);
  else if (m.type === 'done') got(m.id, m);
  else if (m.type === 'lsp-message') got(m.message.id ?? m.message.method, m.message);
};
Yweb.serveCompiler(port2);
const init = until('init');
port1.postMessage({ type: 'init', wasm: unpack(release.files['ycc.wasm']) });
assert.equal((await init).type, 'ready');

const versionId = ++ids;
const versionReply = until(versionId);
port1.postMessage({ type: 'run', id: versionId, args: ['--version'], files: {}, want: [] });
const version = await versionReply;
assert.equal(version.status, 0);
assert.equal(Buffer.from(version.stdout).toString().trim(), `ycc ${release.version}`);

let built = 0;
for (const x of examples) {
  const id = ++ids, done = until(id);
  port1.postMessage({ type: 'run', id, args: ['--target=web', '--emit=wasm', '-g', '-o', 'out.wasm', x.main], files: x.files, want: ['out.wasm'] });
  const r = await done;
  const text = (v) => (typeof v === 'string' ? v : Buffer.from(v ?? []).toString());
  assert.equal(r.status, 0, `${x.id}: ${text(r.stderr)}${text(r.stdout)}`);
  assert.ok(WebAssembly.validate(r.files['out.wasm']), `${x.id}: a valid module`);
  built++;
}

const ask = (method, params) => {
  const id = 'q' + ++ids, reply = until(id);
  port1.postMessage({ type: 'lsp-send', message: { jsonrpc: '2.0', id, method, params } });
  return reply;
};
const text = 'let xs = [1, 2];\nlet n: long = "x";\nxs.';
const doc = { uri: 'file:///src/main.y' };
port1.postMessage({ type: 'lsp', files: { 'main.y': text } });
assert.ok((await ask('initialize', { rootUri: 'file:///src', capabilities: {} })).result.capabilities.completionProvider);
const problems = until('textDocument/publishDiagnostics');
port1.postMessage({ type: 'lsp-send', message: { jsonrpc: '2.0', method: 'textDocument/didOpen', params: { textDocument: { ...doc, languageId: 'y', version: 1, text } } } });
assert.ok((await problems).params.diagnostics.length > 0, 'the language server reports errors');
const items = (await ask('textDocument/completion', { textDocument: doc, position: { line: 2, character: 3 } })).result.items;
assert.ok(items.some((i) => i.label === 'map'), 'completion lists the array methods');
port1.postMessage({ type: 'lsp-stop' });
console.log(`release asset ${release.version}: ${built} examples built, language server answers`);
process.exit(0);
