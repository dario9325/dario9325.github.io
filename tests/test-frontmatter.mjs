import assert from 'node:assert/strict';
import { access, readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import {
  buildPostMeta,
  findPostByPermalink,
  getPostHref,
  normalizePermalink,
  parseFrontmatter,
  resolvePostImage,
} from '../js/frontmatter.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');

// 1. Same-name cover image rule: full matching filename
{
  const res = resolvePostImage('2026-02-01-obs.md', '2026-02-01-obs.svg');
  assert.deepEqual(res, { filename: '2026-02-01-obs.svg', url: './posts/2026-02-01-obs.svg' });
}

// 2. Same-name cover image rule: shorthand ".png" and "webp"
{
  assert.deepEqual(resolvePostImage('2026-02-01-obs.md', '.png'), {
    filename: '2026-02-01-obs.png',
    url: './posts/2026-02-01-obs.png',
  });
  assert.deepEqual(resolvePostImage('2026-02-01-obs.md', 'webp'), {
    filename: '2026-02-01-obs.webp',
    url: './posts/2026-02-01-obs.webp',
  });
}

// 3. Reject mismatched basenames, path traversal, and non-image extensions
{
  assert.equal(resolvePostImage('2026-02-01-obs.md', 'other-name.png'), null);
  assert.equal(resolvePostImage('2026-02-01-obs.md', '../2026-02-01-obs.png'), null);
  assert.equal(resolvePostImage('2026-02-01-obs.md', '2026-02-01-obs.exe'), null);
  assert.equal(resolvePostImage('2026-02-01-obs.md', ''), null);
}

// 4. Full frontmatter parsing
{
  const { meta, body } = parseFrontmatter(
    '---\ntitle: "Test"\ndate: 2026-12-13\ntags: wasm, java\n---\n\nBody text.'
  );
  assert.equal(meta.title, 'Test');
  assert.equal(meta.date, '2026-12-13');
  assert.deepEqual(meta.tags, ['wasm', 'java']);
  assert.equal(body.trim(), 'Body text.');
}

// 4b. Roq-compatible `link` permalink normalization and lookup
{
  assert.equal(normalizePermalink('/oracle-jdk17-alternatives/'), '/oracle-jdk17-alternatives/');
  assert.equal(normalizePermalink('/oracle-jdk17-alternatives'), '/oracle-jdk17-alternatives/');
  assert.equal(normalizePermalink('oracle-jdk17-alternatives'), '/oracle-jdk17-alternatives/');
  assert.equal(normalizePermalink('/blog/2026/custom-post/'), '/blog/2026/custom-post/');
  assert.equal(normalizePermalink('https://evil.example/foo'), null);
  assert.equal(normalizePermalink('../escape'), null);
  assert.equal(normalizePermalink('/'), null);
  assert.equal(normalizePermalink(''), null);

  const samplePosts = [
    { slug: '2021-09-14-oracle-jdk17-alternatives', link: '/oracle-jdk17-alternatives/' },
    { slug: '2026-12-13-how-this-wasm-blog-works', link: null },
  ];
  assert.equal(getPostHref(samplePosts[0]), '#/oracle-jdk17-alternatives/');
  assert.equal(getPostHref(samplePosts[1]), '#/post/2026-12-13-how-this-wasm-blog-works');
  assert.equal(findPostByPermalink(samplePosts, '/oracle-jdk17-alternatives/'), samplePosts[0]);
  assert.equal(findPostByPermalink(samplePosts, '/oracle-jdk17-alternatives'), samplePosts[0]);
  assert.equal(findPostByPermalink(samplePosts, '/ORACLE-JDK17-ALTERNATIVES/'), samplePosts[0]);
  assert.equal(findPostByPermalink(samplePosts, '/missing/'), null);
}

// 5. Real verification across all posts in posts/index.json + markdown.wasm rendering
const wasmBytes = await readFile(path.join(rootDir, 'wasm/markdown.wasm'));
const { instance } = await WebAssembly.instantiate(wasmBytes);
const { memory, get_input_ptr, get_output_ptr, parse, count_words } = instance.exports;
const enc = new TextEncoder();
const dec = new TextDecoder('utf-8');

const idx = JSON.parse(await readFile(path.join(rootDir, 'posts/index.json'), 'utf8'));
assert.equal(idx.posts.length, 5, 'Expected 5 posts in posts/index.json');

for (const file of idx.posts) {
  const raw = await readFile(path.join(rootDir, 'posts', file), 'utf8');
  const post = buildPostMeta(file, raw);

  assert.ok(post.title.length > 0, `Missing title in ${file}`);
  assert.match(post.date, /^\d{4}-\d{2}-\d{2}$/, `Invalid date in ${file}`);
  assert.ok(post.tags.length > 0, `Missing tags in ${file}`);

  let imagePresent = false;
  if (post.imageCandidate) {
    try {
      await access(path.join(rootDir, 'posts', post.imageCandidate.filename));
      imagePresent = true;
    } catch {
      imagePresent = false;
    }
  }

  const encoded = enc.encode(post.body);
  new Uint8Array(memory.buffer).set(encoded, get_input_ptr());
  const outLen = parse(encoded.length);
  const words = count_words(encoded.length);
  const html = dec.decode(new Uint8Array(memory.buffer, get_output_ptr(), outLen));

  assert.ok(outLen > 0, `Empty HTML output for ${file}`);
  assert.ok(!html.includes('link: /'), `Frontmatter leaked in ${file}`);
  console.log(
    `OK ${file} | ${post.date} | href: ${getPostHref(post)} | ${words} words | image: ${
      post.imageCandidate
        ? `${post.imageCandidate.filename} (${imagePresent ? 'present' : 'missing'})`
        : 'none'
    }`
  );
}

console.log('All frontmatter, cover image, and 5-post rendering tests passed!');
