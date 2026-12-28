// Looks at the bytes of a photo, before anything else gets it. The app has already made it small and taken out everything hidden,
// and this doesn't trust that. It only refuses and never repairs, so that a fault in the app is noticed.
//
// Only what a picture needs may be in the file. Whatever this doesn't know is refused too.

export const PICTURE = {
  // Bytes.
  heaviest: 1_000_000,
  // px, on the long side.
  longest: 1600,
  // px, on the short side. Models make mistakes with smaller ones, and nobody can see much on them.
  shortest: 200,
  // How often a picture may be drawn over, from rough to fine. Usual are 1 and about 10.
  scans: 20,
};

const text = (bytes, from, length) => String.fromCharCode(...bytes.subarray(from, from + length));

/** What is wrong with the file, in one word. Null when it is a plain JPEG as the app should send it. */
export function faultOf(bytes) {
  if (!(bytes instanceof Uint8Array)) return "type";
  if (bytes.length > PICTURE.heaviest) return "heavy";
  if (bytes[0] !== 0xff || bytes[1] !== 0xd8) return "type";
  // Tables for the coarseness of colors: the ones that are there, and the ones that the picture uses.
  const tables = new Set();
  const used = new Set();
  let size;
  let scans = 0;
  let at = 2;
  // Past the end of the file every byte is undefined, which no comparison here lets through.
  for (;;) {
    if (bytes[at] !== 0xff) return "broken";
    const marker = bytes[at + 1];
    const first = at === 2;
    at += 2;
    if (marker === 0xd9) {
      if (!scans) return "broken";
      if (at !== bytes.length) return "after the end";
      return [...tables].every((table) => used.has(table)) ? null : "extra";
    }
    const length = bytes[at] * 256 + bytes[at + 1];
    if (!(length >= 2 && at + length <= bytes.length)) return "broken";
    const body = bytes.subarray(at + 2, at + length);
    at += length;

    if (marker >= 0xe0 && marker <= 0xef) {
      const hidden = hiddenIn(marker, body, first);
      if (hidden) return hidden;
    } else if (marker === 0xfe) {
      return "comment";
    } else if (marker === 0xdb) {
      if (!body.length || body.length % 65) return "broken";
      for (let table = 0; table < body.length; table += 65) {
        // Also false for tables with 16 bits, which these pictures don't have.
        if (body[table] > 3) return "broken";
        if (tables.has(body[table])) return "extra";
        tables.add(body[table]);
      }
    } else if (marker === 0xc4) {
      if (!areCodes(body)) return "broken";
    } else if (marker === 0xdd) {
      if (body.length !== 2) return "broken";
    } else if (marker === 0xc0 || marker === 0xc2) {
      const colors = body[5];
      if (size || body[0] !== 8 || (colors !== 1 && colors !== 3) || body.length !== 6 + 3 * colors) return "broken";
      size = [body[3] * 256 + body[4], body[1] * 256 + body[2]].sort((a, b) => a - b);
      if (size[1] > PICTURE.longest) return "large";
      if (size[0] < PICTURE.shortest) return "small";
      for (let color = 0; color < colors; color += 1) used.add(body[8 + 3 * color]);
    } else if (marker === 0xda) {
      scans += 1;
      if (!size || scans > PICTURE.scans || body.length !== 4 + 2 * body[0]) return "broken";
      const end = endOfScan(bytes, at);
      if (!(end > at)) return "broken";
      at = end;
    } else {
      return "broken";
    }
  }
}

/** Null for the short note at the start that says it is a JPEG. Everything else that programs add is refused, by its name. */
function hiddenIn(marker, body, first) {
  if (marker === 0xe0) {
    if (text(body, 0, 5) === "JFXX\0") return "thumbnail";
    if (!first || text(body, 0, 5) !== "JFIF\0" || body.length < 14) return "extra";
    return body[12] || body[13] || body.length > 14 ? "thumbnail" : null;
  }
  // The place, the time and the phone are in here.
  if (marker === 0xe1 && text(body, 0, 4) === "Exif") return "exif";
  if (marker === 0xe1 && text(body, 0, 19) === "http://ns.adobe.com") return "xmp";
  if (marker === 0xe2 && text(body, 0, 11) === "ICC_PROFILE") return "profile";
  // An iPhone adds a second picture for bright screens like this.
  if (marker === 0xe2 && text(body, 0, 3) === "MPF") return "second picture";
  if (marker === 0xed) return "iptc";
  return "extra";
}

/** Whether this is a list of code tables and nothing more. */
function areCodes(body) {
  let at = 0;
  while (at < body.length) {
    if (body[at] & 0xec || at + 17 > body.length) return false;
    const codes = body.subarray(at + 1, at + 17).reduce((sum, count) => sum + count, 0);
    if (codes > 256) return false;
    at += 17 + codes;
  }
  return at === body.length && at > 0;
}

/** Where the drawn part ends: at the first marker that isn't part of it. */
function endOfScan(bytes, from) {
  for (let at = from; at + 1 < bytes.length; at += 1) {
    if (bytes[at] !== 0xff) continue;
    const next = bytes[at + 1];
    if (next !== 0 && !(next >= 0xd0 && next <= 0xd7)) return at;
    at += 1;
  }
  return NaN;
}
