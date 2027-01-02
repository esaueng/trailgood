// The storage of the routes from the owner's computer: Cloudflare's REST API in the shape of an R2 binding, and one in memory for tests and for trying
// things. Only what the modules for the review need.
import { Plain } from "../plain.js";
import { Api } from "../review/storage.js";

const BUCKET = "trailgood-routes";

export class RestStorage extends Api {
  constructor(setup) {
    super({ ...setup, bucket: BUCKET });
  }
  async #at(key) {
    return `${await this.objects()}/${key}`;
  }
  async get(key) {
    const answer = await this.ask(await this.#at(key));
    return answer && { key, text: () => answer.text() };
  }
  async put(key, text, { onlyIf } = {}) {
    // It would be written all the same.
    if (onlyIf) throw new Plain("That can only be done by the service itself.");
    if ((await this.ask(await this.#at(key), { body: text })) === null) throw new Plain("Cloudflare doesn't have the storage any more.");
    return { key };
  }
  async delete(keys) {
    // One that isn't there is as good.
    for (const key of [keys].flat()) await (await this.ask(await this.#at(key), { method: "DELETE" }))?.body?.cancel();
  }
  async list({ prefix, cursor }) {
    const page = await this.json(`${await this.objects()}?${new URLSearchParams({ prefix, per_page: "1000", ...(cursor && { cursor }) })}`);
    if (!page?.success || !Array.isArray(page.result)) throw new Plain("Cloudflare's list can't be read.");
    const next = page.result_info?.is_truncated === false ? undefined : page.result_info?.cursor;
    return { objects: page.result.map(({ key, custom_metadata }) => ({ key, customMetadata: custom_metadata })), truncated: Boolean(next), cursor: next || undefined };
  }
}

export class MemoryStorage {
  constructor(files = {}) {
    this.files = new Map(Object.entries(files));
  }
  async get(key) {
    const text = this.files.get(key);
    return text === undefined ? null : { key, text: async () => text };
  }
  async put(key, text) {
    this.files.set(key, text);
    return { key };
  }
  async delete(keys) {
    for (const key of [keys].flat()) this.files.delete(key);
  }
  async list({ prefix }) {
    return { objects: [...this.files.keys()].filter((key) => key.startsWith(prefix)).sort().map((key) => ({ key })), truncated: false };
  }
}
