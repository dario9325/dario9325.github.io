# wasm-santasoft

A **zero-build** static blog for GitHub Pages with a Markdown → HTML parser written in **pure WebAssembly (WAT)** for learning purposes.

## Project structure

```text
wasm-santasoft/
├── index.html              # Blog entry point
├── 404.html                # GitHub Pages redirect bridge for Roq `link:` permalinks
├── .nojekyll               # Disables Jekyll on GitHub Pages
├── assets/
│   └── favicon.svg
├── css/
│   └── style.css           # Dark/light theme and prose typography
├── js/
│   ├── wasm-markdown.js    # JavaScript <-> WebAssembly.Memory bridge
│   ├── frontmatter.js      # YAML frontmatter parser & same-name cover image resolver
│   └── app.js              # Hash router, post view, Wasm inspector, and playground
├── wasm/
│   ├── markdown.wat        # WebAssembly Text Format source
│   └── markdown.wasm       # Compiled WebAssembly binary (~3.2 KB)
├── posts/
│   ├── index.json          # List of published .md filenames
│   ├── about.md
│   ├── *.md                # Markdown articles (with YAML frontmatter)
│   └── *.{svg,png,jpg,...} # Optional cover images sharing the same basename as their .md
└── tests/
    ├── test-wasm.mjs       # Automated unit tests for markdown.wasm
    └── test-frontmatter.mjs# Frontmatter, cover image, and full-post rendering tests
```

## Running locally

`fetch()` and `WebAssembly` require HTTP/HTTPS (they do not work over `file://`). Start a local static server from the project root:

```bash
python3 -m http.server 8000
```

Then open [http://localhost:8000](http://localhost:8000).

## Studying and modifying WebAssembly

The parser source lives in `wasm/markdown.wat`. After editing it, recompile, validate, and test with WABT and Node.js:

```bash
# 1. Compile WAT -> WASM
wat2wasm wasm/markdown.wat -o wasm/markdown.wasm

# 2. Validate binary against the WebAssembly spec
wasm-validate wasm/markdown.wasm

# 3. Run automated test suites
node tests/test-wasm.mjs
node tests/test-frontmatter.mjs
```

Other handy commands for studying Wasm:

```bash
# Inspect binary sections and exports
wasm-objdump -x wasm/markdown.wasm

# Disassemble binary back into WAT
wasm2wat wasm/markdown.wasm | head -n 60
```

## Publishing a new post (and cover image)

1. Create a Markdown file in `posts/`, for example `posts/2026-12-20-my-article.md`, with YAML frontmatter:

   ```yaml
   ---
   title: "My Article Title"
   date: 2026-12-20
   description: "Short summary displayed on the home preview card"
   author: dario9325
   tags: webassembly, java
   link: /my-article/
   image: 2026-12-20-my-article.png
   image_alt: "Accessible image description (optional)"
   ---
   ```

   **Custom permalink (`link`, Roq-compatible)**:
   - Optional: when set (e.g. `link: /oracle-jdk17-alternatives/`), the post uses `#/oracle-jdk17-alternatives/` as its canonical route instead of `#/post/<slug>` (both routes remain valid).
   - On GitHub Pages, `404.html` catches direct visits to legacy Roq URLs like `https://<domain>/oracle-jdk17-alternatives/` and seamlessly redirects them to `#/oracle-jdk17-alternatives/`. If you deploy under a GitHub Pages project subpath (`https://<user>.github.io/<repo>/`), set `BASE_SEGMENTS = 1` in `404.html`.

   **Cover image convention**:
   - The cover image is **optional**: place it next to the `.md` file using the **same basename** (e.g. `2026-12-20-my-article.png`, `.svg`, `.jpg`, `.webp`, `.avif`) and declare it in the `image` field (either the full filename `2026-12-20-my-article.png` or the shorthand `.png`).
   - The site checks whether the image file exists (`HEAD`): it is rendered in both the home preview card and the post header **only when declared in frontmatter and present on disk**.

2. Add the `.md` filename to the `posts` array in `posts/index.json`.
3. Commit and `git push`.

## Deploying to GitHub Pages (zero-build)

1. Push this repository to GitHub.
2. Go to **Settings → Pages**.
3. Under **Build and deployment**, select **Deploy from a branch** → branch `main` → folder `/ (root)`.
4. Save — no GitHub Actions workflow needed. Thanks to `.nojekyll`, relative asset paths, and hash routing (`#/post/...`), the site works both at a root domain and at a subpath (`https://<user>.github.io/wasm-santasoft/`).
