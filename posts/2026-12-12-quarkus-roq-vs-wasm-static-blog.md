---
title: "Quarkus Roq vs client-side WebAssembly on GitHub Pages"
date: 2026-12-12
description: "A practical comparison between a build-time static site generator like Quarkus Roq and a zero-build blog rendered in WebAssembly."
author: dario9325
tags: webassembly, quarkus, github-pages
image: 2026-12-12-quarkus-roq-vs-wasm-static-blog.svg
image_alt: "Comparison between build-time Quarkus Roq and client-side WebAssembly on GitHub Pages"
---

When publishing a technical blog on **GitHub Pages**, there are two very different philosophies for turning Markdown files into web pages.

## 1. Build-time generation (e.g. Quarkus Roq)

With **Quarkus Roq**, parsing happens before deployment:

- You ship pure static HTML and CSS, ideal for **SEO** and social link previews.
- You get ready-made ecosystems of themes, plugins, tagging, and RSS feeds.
- It requires a build pipeline (e.g. Maven + GitHub Actions) on every publish.

## 2. Client-side parsing in WebAssembly (this project)

With this **zero-build** experiment:

- You `git push` a `.md` file and update `posts/index.json`: GitHub Pages serves it immediately with zero CI build.
- The parser runs in the browser inside a ~**3 KB** `.wasm` binary.
- It makes a great sandbox for studying linear memory, UTF-8 handling, HTML escaping, and JS ↔ Wasm interop.

---

### Which one should you pick?

They don't have to be mutually exclusive: you can use a build-time static site generator for your main blog and embed `.wasm` modules as **interactive demos** inside individual deep-dive articles!
