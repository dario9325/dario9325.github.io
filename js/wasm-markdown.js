/**
 * JavaScript <-> WebAssembly bridge for wasm/markdown.wasm
 *
 * Demonstrates the full pure-WebAssembly interop lifecycle:
 *   1. Fetching and instantiating the .wasm binary
 *   2. Writing a UTF-8 string into linear memory (TextEncoder)
 *   3. Calling the exported parse(len) and count_words(len) functions
 *   4. Reading the rendered HTML back from linear memory (TextDecoder)
 */

const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8');

export class WasmMarkdownEngine {
  constructor(instance, stats) {
    this.exports = instance.exports;
    this.stats = stats;
  }

  /**
   * Fetches and instantiates wasm/markdown.wasm.
   */
  static async load(wasmUrl = './wasm/markdown.wasm') {
    const t0 = performance.now();
    const response = await fetch(wasmUrl);
    if (!response.ok) {
      throw new Error(`Unable to fetch ${wasmUrl} (HTTP ${response.status})`);
    }

    // Read the ArrayBuffer so we can also display the exact binary size in the
    // inspector; WebAssembly.instantiateStreaming(response) is an alternative
    // that compiles while downloading.
    const bytes = await response.arrayBuffer();
    const { instance } = await WebAssembly.instantiate(bytes);
    const loadMs = performance.now() - t0;

    const { memory, get_input_ptr, get_input_cap, get_output_ptr } = instance.exports;

    return new WasmMarkdownEngine(instance, {
      wasmUrl,
      wasmBytes: bytes.byteLength,
      loadMs,
      memoryBytes: memory.buffer.byteLength,
      inputPtr: get_input_ptr(),
      inputCap: get_input_cap(),
      outputPtr: get_output_ptr(),
    });
  }

  /**
   * Converts UTF-8 Markdown into HTML using only the WebAssembly module.
   * Returns the rendered HTML and execution metrics.
   */
  render(markdown) {
    const { memory, parse, count_words } = this.exports;
    const { inputPtr, inputCap, outputPtr } = this.stats;

    const encoded = encoder.encode(markdown);
    if (encoded.length > inputCap) {
      throw new Error(
        `Document is too large (${encoded.length} bytes; maximum is ${inputCap} bytes).`
      );
    }

    const t0 = performance.now();

    // 1) Copy UTF-8 Markdown bytes into the Wasm linear memory input buffer
    const memView = new Uint8Array(memory.buffer);
    memView.set(encoded, inputPtr);

    // 2) Run the Markdown parser and word counter inside WebAssembly
    const outputLen = parse(encoded.length);
    const words = count_words(encoded.length);

    // 3) Read UTF-8 HTML bytes from the Wasm linear memory output buffer
    const htmlBytes = new Uint8Array(memory.buffer, outputPtr, outputLen);
    const html = decoder.decode(htmlBytes);

    const parseMs = performance.now() - t0;

    return {
      html,
      metrics: {
        inputBytes: encoded.length,
        outputBytes: outputLen,
        words,
        readingMinutes: Math.max(1, Math.ceil(words / 200)),
        parseMs,
      },
    };
  }
}
