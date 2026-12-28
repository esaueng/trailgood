// Drawing a photo anew, with a pretended Cloudflare Images: `pnpm test`. photos.test.js does it with the one that comes with the
// tools of Cloudflare, which really draws.
import assert from "node:assert/strict";
import { test } from "node:test";
import { faultAtArrival, faultOf, HEAVIEST, PICTURE, withoutNotes } from "../photos/picture.js";
import { redraw } from "../photos/redraw.js";
import { HIDDEN, JFIF, jpeg, scan, segment } from "./jpeg.js";

/** Gives these files, one after the other, and writes down what was asked. */
function images(...files) {
  const asked = [];
  const binding = {
    input(stream) {
      const how = { given: new Response(stream).bytes() };
      asked.push(how);
      const handle = {
        transform: (size) => ((how.size = size), handle),
        async output(output) {
          how.output = output;
          const file = files.length > 1 ? files.shift() : files[0];
          return { response: () => (file instanceof Response ? file : new Response(file)) };
        },
      };
      return handle;
    },
  };
  return { asked, binding };
}
const original = jpeg({ width: 1600, height: 1200, before: [HIDDEN.exif, HIDDEN.xmp] });
const drawn = jpeg({ width: 1280, height: 960 });
const heavy = jpeg({ width: 1280, height: 960, picture: [scan, Buffer.alloc(PICTURE.heaviest)] });

test("gives the new file, and takes out what Images leaves in", async () => {
  // The name of the owner stays, as an EXIF note. https://developers.cloudflare.com/images/optimization/features/#metadata
  const owner = segment(0xe1, Buffer.from("Exif\0\0Copyright A. Hiker"));
  for (const before of [[JFIF], [JFIF, owner], [owner], [JFIF, ...Object.values(HIDDEN)]]) {
    const { asked, binding } = images(jpeg({ width: 1280, height: 960, before }));
    const clean = await redraw(original, binding);
    assert.equal(faultOf(clean), null);
    assert.deepEqual(clean, jpeg({ width: 1280, height: 960, before: before.filter((part) => part === JFIF) }));
    assert.equal(asked.length, 1);
    assert.deepEqual(await asked[0].given, original);
    assert.deepEqual(asked[0].size, { width: 1280, height: 1280, fit: "scale-down" });
    assert.equal(asked[0].output.format, "image/jpeg");
  }
});

test("tries again with a smaller picture until it is light enough", async () => {
  const { asked, binding } = images(heavy, heavy, heavy, drawn);
  assert.deepEqual(await redraw(original, binding), drawn);
  assert.equal(asked.length, 4);
  const sizes = asked.map(({ size, output }) => size.width * output.quality);
  assert.deepEqual(sizes, [...sizes].sort((a, b) => b - a));
  await assert.rejects(redraw(original, images(heavy).binding));
});

test("fails rather than giving the original back", async () => {
  // Images can give a file back untouched. Without its notes that is still the old drawing, with whatever hides in it.
  const light = jpeg({ before: [HIDDEN.exif] });
  await assert.rejects(redraw(light, images(light).binding));
  await assert.rejects(redraw(jpeg(), images(jpeg()).binding));
  await assert.rejects(redraw(original, images(new Response("ERROR 9422", { status: 429 })).binding));
  await assert.rejects(redraw(original, undefined));
});

test("takes out notes only, and leaves a strange file to the check after it", () => {
  assert.deepEqual(withoutNotes(jpeg()), jpeg());
  for (const strange of [new Uint8Array(), new Uint8Array([0xff, 0xd8]), new Uint8Array([0xff, 0xd8, 0xff, 0xe1, 0xff]), jpeg().subarray(0, 40)]) {
    assert.notEqual(faultOf(withoutNotes(strange)), null);
  }
  // Behind the picture, or between two parts of it, nothing is taken out. So it is refused.
  assert.equal(faultOf(withoutNotes(jpeg({ after: [Buffer.from("hidden")] }))), "after the end");
  assert.equal(faultOf(withoutNotes(jpeg({ picture: [scan, HIDDEN.exif, scan] }))), "exif");
  // This one says how the colors are meant.
  assert.equal(faultOf(withoutNotes(jpeg({ before: [JFIF, segment(0xee, Buffer.from("Adobe\0d\0\0\0\0\0"))] }))), "extra");
});

test("takes any photo at first, also with something hidden", () => {
  for (const hidden of Object.values(HIDDEN)) assert.equal(faultAtArrival(jpeg({ before: [hidden] })), null);
  assert.equal(faultAtArrival(new Uint8Array(HEAVIEST + 1)), "heavy");
  for (const other of [new Uint8Array(), new TextEncoder().encode("<svg/>"), "photo", null]) assert.equal(faultAtArrival(other), "type");
});

test("keeps every photo short enough for Clef", () => {
  // Workers AI counts one token for 4 letters and takes 65,536, the questions included (MODELS.md).
  const letters = Math.ceil(PICTURE.heaviest / 3) * 4;
  assert.ok(letters / 4 + 3000 < 65_536);
});
