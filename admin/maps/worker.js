// trailgood-maps: gives the site a piece of a base map, and does nothing else. It has no address of its own (wrangler.jsonc).
import { WorkerEntrypoint } from "cloudflare:workers";
import { read } from "./piece.js";

export default class extends WorkerEntrypoint {
  /** Cloudflare wants one. Nobody can ask here, and there is nothing to get. */
  fetch() {
    return new Response(null, { status: 404 });
  }

  /** @returns {Promise<Uint8Array | null>} Null for whatever isn't a piece of a base map, without a word about why. */
  piece(asked) {
    return read(this.env.DATA, asked);
  }
}
