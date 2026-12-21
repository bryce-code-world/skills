import fs from 'node:fs';
import path from 'node:path';

// The note is already approved. Only front matter is parsed, never render the copy as HTML.
export function prepareNote(input: string, manifest: string) {
  const source = fs.readFileSync(input, 'utf8').replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');
  const front = source.match(/^---[ \t]*\n([\s\S]*?)\n---[ \t]*(?:\n|$)/);
  if (!front) throw new Error('Expected Xiaohongshu Markdown with front matter');
  let meta: any;
  try { meta = Bun.YAML.parse(front[1]); }
  catch { throw new Error('Invalid Xiaohongshu front matter'); }
  if (!['xiaohongshu','xhs'].includes(meta?.platform)) throw new Error('Article platform mismatch');
  const body = source.slice(front[0].length).trim();
  if (typeof meta.title !== 'string' || !meta.title.trim() || /[\r\n]/.test(meta.title) || !body)
    throw new Error('A single-line title and non-empty note text are required');
  if (/!\[[^\]]*\]\(|<img\b/i.test(body)) throw new Error('Put the ordered photos in images and use plain note text');
  const topics = meta.topics ?? [];
  if (!Array.isArray(topics) || topics.some(t => typeof t !== 'string' || !t.trim() || /[\r\n]/.test(t)))
    throw new Error('topics must be a list of names');
  if (!Array.isArray(meta.images) || !meta.images.length) throw new Error('Provide at least one image in images');
  const root = fs.realpathSync(path.dirname(input));
  const imagePath = (name: unknown) => {
    if (typeof name !== 'string' || !name.trim() || path.isAbsolute(name) || /[:\0\r\n]/.test(name)
        || name.split(/[\\/]/).includes('..'))
      throw new Error('Use relative local image paths');
    const file = fs.realpathSync(path.resolve(root, name));
    const rel = path.relative(root, file);
    if (path.isAbsolute(rel) || rel.startsWith('..' + path.sep) || !fs.statSync(file).isFile())
      throw new Error('Image must be a file in the note package');
    const bytes = Buffer.alloc(12);
    const fd = fs.openSync(file, 'r');
    try { fs.readSync(fd, bytes, 0, bytes.length, 0); } finally { fs.closeSync(fd); }
    const sig = bytes.toString('hex');
    if (!((/\.jpe?g$/i.test(file) && sig.startsWith('ffd8ff')) ||
          (/\.png$/i.test(file) && sig.startsWith('89504e470d0a1a0a')) ||
          (/\.webp$/i.test(file) && /^52494646.{8}57454250/.test(sig))))
      throw new Error('Expected local JPEG, PNG or WebP images with matching extensions');
    return file;
  };
  const images = meta.images.map(imagePath);
  if (new Set(images).size !== images.length) throw new Error('Duplicate note image');
  if (meta.cover !== undefined && imagePath(meta.cover) !== images[0])
    throw new Error('Cover must match the first photo');
  fs.writeFileSync(manifest, JSON.stringify({
    schema_version: 1, platform: 'xiaohongshu', kind: 'image_note', source_article: input,
    title: meta.title, body, topics, images, cover: images[0],
  }, null, 2) + '\n', { flag: 'wx', mode: 0o600 });
  return manifest;
}
