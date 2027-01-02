// A storage in memory that does one thing at a time, for tests that go between two steps of something.
import { createHash, randomUUID } from "node:crypto";

const textOf = (saved) => (typeof saved === "string" ? saved : new TextDecoder().decode(saved));
const bytesOf = (saved) => (typeof saved === "string" ? new TextEncoder().encode(saved) : saved);

/** As R2 does it. What is put is text, or bytes. `before` is called before each request, to do something in between. */
export class Storage {
  files = new Map();
  before = async () => {};
  #do = async (what, key, work) => {
    const before = this.before;
    await before(what, key);
    return work();
  };
  // As in RFC 7232: the time doesn't count beside an ETag that fits. And what isn't there was uploaded before anything.
  #isMet(key, onlyIf) {
    if (!onlyIf) return true;
    const there = this.files.get(key);
    if (onlyIf instanceof Headers) return !there;
    const { etagMatches, etagDoesNotMatch, uploadedBefore } = onlyIf;
    if (etagDoesNotMatch !== undefined) return there?.etag !== etagDoesNotMatch;
    if (etagMatches !== undefined) return there?.etag === etagMatches;
    return !there || there.uploaded < uploadedBefore;
  }
  set(key, text, { age = 0, customMetadata } = {}) {
    const file = { key, version: randomUUID(), etag: createHash("md5").update(text).digest("hex"), uploaded: new Date(Date.now() - age), customMetadata, saved: text, size: text.length };
    this.files.set(key, file);
    return file;
  }
  #object = (file, isWhole) => file && { ...file, ...(isWhole && { body: file.saved, text: async () => textOf(file.saved), arrayBuffer: async () => bytesOf(file.saved).slice().buffer }) };
  get = (key, { onlyIf } = {}) => this.#do("get", key, () => this.#object(this.files.get(key), this.#isMet(key, onlyIf)) ?? null);
  head = (key) => this.#do("head", key, () => this.#object(this.files.get(key), false) ?? null);
  put = (key, text, { onlyIf, ...more } = {}) => this.#do("put", key, () => (this.#isMet(key, onlyIf) ? this.set(key, text, more) : null));
  delete = (keys) => this.#do("delete", keys, () => [keys].flat().forEach((key) => this.files.delete(key)));
  // Two at a time, so that there is always another page.
  list = ({ prefix, cursor, include = [] }) => this.#do("list", prefix, () => {
    const all = [...this.files.values()].filter(({ key }) => key.startsWith(prefix)).sort((a, b) => (a.key < b.key ? -1 : 1));
    const rest = all.filter(({ key }) => !cursor || key > cursor);
    const listed = ({ customMetadata, saved, ...file }) => ({ ...file, ...(include.includes("customMetadata") && { customMetadata }) });
    return { objects: rest.slice(0, 2).map(listed), truncated: rest.length > 2, ...(rest.length > 2 && { cursor: rest[1].key }) };
  });
}
