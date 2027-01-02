// Check the published payload, including the reference and the standalone book.
// The example check in check-book.sh only consumes the Handbook sources.
// Run: bun tools/check-book-site.mjs PREVIEWS_DIR
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { Script } from 'node:vm';

const read = path => readFileSync(path, 'utf8');
const asset = name => read('docs/build/site/' + name);
const previewDir = process.argv[2];
const standalone = read('docs/build/handbook.html');
const data = asset('book-data.js');
const prefix = 'window.Y_BOOK_DATA = ';
assert.ok(data.startsWith(prefix) && data.trimEnd().endsWith(';'));
const book = JSON.parse(data.trimEnd().slice(prefix.length, -1));
assert.ok(book.chapters.some(c => c.kind === 'reference'), 'missing reference');
assert.equal(book.engine, 'ycc-web.js');
new Script(asset('book.js'), { filename: 'book.js' });
for (const name of ['book.css', 'book.js', 'book-data.js', book.engine]) {
  const text = asset(name);
  assert.ok(text && standalone.includes(text.replaceAll('</script', '<\\/script')),
    `offline edition is missing ${name}`);
}
// Ignore markup inside JS strings (the reader builds its own sandbox).
const shell = standalone.replace(/(<script\b[^>]*>)[\s\S]*?<\/script>/gi, '$1');
assert.ok(!/<(?:link|script)\b[^>]* (?:href|src)=/i.test(shell), 'offline page loads external assets');

const anchors = new Map();
for (const c of book.chapters) {
  assert.ok(!anchors.has(c.id), `duplicate chapter ${c.id}`);
  const ids = Array.from(c.html.matchAll(/ id="([^"]+)"/g), m => m[1]);
  const unique = new Set(ids);
  assert.equal(unique.size, ids.length, `duplicate anchor in ${c.id}`);
  for (const h of c.headings) assert.ok(unique.has(h.id), `missing ${c.id}/${h.id}`);
  anchors.set(c.id, unique);
}
for (const c of book.chapters) {
  for (const [, target, id] of c.html.matchAll(/ data-chapter="([^"]+)"(?: data-anchor="([^"]+)")?/g)) {
    assert.ok(anchors.has(target) && (!id || anchors.get(target).has(id)),
      `broken link from ${c.id} to ${target}/${id}`);
  }
  const illustrated = book.examples.filter(e => e.chapter === c.id && ['ui', 'image'].includes(e.mode));
  const previews = c.html.matchAll(/<img class="example-preview" alt="[^"]+"[^>]+src="data:image\/png;base64,([^"]+)"/g);
  const images = Array.from(previews, m => m[1]);
  assert.equal(images.length, illustrated.length, 'preview count in ' + c.id);
  illustrated.forEach((e, i) => {
    const original = readFileSync(previewDir + '/' + e.id + '.png');
    assert.ok(original.equals(Buffer.from(images[i], 'base64')), 'preview for ' + e.id);
  });
}
for (const ex of book.examples) assert.ok(anchors.get(ex.chapter).has(ex.id), ex.id);

// Allow a source archive without .git and don't publish unlinked scratch files.
if (existsSync('.git')) {
  const paths = execFileSync('git', ['ls-files', '-z', '--', 'examples/*.y', 'docs/compiler/examples/*.y'],
    { encoding: 'utf8' });
  for (const file of paths.split('\0').filter(Boolean)) {
    assert.ok(file in book.projects, `link ${file} from the projects guide or compiler lab`);
  }
}
for (const [file, code] of Object.entries(book.projects)) {
  assert.ok(code === read(file), `wrong source for ${file}`);
}
console.log(`book-web: verified ${anchors.size} chapters, ${Object.keys(book.projects).length} project sources and offline assets`);
