import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const wasmPath = path.resolve(__dirname, '../wasm/markdown.wasm');

const wasmBytes = await readFile(wasmPath);
const { instance } = await WebAssembly.instantiate(wasmBytes);
const { memory, get_input_ptr, get_input_cap, get_output_ptr, parse, count_words } = instance.exports;

const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8');

function render(markdown) {
  const encoded = encoder.encode(markdown);
  const inputPtr = get_input_ptr();
  const inputCap = get_input_cap();
  assert.ok(encoded.length <= inputCap, 'Input exceeds Wasm buffer capacity');

  const memBytes = new Uint8Array(memory.buffer);
  memBytes.set(encoded, inputPtr);

  const outLen = parse(encoded.length);
  const outPtr = get_output_ptr();
  const words = count_words(encoded.length);
  const html = decoder.decode(new Uint8Array(memory.buffer, outPtr, outLen));
  return { html, words, outLen };
}

// 1. Headings + inline formatting
{
  const { html } = render('# Heading **Wasm**\n\nParagraph with *italic*, **bold**, and `code`.\n');
  assert.equal(
    html,
    '<h1>Heading <strong>Wasm</strong></h1>\n<p>Paragraph with <em>italic</em>, <strong>bold</strong>, and <code>code</code>.</p>\n'
  );
}

// 2. Multi-byte UTF-8 characters & emojis
{
  const { html, words } = render('Café naïve résumé — powered by WebAssembly! 🚀');
  assert.equal(html, '<p>Café naïve résumé — powered by WebAssembly! 🚀</p>\n');
  assert.equal(words, 8);
}

// 3. Fenced code blocks & XSS escaping
{
  const md = [
    '```html',
    '<script>alert("xss & test")</script>',
    '```',
  ].join('\n');
  const { html } = render(md);
  assert.equal(
    html,
    '<pre><code class="language-html">&lt;script&gt;alert(&quot;xss &amp; test&quot;)&lt;/script&gt;\n</code></pre>\n'
  );
}

// 4. Unordered & ordered lists
{
  const md = [
    '- One',
    '- Two with `code`',
    '',
    '1. First',
    '2. Second',
  ].join('\n');
  const { html } = render(md);
  assert.equal(
    html,
    '<ul>\n<li>One</li>\n<li>Two with <code>code</code></li>\n</ul>\n<ol>\n<li>First</li>\n<li>Second</li>\n</ol>\n'
  );
}

// 5. Blockquotes & HR
{
  const md = [
    '> First line',
    '> Second line',
    '',
    '---',
  ].join('\n');
  const { html } = render(md);
  assert.equal(
    html,
    '<blockquote><p>First line<br>Second line</p></blockquote>\n<hr>\n'
  );
}

// 6. Links, images & javascript: XSS protection
{
  const md = [
    'Visit [WebAssembly](https://webassembly.org) and ![Logo](./logo.svg).',
    'Unsafe link: [click](javascript:alert(1)).',
  ].join('\n');
  const { html } = render(md);
  assert.ok(html.includes('<a href="https://webassembly.org">WebAssembly</a>'));
  assert.ok(html.includes('<img src="./logo.svg" alt="Logo" loading="lazy">'));
  assert.ok(!html.includes('href="javascript:'));
}

// 7. YAML frontmatter skipping (Roq compatibility)
{
  const md = [
    '---',
    'title: "Sample post"',
    'date: 2026-12-13',
    '---',
    '',
    '## Actual content',
    'Post body.',
  ].join('\n');
  const { html } = render(md);
  assert.equal(html, '<h2>Actual content</h2>\n<p>Post body.</p>\n');
}

// 8. Backslash escapes & CRLF line endings
{
  const md = 'Not \\*italic\\* and \\`not code\\`\r\nSecond line.\r\n';
  const { html } = render(md);
  assert.equal(html, '<p>Not *italic* and `not code` Second line.</p>\n');
}

console.log(`All 8 markdown.wasm test groups (${wasmBytes.length} bytes) passed!`);
