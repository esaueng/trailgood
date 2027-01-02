// Looks at the bytes of a photo. Once when it arrives, if it can be one at all, and once after it was drawn anew (redraw.js), if
// really nothing hidden is left. That second look trusts nobody: only what a picture needs may be in the file, and whatever this
// doesn't know is refused too.

/** Bytes, for a photo that arrives. The app sends smaller ones. */
export const HEAVIEST = 1_000_000;

/** For a photo that arrives (../README.md, "A photo"). The app made it, so it has to be as plain as one that was drawn anew. */
export const ARRIVING = { heaviest: HEAVIEST, longest: 1600, shortest: 1, scans: 20 };

/** For a photo that was drawn anew. Only such a one is sent to a model, kept and shown. */
export const PICTURE = {
  // Bytes. Cloudflare takes no picture for Clef that is longer than 65,536 tokens, and counts one for 4 letters of base64. So
  // 196,000 bytes are the end, and the questions need some of that (MODELS.md).
  heaviest: 180_000,
  // px, on the long side.
  longest: 1280,
  // px, on the short side. Models make mistakes with smaller ones, and nobody can see much on them.
  shortest: 200,
  // How often a picture may be drawn over, from rough to fine. Usual are 1 and about 10.
  scans: 20,
};

const text = (bytes, from, length) => String.fromCharCode(...bytes.subarray(from, from + length));

/** What is wrong with a file that the check is given, in one word, or null. Something hidden in it is no fault here: that is taken out next. */
export function faultAtArrival(bytes) {
  if (!(bytes instanceof Uint8Array)) return "type";
  if (bytes.length > HEAVIEST) return "heavy";
  return bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff ? null : "type";
}

/** The SHA-256 of a photo. It says nothing about whose it is. */
export async function nameOf(bytes) {
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  return Array.from(hash, (byte) => byte.toString(16).padStart(2, "0")).join("");
}

/**
 * The same file without any note in front of the picture: place, time, phone, owner, comment, color profile. What isn't built like
 * a JPEG comes back as it is, and faultOf() refuses it.
 */
export function withoutNotes(bytes) {
  const kept = [bytes.subarray(0, 2)];
  let at = 2;
  while (bytes[at] === 0xff && bytes[at + 1] !== 0xda) {
    const marker = bytes[at + 1];
    const end = at + 2 + bytes[at + 2] * 256 + bytes[at + 3];
    if (!(end > at + 3 && end <= bytes.length)) return bytes;
    // One of them says how colors are meant, and without it they could be wrong. It is left in, and refused.
    const note = marker === 0xfe || (marker >= 0xe1 && marker <= 0xef && marker !== 0xee);
    if (!note) kept.push(bytes.subarray(at, end));
    at = end;
  }
  kept.push(bytes.subarray(at));
  const all = new Uint8Array(kept.reduce((sum, part) => sum + part.length, 0));
  let to = 0;
  for (const part of kept) {
    all.set(part, to);
    to += part.length;
  }
  return all;
}

/** Width and height of a plain JPEG, in px. */
export function sizeOf(bytes) {
  for (let at = 2; bytes[at] === 0xff; at += 2 + bytes[at + 2] * 256 + bytes[at + 3]) {
    if (bytes[at + 1] === 0xc0 || bytes[at + 1] === 0xc2) return { width: bytes[at + 7] * 256 + bytes[at + 8], height: bytes[at + 5] * 256 + bytes[at + 6] };
  }
  return null;
}

/** What is wrong with the file, in one word. Null when it is a plain JPEG with nothing hidden in it. */
export function faultOf(bytes, limits = PICTURE) {
  if (!(bytes instanceof Uint8Array)) return "type";
  if (bytes.length > limits.heaviest) return "heavy";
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
      if (size[1] > limits.longest) return "large";
      if (size[0] < limits.shortest) return "small";
      for (let color = 0; color < colors; color += 1) used.add(body[8 + 3 * color]);
    } else if (marker === 0xda) {
      scans += 1;
      if (!size || scans > limits.scans || body.length !== 4 + 2 * body[0]) return "broken";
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
