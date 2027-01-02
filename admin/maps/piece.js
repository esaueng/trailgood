// What a piece of a base map is, for the page, the Worker of the site and the helper that reads it.

/** Bytes. Always the same, also for the last one, so that the size of an answer doesn't tell which piece of a map it was. */
export const PIECE = 1 << 20;
const MAP = /^basemap-[a-z0-9-]{1,60}-[0-9a-f]{16}\.pmtiles$/;

/** How long the piece of the map `name` is that begins at `from`, or null if there is none. `bytes` is the size of the map, and only a smaller map than a piece is shorter. */
export function lengthOf({ name, from, bytes }) {
  if (typeof name !== "string" || !MAP.test(name)) return null;
  if (!Number.isInteger(bytes) || bytes <= 0 || bytes > 2 ** 30) return null;
  const length = Math.min(PIECE, bytes);
  return Number.isInteger(from) && from >= 0 && from + length <= bytes ? length : null;
}

/** The piece from the storage, or null. This is all that is ever done with that storage. */
export async function read(bucket, asked) {
  const { name, from, bytes } = asked ?? {};
  const length = lengthOf({ name, from, bytes });
  if (length === null) return null;
  try {
    const object = await bucket.get(`app-files/${name}`, { range: { offset: from, length } });
    if (!object) return null;
    const data = new Uint8Array(await object.arrayBuffer());
    return object.size === bytes && data.length === length ? data : null;
  } catch {
    // What went wrong could say which piece it was.
    return null;
  }
}
