// Draws a photo anew, so that nothing hidden in the file comes along: Cloudflare Images opens the picture and writes another one. It
// is asked to store neither, and doesn't cache them by itself. https://developers.cloudflare.com/images/optimization/binding/, read
// on December 28, 2026.
import { PICTURE, withoutNotes } from "./picture.js";

// Tried in this order until the file is light enough for the model. Cloudflare counts each size once, whatever its quality. Leaves are
// the heaviest there is: such a photo often ends at 1,000 px or less.
const STEPS = [
  { size: PICTURE.longest, quality: 75 },
  { size: PICTURE.longest, quality: 55 },
  { size: 1000, quality: 60 },
  { size: 1000, quality: 45 },
  { size: 800, quality: 55 },
  { size: 800, quality: 40 },
  { size: 600, quality: 40 },
];

/** The photo as it may be kept. It fails when Images does, and it never gives the original back. */
export async function redraw(photo, images) {
  for (const { size, quality } of STEPS) {
    // Turned upright and in usual colors, both by itself.
    const drawn = await images
      .input(new Response(photo).body)
      .transform({ width: size, height: size, fit: "scale-down" })
      .output({ format: "image/jpeg", quality });
    const answer = drawn.response();
    if (!answer.ok) throw new Error("Not drawn");
    const bytes = new Uint8Array(await answer.arrayBuffer());
    // Images can't be told here to leave out everything: the name of the owner, if the camera wrote it down, stays. So take it out.
    const clean = withoutNotes(bytes);
    // Sometimes Images gives a file back untouched. Then nothing was drawn anew.
    if (sameDrawing(clean, withoutNotes(photo))) throw new Error("Not drawn");
    if (clean.length <= PICTURE.heaviest) return clean;
  }
  throw new Error("Too heavy");
}

const sameDrawing = (one, other) => one.length === other.length && one.every((byte, at) => byte === other[at]);
