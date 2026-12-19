import { WasmMarkdownEngine } from './wasm-markdown.js';
import { buildPostMeta, findPostByPermalink, getPostHref } from './frontmatter.js';

const state = {
  engine: null,
  posts: [],
  textCache: new Map(),
  watSource: null,
  lastMetrics: null,
};

const $app = document.getElementById('app');
const $inspector = document.getElementById('wasm-inspector');
const $themeToggle = document.getElementById('theme-toggle');

// ---------------------------------------------------------------------------
// Light / Dark theme toggle
// ---------------------------------------------------------------------------
function initTheme() {
  const saved = localStorage.getItem('wasm-santasoft-theme');
  const preferred = window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
  applyTheme(saved || preferred);

  $themeToggle.addEventListener('click', () => {
    const current = document.documentElement.dataset.theme === 'light' ? 'dark' : 'light';
    applyTheme(current);
    localStorage.setItem('wasm-santasoft-theme', current);
  });
}

function applyTheme(theme) {
  document.documentElement.dataset.theme = theme;
  $themeToggle.textContent = theme === 'light' ? '🌙 Dark' : '☀️ Light';
  $themeToggle.setAttribute('aria-label', `Switch to ${theme === 'light' ? 'dark' : 'light'} theme`);
}

// ---------------------------------------------------------------------------
// HTML / Formatting helpers
// ---------------------------------------------------------------------------
function esc(text) {
  return String(text)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
}

function formatDate(isoDate) {
  try {
    return new Intl.DateTimeFormat('en-US', {
      day: '2-digit',
      month: 'long',
      year: 'numeric',
    }).format(new Date(`${isoDate}T00:00:00`));
  } catch {
    return isoDate;
  }
}

function formatHex(n) {
  return `0x${n.toString(16).padStart(5, '0')}`;
}

// ---------------------------------------------------------------------------
// WebAssembly Inspector Bar (live telemetry for study)
// ---------------------------------------------------------------------------
function renderInspector() {
  if (!state.engine) return;
  const s = state.engine.stats;
  const m = state.lastMetrics;

  const parseChunk = m
    ? `
      <span><strong>Last parse:</strong> ${m.parseMs.toFixed(3)} ms</span>
      <span><strong>I/O:</strong> ${m.inputBytes} B → ${m.outputBytes} B</span>
      <span><strong>Words (Wasm):</strong> ${m.words}</span>
    `
    : `<span><strong>Status:</strong> ready (${state.posts.length} posts loaded)</span>`;

  $inspector.innerHTML = `
    <div class="inspector-inner">
      <span class="wasm-pill">WASM</span>
      <span><strong>Binary:</strong> ${(s.wasmBytes / 1024).toFixed(2)} KB (${s.wasmBytes} B)</span>
      <span><strong>Init:</strong> ${s.loadMs.toFixed(2)} ms</span>
      <span><strong>Memory:</strong> ${formatHex(s.inputPtr)} → ${formatHex(s.outputPtr)} (${s.memoryBytes / 1024} KiB)</span>
      ${parseChunk}
    </div>
  `;
}

// ---------------------------------------------------------------------------
// Text fetching & cover-image existence check
// ---------------------------------------------------------------------------
async function fetchText(path) {
  if (state.textCache.has(path)) {
    return state.textCache.get(path);
  }
  const res = await fetch(path);
  if (!res.ok) {
    throw new Error(`File not found: ${path} (HTTP ${res.status})`);
  }
  const text = await res.text();
  state.textCache.set(path, text);
  return text;
}

async function checkFileExists(url) {
  try {
    const res = await fetch(url, { method: 'HEAD' });
    return res.ok;
  } catch {
    return false;
  }
}

async function loadPostEntry(entry) {
  const file = typeof entry === 'string' ? entry : entry.file;
  const fallback = typeof entry === 'string' ? {} : entry;

  const raw = await fetchText(`./posts/${file}`);
  const post = buildPostMeta(file, raw, fallback);

  // Publish the cover image only if declared in frontmatter AND present next to the .md file
  if (post.imageCandidate) {
    const exists = await checkFileExists(post.imageCandidate.url);
    if (exists) {
      post.imageUrl = post.imageCandidate.url;
    }
  }

  return post;
}

// ---------------------------------------------------------------------------
// Application views
// ---------------------------------------------------------------------------
function renderHome(filterTag = null) {
  const allTags = [...new Set(state.posts.flatMap((p) => p.tags || []))].sort();
  const visiblePosts = filterTag
    ? state.posts.filter((p) => (p.tags || []).includes(filterTag))
    : state.posts;

  const tagBar = allTags.length
    ? `
      <div class="tag-filter" aria-label="Filter by tag">
        <a class="tag ${!filterTag ? 'active' : ''}" href="#/">All (${state.posts.length})</a>
        ${allTags
          .map(
            (tag) =>
              `<a class="tag ${filterTag === tag ? 'active' : ''}" href="#/tag/${encodeURIComponent(tag)}">#${esc(tag)}</a>`
          )
          .join('')}
      </div>
    `
    : '';

  const cards = visiblePosts.length
    ? visiblePosts
        .map((post) => {
          const postHref = getPostHref(post);
          const coverHtml = post.imageUrl
            ? `
              <a class="post-card-cover" href="${postHref}" aria-label="${esc(post.title)}">
                <img src="${esc(post.imageUrl)}" alt="${esc(post.imageAlt)}" loading="lazy">
              </a>
            `
            : '';

          return `
            <article class="post-card ${post.imageUrl ? 'has-cover' : ''}">
              ${coverHtml}
              <div class="post-card-body">
                <div class="post-meta">
                  <time datetime="${esc(post.date)}">${esc(formatDate(post.date))}</time>
                  ${post.author ? `<span>· ${esc(post.author)}</span>` : ''}
                </div>
                <h2><a href="${postHref}">${esc(post.title)}</a></h2>
                ${post.description ? `<p class="post-summary">${esc(post.description)}</p>` : ''}
                <div class="post-tags">
                  ${(post.tags || [])
                    .map((t) => `<a class="tag" href="#/tag/${encodeURIComponent(t)}">#${esc(t)}</a>`)
                    .join('')}
                </div>
              </div>
            </article>
          `;
        })
        .join('')
    : `<p class="empty-state">No posts found for this tag.</p>`;

  $app.innerHTML = `
    <section class="hero">
      <h1>Software development notes, rendered in WebAssembly.</h1>
      <p>
        A <strong>zero-build</strong> static blog for GitHub Pages: raw <code>.md</code> files are fetched
        by the browser and converted to HTML on the fly by a parser written in <strong>WAT</strong>
        (<code>wasm/markdown.wasm</code>, ${(state.engine.stats.wasmBytes / 1024).toFixed(2)} KB).
      </p>
      <p>
        Explore the source code and try the WebAssembly setup on GitHub:
        <a href="https://github.com/dario9325/dario9325.github.io/tree/docs-wasm" target="_blank" rel="noopener noreferrer">dario9325.github.io (docs-wasm)</a>.
      </p>
    </section>
    ${tagBar}
    <section class="post-list">
      ${cards}
    </section>
  `;

  document.title = filterTag ? `#${filterTag} · wasm-santasoft` : 'wasm-santasoft · WebAssembly Blog';
  updateNavActive('home');
}

function renderPost(postOrSlug) {
  const post =
    typeof postOrSlug === 'string'
      ? state.posts.find((p) => p.slug === postOrSlug) ||
        findPostByPermalink(state.posts, postOrSlug)
      : postOrSlug;
  if (!post) {
    renderNotFound(`Post "${postOrSlug}" not found.`);
    return;
  }

  const { html, metrics } = state.engine.render(post.body);
  state.lastMetrics = metrics;
  renderInspector();

  const headerCoverHtml = post.imageUrl
    ? `
      <figure class="article-cover">
        <img src="${esc(post.imageUrl)}" alt="${esc(post.imageAlt)}">
      </figure>
    `
    : '';

  $app.innerHTML = `
    <article class="article-view">
      <a class="back-link" href="#/">← All posts</a>
      <header class="article-header">
        <div class="post-meta">
          <time datetime="${esc(post.date)}">${esc(formatDate(post.date))}</time>
          ${post.author ? `<span>· ${esc(post.author)}</span>` : ''}
          <span>· ~${metrics.readingMinutes} min read (${metrics.words} words)</span>
          <span>· parsed in <code>${metrics.parseMs.toFixed(3)} ms</code> by Wasm</span>
        </div>
        <h1>${esc(post.title)}</h1>
        <div class="post-tags">
          ${(post.tags || [])
            .map((t) => `<a class="tag" href="#/tag/${encodeURIComponent(t)}">#${esc(t)}</a>`)
            .join('')}
        </div>
        ${headerCoverHtml}
      </header>
      <div class="prose">
        ${html}
      </div>
      <footer class="article-footer">
        <details>
          <summary>Show Markdown source (<code>posts/${esc(post.file)}</code>)</summary>
          <pre><code>${esc(post.raw)}</code></pre>
        </details>
      </footer>
    </article>
  `;

  document.title = `${post.title} · wasm-santasoft`;
  updateNavActive('home');
}

async function renderPlayground() {
  const sampleMd = `# WebAssembly Playground

Type **Markdown** on the left: every keystroke copies UTF-8 bytes into the *linear memory* of \`markdown.wasm\`, calls \`parse(len)\`, and decodes the generated HTML.

## Features supported by the WAT parser

- Headings from \`#\` to \`######\`
- **Bold**, *italic*, \`inline code\`, and [safe links](https://webassembly.org)
- Ordered and unordered lists
- Fenced code blocks with automatic HTML escaping

\`\`\`wat
(func (export "get_input_ptr") (result i32)
  global.get $INPUT_PTR
)
\`\`\`

> Try typing \`<script>alert(1)</script>\`: the Wasm parser escapes all unsafe HTML characters automatically.
`;

  $app.innerHTML = `
    <section class="playground-section">
      <div class="playground-header">
        <div>
          <h1>Wasm Markdown Playground</h1>
          <p>Experiment live with <code>wasm/markdown.wasm</code> and watch the telemetry bar at the top.</p>
        </div>
        <div class="playground-tabs">
          <button type="button" class="tab-btn active" data-mode="preview">HTML Preview</button>
          <button type="button" class="tab-btn" data-mode="html">Raw HTML</button>
          <button type="button" class="tab-btn" data-mode="wat">WAT Source</button>
        </div>
      </div>

      <div class="playground-grid">
        <div class="pane">
          <label for="md-input" class="pane-label">Markdown Input (UTF-8 → Wasm memory @ ${formatHex(state.engine.stats.inputPtr)})</label>
          <textarea id="md-input" spellcheck="false"></textarea>
        </div>
        <div class="pane">
          <div id="output-label" class="pane-label">Rendered Output (Wasm memory @ ${formatHex(state.engine.stats.outputPtr)})</div>
          <div id="pg-preview" class="prose playground-output"></div>
          <pre id="pg-raw" class="playground-code hidden"><code></code></pre>
        </div>
      </div>
    </section>
  `;

  const $input = document.getElementById('md-input');
  const $preview = document.getElementById('pg-preview');
  const $raw = document.getElementById('pg-raw');
  const $rawCode = $raw.querySelector('code');
  const $outputLabel = document.getElementById('output-label');
  const $tabs = document.querySelectorAll('.tab-btn');

  let mode = 'preview';
  $input.value = sampleMd;

  const updateOutput = async () => {
    if (mode === 'wat') {
      $preview.classList.add('hidden');
      $raw.classList.remove('hidden');
      $outputLabel.textContent = 'WebAssembly Text Format Source (wasm/markdown.wat)';
      if (!state.watSource) {
        try {
          state.watSource = await fetchText('./wasm/markdown.wat');
        } catch (err) {
          state.watSource = `;; Failed to load wasm/markdown.wat: ${err.message}`;
        }
      }
      $rawCode.textContent = state.watSource;
      return;
    }

    const { html, metrics } = state.engine.render($input.value);
    state.lastMetrics = metrics;
    renderInspector();

    if (mode === 'preview') {
      $raw.classList.add('hidden');
      $preview.classList.remove('hidden');
      $preview.innerHTML = html;
      $outputLabel.textContent = `HTML Preview (${metrics.parseMs.toFixed(3)} ms · ${metrics.outputBytes} bytes)`;
    } else {
      $preview.classList.add('hidden');
      $raw.classList.remove('hidden');
      $rawCode.textContent = html;
      $outputLabel.textContent = `Raw HTML generated by Wasm (${metrics.outputBytes} bytes)`;
    }
  };

  $input.addEventListener('input', updateOutput);
  $tabs.forEach((btn) => {
    btn.addEventListener('click', () => {
      mode = btn.dataset.mode;
      $tabs.forEach((b) => b.classList.toggle('active', b === btn));
      updateOutput();
    });
  });

  await updateOutput();
  document.title = 'Playground · wasm-santasoft';
  updateNavActive('playground');
}

async function renderAbout() {
  try {
    const md = await fetchText('./posts/about.md');
    const { html, metrics } = state.engine.render(md);
    state.lastMetrics = metrics;
    renderInspector();

    $app.innerHTML = `
      <article class="article-view">
        <div class="prose">${html}</div>
      </article>
    `;
  } catch (err) {
    renderNotFound(err.message);
  }
  document.title = 'About · wasm-santasoft';
  updateNavActive('about');
}

function renderNotFound(message) {
  $app.innerHTML = `
    <section class="not-found">
      <h1>404</h1>
      <p>${esc(message)}</p>
      <a class="back-link" href="#/">← Back to home</a>
    </section>
  `;
}

function updateNavActive(name) {
  document.querySelectorAll('.site-nav a[data-nav]').forEach((a) => {
    a.classList.toggle('active', a.dataset.nav === name);
  });
}

// ---------------------------------------------------------------------------
// Hash-based router (#/) + Roq-compatible `link` permalink resolution
// ---------------------------------------------------------------------------
function decodeRoutePath(rawPath) {
  return rawPath
    .split('/')
    .map((seg) => {
      try {
        return decodeURIComponent(seg);
      } catch {
        return seg;
      }
    })
    .join('/');
}

async function route() {
  const hash = window.location.hash || '#/';
  const cleanHash = hash.endsWith('/') && hash.length > 2 ? hash.slice(0, -1) : hash;

  if (hash === '#' || hash === '#/' || hash === '') {
    renderHome();
  } else if (cleanHash === '#/playground') {
    await renderPlayground();
  } else if (cleanHash === '#/about') {
    await renderAbout();
  } else if (hash.startsWith('#/tag/')) {
    const tag = decodeURIComponent(hash.slice('#/tag/'.length).replace(/\/+$/, ''));
    renderHome(tag);
  } else if (hash.startsWith('#/post/')) {
    const slug = decodeURIComponent(hash.slice('#/post/'.length).replace(/\/+$/, ''));
    renderPost(slug);
  } else if (hash.startsWith('#/')) {
    // Match custom frontmatter `link` permalinks (e.g. #/oracle-jdk17-alternatives/)
    const candidatePath = decodeRoutePath(hash.slice(1));
    const post = findPostByPermalink(state.posts, candidatePath);
    if (post) {
      renderPost(post);
    } else {
      renderNotFound(`Unknown route "${hash}".`);
    }
  } else {
    renderNotFound(`Unknown route "${hash}".`);
  }

  window.scrollTo({ top: 0, behavior: 'instant' });
}

// ---------------------------------------------------------------------------
// Bootstrap
// ---------------------------------------------------------------------------
async function init() {
  initTheme();
  try {
    const [engine, postsRes] = await Promise.all([
      WasmMarkdownEngine.load('./wasm/markdown.wasm'),
      fetch('./posts/index.json'),
    ]);

    if (!postsRes.ok) {
      throw new Error(`Unable to read posts/index.json (HTTP ${postsRes.status})`);
    }

    state.engine = engine;
    const data = await postsRes.json();
    const entries = data.posts || [];

    // Fetch all .md files in parallel, parse frontmatter, and verify cover images
    const loaded = await Promise.all(entries.map((entry) => loadPostEntry(entry)));
    state.posts = loaded.sort((a, b) => b.date.localeCompare(a.date));

    renderInspector();
    window.addEventListener('hashchange', route);
    await route();
  } catch (err) {
    $app.innerHTML = `
      <section class="error-box">
        <h1>WebAssembly Initialization Error</h1>
        <p>${esc(err.message)}</p>
        <p>
          <strong>Tip:</strong> serve the site over a local HTTP server (e.g.
          <code>python3 -m http.server 8000</code>) instead of opening it via <code>file://</code>,
          as <code>fetch()</code> and <code>WebAssembly</code> require an HTTP/HTTPS origin.
        </p>
      </section>
    `;
  }
}

init();
