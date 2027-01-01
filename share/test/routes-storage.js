// A storage in memory that does one thing at a time, for tests that go between two steps of something.
import { createHash } from "node:crypto";

/** As R2 does it. `before` is called before each request, to do something in between. */
export class Storage {
  files = new Map();
  before = async () => {};
  #do = async (what, key, work) => {
    const before = this.before;
    await before(what, key);
    return work();
  };
  #isMet(key, onlyIf) {
    if (!onlyIf) return true;
    const there = this.files.get(key);
    return onlyIf instanceof Headers ? !there : there?.etag === onlyIf.etagMatches;
  }
  set(key, text, { age = 0, customMetadata } = {}) {
    const file = { key, etag: createHash("md5").update(text).digest("hex"), uploaded: new Date(Date.now() - age), customMetadata, saved: text };
    this.files.set(key, file);
    return file;
  }
  #object = (file, isWhole) => file && { ...file, ...(isWhole && { body: file.saved, text: async () => file.saved }) };
  get = (key, { onlyIf } = {}) => this.#do("get", key, () => this.#object(this.files.get(key), this.#isMet(key, onlyIf)) ?? null);
  head = (key) => this.#do("head", key, () => this.#object(this.files.get(key), false) ?? null);
  put = (key, text, { onlyIf, ...more } = {}) => this.#do("put", key, () => (this.#isMet(key, onlyIf) ? this.set(key, text, more) : null));
  delete = (keys) => this.#do("delete", keys, () => [keys].flat().forEach((key) => this.files.delete(key)));
  // Two at a time, so that there is always another page.
  list = ({ prefix, cursor }) => this.#do("list", prefix, () => {
    const all = [...this.files.values()].filter(({ key }) => key.startsWith(prefix)).sort((a, b) => (a.key < b.key ? -1 : 1));
    const rest = all.filter(({ key }) => !cursor || key > cursor);
    return { objects: rest.slice(0, 2), truncated: rest.length > 2, ...(rest.length > 2 && { cursor: rest[1].key }) };
  });
}
