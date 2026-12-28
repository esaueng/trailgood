// What may be in a photo that somebody sends: `pnpm test`.
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { faultOf, PICTURE } from "../photos/picture.js";
import { codes, END, frame, HIDDEN, JFIF, jpeg, scan, segment, table } from "./jpeg.js";

test("takes a plain JPEG", () => {
  assert.equal(faultOf(jpeg()), null);
  assert.equal(faultOf(jpeg({ before: [] })), null);
  assert.equal(faultOf(jpeg({ width: 768, height: 1024 })), null);
  // Drawn in several scans, from rough to fine.
  assert.equal(faultOf(jpeg({ marker: 0xc2, picture: [scan, codes, scan, scan] })), null);
  assert.equal(faultOf(jpeg({ width: PICTURE.longest, height: PICTURE.shortest })), null);
});

test("refuses whatever is hidden, wherever it is", () => {
  for (const [what, hidden] of Object.entries(HIDDEN)) {
    assert.equal(faultOf(jpeg({ before: [hidden] })), what);
    assert.equal(faultOf(jpeg({ before: [JFIF, hidden] })), what);
    assert.equal(faultOf(jpeg({ between: [hidden] })), what);
    assert.equal(faultOf(jpeg({ picture: [scan, hidden] })), what);
  }
});

test("refuses a small picture inside", () => {
  const small = Buffer.from(JFIF);
  small[small.length - 2] = 1;
  small[small.length - 1] = 1;
  assert.equal(faultOf(jpeg({ before: [small] })), "thumbnail");
  assert.equal(faultOf(jpeg({ before: [JFIF, segment(0xe0, Buffer.from("JFXX\0\x10"))] })), "thumbnail");
  const longer = segment(0xe0, Buffer.concat([JFIF.subarray(4), Buffer.from("home")]));
  assert.equal(faultOf(jpeg({ before: [longer] })), "thumbnail");
});

test("refuses data behind the end, and tables that nothing uses", () => {
  assert.equal(faultOf(jpeg({ after: [Buffer.from([0])] })), "after the end");
  assert.equal(faultOf(jpeg({ after: [Buffer.from(jpeg())] })), "after the end");
  assert.equal(faultOf(jpeg({ between: [table(2)] })), "extra");
  assert.equal(faultOf(jpeg({ between: [table(1)] })), "extra");
  assert.equal(faultOf(jpeg({ between: [JFIF] })), "extra");
});

test("goes by the bytes for the type and the size", () => {
  for (const other of ["", "\x89PNG\r\n\x1a\n", "GIF89a", "RIFF\0\0\0\0WEBP", "<svg/>", "\0\0\0\x18ftypheic"]) {
    assert.equal(faultOf(new Uint8Array(Buffer.from(other, "latin1"))), "type", other);
  }
  for (const other of [undefined, null, "photo", {}, new ArrayBuffer(8)]) assert.equal(faultOf(other), "type");
  assert.equal(faultOf(jpeg({ width: PICTURE.longest + 1 })), "large");
  assert.equal(faultOf(jpeg({ width: 768, height: 65535 })), "large");
  assert.equal(faultOf(jpeg({ height: PICTURE.shortest - 1 })), "small");
  assert.equal(faultOf(jpeg({ width: 0 })), "small");
  const heavy = jpeg({ picture: [scan, Buffer.alloc(PICTURE.heaviest)] });
  assert.equal(faultOf(heavy), "heavy");
});

test("refuses what is broken", () => {
  const whole = jpeg();
  // Cut off anywhere.
  for (let length = 2; length < whole.length; length += 1) assert.equal(faultOf(whole.subarray(0, length)), "broken", `${length}`);
  const wrong = {
    "no picture": { picture: [] },
    "two sizes": { between: [frame(1024, 768)] },
    "a kind that phones don't make": { marker: 0xc9 },
    "a table that is too long": { between: [segment(0xdb, Buffer.alloc(66))] },
    "codes that don't add up": { between: [segment(0xc4, Buffer.concat([codes.subarray(4), Buffer.from("home")]))] },
    "too many scans": { marker: 0xc2, picture: Array(PICTURE.scans + 1).fill(scan) },
    "space between the parts": { between: [Buffer.from([0xff])] },
    "a scan before the size": { before: [scan] },
  };
  for (const [what, how] of Object.entries(wrong)) assert.equal(faultOf(jpeg(how)), "broken", what);
  assert.equal(faultOf(new Uint8Array(Buffer.concat([Buffer.from([0xff, 0xd8]), END]))), "broken");
});

test("takes the photos of the test set, and not with something added", () => {
  const folder = new URL("../photos/test-photos/", import.meta.url);
  const files = readdirSync(folder).filter((file) => file.endsWith(".jpg"));
  assert.ok(files.length >= 10);
  for (const file of files) {
    const photo = readFileSync(new URL(file, folder));
    assert.equal(faultOf(new Uint8Array(photo)), null, file);
    const tagged = Buffer.concat([photo.subarray(0, 2), HIDDEN.exif, photo.subarray(2)]);
    assert.equal(faultOf(new Uint8Array(tagged)), "exif", file);
  }
});
