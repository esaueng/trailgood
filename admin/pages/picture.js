// A picture that a hiker sent, on a canvas. Its bytes are used only if they are the ones that were announced, and only ever as a picture. It has no
// address in the browser, and it is gone when the next one comes.
import { Plain } from "../../share/plain.js";
import { ask } from "./ask.js";

/** px. So small that nothing in it can be made out. */
const ROUGH = 14;
/** px. More than any picture that was drawn anew. */
const LARGEST = 2000;

const hex = (buffer) => Array.from(new Uint8Array(buffer), (byte) => byte.toString(16).padStart(2, "0")).join("");

/** The bytes, once they are checked against what was said about the photo. */
export async function bytesOf({ id, bytes, sha256 }) {
  const data = await (await ask("/api/photos/picture", { id })).arrayBuffer();
  if (data.byteLength !== bytes || hex(await crypto.subtle.digest("SHA-256", data)) !== sha256) throw new Plain("The picture came damaged, so it isn't shown.");
  return data;
}

export class Picture {
  canvas = document.createElement("canvas");
  #bitmap = null;
  #isGone = false;

  /** As large as it will be, so that nothing jumps when it comes. */
  constructor({ width, height }) {
    const isSize = (side) => Number.isInteger(side) && side > 0 && side <= LARGEST;
    [this.canvas.width, this.canvas.height] = isSize(width) && isSize(height) ? [width, height] : [4, 3];
    this.canvas.setAttribute("role", "img");
  }

  async fill(data) {
    let bitmap;
    try {
      bitmap = await createImageBitmap(new Blob([data], { type: "image/jpeg" }));
    } catch {
      throw new Plain("This picture can't be shown.");
    }
    if (this.#isGone) return bitmap.close();
    this.#bitmap = bitmap;
    [this.canvas.width, this.canvas.height] = [bitmap.width, bitmap.height];
  }

  /** The blurred one is drawn from a few dots. So the real one isn't on the page, not even under something. */
  draw(isBlurred) {
    if (!this.#bitmap) return;
    const { width, height } = this.canvas;
    const to = this.canvas.getContext("2d");
    if (!isBlurred) return void to.drawImage(this.#bitmap, 0, 0);
    const small = new OffscreenCanvas(ROUGH, Math.max(1, Math.round((ROUGH * height) / width)));
    const rough = small.getContext("2d");
    rough.imageSmoothingQuality = to.imageSmoothingQuality = "high";
    rough.drawImage(this.#bitmap, 0, 0, small.width, small.height);
    to.drawImage(small, 0, 0, width, height);
  }

  remove() {
    this.#isGone = true;
    this.#bitmap?.close();
    this.#bitmap = null;
    // That also empties it.
    this.canvas.width = this.canvas.height = 1;
    this.canvas.remove();
  }
}
