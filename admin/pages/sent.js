// The lines that wait, for the modules of ../../share/review, through the Worker (../lines.js).
import { ask, Problem } from "./ask.js";

export class Sent {
  /** What tells the text that was read last from any other, by name. */
  #etags = new Map();

  list = async () => (await ask("/api/lines")).json();

  async get(name) {
    const answer = await ask("/api/lines/read", { name }, [404]);
    if (answer.status === 404) return null;
    this.#etags.set(name, answer.headers.get("TrailGood-Etag"));
    return answer.text();
  }

  /** There is nothing to put but the mark "looked at", and the Worker has that itself. */
  async put(name) {
    const answer = await ask("/api/lines/finish", { name, etag: this.#etags.get(name) ?? "" }, [404]);
    if (answer.status === 404) throw new Problem(404, "It isn't there any more.");
  }
}
