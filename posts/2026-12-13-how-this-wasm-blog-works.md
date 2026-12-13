---
title: "How this blog works: a Markdown parser in 3 KB of WebAssembly"
date: 2026-12-13
description: "A tour through WebAssembly linear memory: how this zero-build site converts .md files into HTML directly in the browser."
author: dario9325
tags: webassembly, wat, markdown
image: 2026-12-13-how-this-wasm-blog-works.svg
image_alt: "Diagram of the Markdown-to-HTML flow through WebAssembly linear memory"
---

What you are reading right now **is not a pre-generated HTML file**. Your browser fetched the raw `posts/2026-12-13-how-this-wasm-blog-works.md` file, copied its bytes into the *linear memory* of `wasm/markdown.wasm`, and called the exported `parse(len)` function.

## The linear memory layout

Core WebAssembly only knows numeric types (`i32`, `i64`, `f32`, `f64`): there are no native strings in the base ABI. To pass text between JavaScript and Wasm, both sides share a memory buffer (`WebAssembly.Memory`) laid out as follows:

1. `0x00000 .. 0x00FFF` (4 KiB): static constants holding HTML tags (`<p>`, `<strong>`, `&lt;`, etc.).
2. `0x01000 .. 0x40FFF` (256 KiB): **input** buffer where JavaScript copies UTF-8 encoded Markdown.
3. `0x41000 .. 0xFFFFF` (764 KiB): **output** buffer where the Wasm module writes the resulting HTML.

```js
const encoded = new TextEncoder().encode(markdown);
new Uint8Array(memory.buffer).set(encoded, inputPtr);

const outLen = parse(encoded.length);
const html = new TextDecoder().decode(
  new Uint8Array(memory.buffer, outputPtr, outLen)
);
```

## A peek at the WAT source

The module is written directly in **WAT (WebAssembly Text Format)** and compiled with `wat2wasm`. For example, the exported pointer getter and the `count_words` function work directly over raw memory addresses:

```wat
(func (export "get_input_ptr") (result i32)
  global.get $INPUT_PTR
)
```

> Check out the **WASM** telemetry bar at the top of the page: it displays the binary size, parse duration in milliseconds, and memory addresses in real time.

## Try the Playground

Want to edit Markdown live or read the entire `wasm/markdown.wat` source right in your browser? Open the [Wasm Playground](#/playground) or expand the *Show Markdown source* drawer below.
