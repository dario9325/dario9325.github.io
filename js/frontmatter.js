/**
 * YAML frontmatter parser and cover-image resolver for wasm-santasoft Markdown posts.
 *
 * Supported frontmatter fields:
 *   - title:       post title
 *   - date:        YYYY-MM-DD (falls back to filename prefix)
 *   - description: summary displayed on the home preview card
 *   - author:      post author
 *   - tags:        comma-separated tag list (e.g. "webassembly, wat")
 *   - link:        optional custom permalink (Roq-compatible, e.g. "/oracle-jdk17-alternatives/")
 *   - image:       cover image filename next to the .md file sharing the same basename
 *                  (e.g. "2026-02-01-obs.svg", or shorthand ".svg" / "svg")
 *   - image_alt:   accessible alt text for the cover image (falls back to title)
 */

const ALLOWED_IMAGE_EXTS = new Set(['png', 'jpg', 'jpeg', 'webp', 'avif', 'svg', 'gif']);

/**
 * Extracts { meta, body } from a Markdown document with YAML frontmatter (--- ... ---).
 */
export function parseFrontmatter(rawMarkdown) {
  const normalized = rawMarkdown.replace(/^\uFEFF/, '');
  const match = normalized.match(/^---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/);
  if (!match) {
    return { meta: {}, body: normalized };
  }

  const meta = {};
  const lines = match[1].split(/\r?\n/);

  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('#')) continue;

    const colonIdx = trimmed.indexOf(':');
    if (colonIdx === -1) continue;

    const key = trimmed.slice(0, colonIdx).trim().toLowerCase();
    let value = trimmed.slice(colonIdx + 1).trim();

    // Strip optional outer quotes ("..." or '...')
    if (
      (value.startsWith('"') && value.endsWith('"') && value.length >= 2) ||
      (value.startsWith("'") && value.endsWith("'") && value.length >= 2)
    ) {
      value = value.slice(1, -1);
    }

    if (key === 'tags') {
      const cleaned = value.replace(/^\[/, '').replace(/\]$/, '');
      meta.tags = cleaned
        .split(',')
        .map((t) => t.trim().replace(/^["']|["']$/g, ''))
        .filter(Boolean);
    } else {
      meta[key] = value;
    }
  }

  const body = normalized.slice(match[0].length);
  return { meta, body };
}

/**
 * Resolves a post cover image according to the project convention:
 *   - must be declared in the frontmatter `image` field
 *   - must sit next to the .md file with the SAME basename
 *     (e.g. `my-post.md` -> `my-post.png`, or shorthand `image: .png` / `image: png`)
 *
 * Returns { filename, url } or null if absent or invalid.
 */
export function resolvePostImage(mdFile, imageField) {
  if (!imageField || typeof imageField !== 'string') return null;

  const raw = imageField.trim();
  if (!raw || raw.includes('/') || raw.includes('\\') || raw.includes('..')) {
    return null;
  }

  const basename = mdFile.replace(/\.md$/i, '');
  let filename = null;

  if (raw.startsWith('.')) {
    // Shorthand form: ".png", ".svg", ...
    const ext = raw.slice(1).toLowerCase();
    if (!ALLOWED_IMAGE_EXTS.has(ext)) return null;
    filename = `${basename}.${ext}`;
  } else if (!raw.includes('.')) {
    // Shorthand form: "png", "svg", ...
    const ext = raw.toLowerCase();
    if (!ALLOWED_IMAGE_EXTS.has(ext)) return null;
    filename = `${basename}.${ext}`;
  } else {
    // Full filename: basename must match the .md file basename
    const dotIdx = raw.lastIndexOf('.');
    const imgBase = raw.slice(0, dotIdx);
    const ext = raw.slice(dotIdx + 1).toLowerCase();
    if (imgBase !== basename || !ALLOWED_IMAGE_EXTS.has(ext)) {
      return null;
    }
    filename = raw;
  }

  return {
    filename,
    url: `./posts/${filename}`,
  };
}

/**
 * Normalizes a custom permalink from the frontmatter `link` field
 * (Roq-compatible, e.g. "/oracle-jdk17-alternatives/").
 *
 * Returns a canonical path with leading and trailing "/" (e.g. "/my-post/"),
 * or null if absent/invalid.
 */
export function normalizePermalink(linkField) {
  if (!linkField || typeof linkField !== 'string') return null;

  const raw = linkField.trim();
  if (!raw || /^[a-z][a-z0-9+.-]*:/i.test(raw) || raw.includes('..') || raw.includes('\\')) {
    return null;
  }

  // Strip query string / fragment and collapse repeated slashes
  const cleanPath = raw
    .split(/[?#]/)[0]
    .replace(/\/+/g, '/')
    .replace(/^\/|\/$/g, '');

  if (!cleanPath) return null;

  return `/${cleanPath}/`;
}

/**
 * Returns the canonical hash href for a post:
 *   - `#${post.link}` when a custom `link` permalink is configured
 *   - `#/post/${slug}` otherwise
 */
export function getPostHref(post) {
  if (post.link) {
    const encodedPath = post.link
      .slice(1, -1)
      .split('/')
      .map((seg) => encodeURIComponent(seg))
      .join('/');
    return `#/${encodedPath}/`;
  }
  return `#/post/${encodeURIComponent(post.slug)}`;
}

/**
 * Finds a post matching a custom permalink path (with or without trailing slash).
 */
export function findPostByPermalink(posts, rawPath) {
  const target = normalizePermalink(rawPath);
  if (!target) return null;

  const exact = posts.find((p) => p.link === target);
  if (exact) return exact;

  const lower = target.toLowerCase();
  return posts.find((p) => p.link && p.link.toLowerCase() === lower) || null;
}

/**
 * Builds normalized post metadata from a filename and its Markdown frontmatter.
 */
export function buildPostMeta(file, rawMarkdown, fallback = {}) {
  const { meta, body } = parseFrontmatter(rawMarkdown);
  const basename = file.replace(/\.md$/i, '');
  const dateMatch = basename.match(/^(\d{4}-\d{2}-\d{2})-(.+)$/);

  const date = meta.date || fallback.date || (dateMatch ? dateMatch[1] : '1970-01-01');
  const slug = fallback.slug || basename;
  const link = normalizePermalink(meta.link || fallback.link);
  const title = meta.title || fallback.title || (dateMatch ? dateMatch[2].replaceAll('-', ' ') : basename);
  const description = meta.description || fallback.summary || fallback.description || '';
  const author = meta.author || fallback.author || '';
  const tags = Array.isArray(meta.tags)
    ? meta.tags
    : Array.isArray(fallback.tags)
      ? fallback.tags
      : [];

  const resolvedImage = resolvePostImage(file, meta.image || fallback.image);
  const imageAlt = meta.image_alt || title;

  return {
    file,
    slug,
    link,
    title,
    date,
    description,
    author,
    tags,
    imageCandidate: resolvedImage,
    imageUrl: null, // populated only after verifying the image file exists
    imageAlt,
    raw: rawMarkdown,
    body,
  };
}
