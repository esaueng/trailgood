// The lines that wait in a storage, whichever it is: which there are, what is in them, and finishing them. Knows nothing of this
// computer, so the admin site (../../admin) uses it in the browser too. There is no way to delete anything here, on purpose.
import { finish, isLine } from "../finish.js";
import { isMark, LOOKED_AT, MARK } from "../hike.js";
import { inWords, Unsure } from "../plain.js";

const KEY = /^v1\/([0-9a-f]{64})\.json$/;
/** More than this at once is too much to look at, and Cloudflare allows 1,200 requests in 5 minutes. */
const AT_ONCE = 300;
/** Bytes. Whatever is as small as a mark is one: the shortest line has more. So it needn't be fetched to be counted. */
export const markSize = Math.max(MARK.length, LOOKED_AT.length);

/** For invented lines and tests. */
export class InMemory {
  constructor(texts = {}) {
    this.texts = new Map(Object.entries(texts));
  }
  async list() {
    return [...this.texts].map(([name, text]) => ({ key: `v1/${name}.json`, size: text.length }));
  }
  async get(name) {
    return this.texts.get(name) ?? null;
  }
  async put(name, text) {
    this.texts.set(name, text);
  }
}

/** The names of what waits. Whatever else is in the storage is left alone. */
export async function waiting(storage) {
  const names = [];
  for (const { key, size } of await storage.list()) {
    const name = KEY.exec(key)?.[1];
    if (name && !(size <= markSize)) names.push(name);
  }
  // By their names, which are random. So nothing here tells which came first.
  return names.sort();
}

/** What waits, in memory: the texts of the `lines` by name, how many `more` there are, and how many are `unreadable` and stay as they are. */
export async function fetchLines(storage, tell = () => {}) {
  const names = await waiting(storage);
  const now = names.slice(0, AT_ONCE);
  const lines = new Map();
  let unreadable = 0;
  let done = 0;
  await each(now, async (name) => {
    const text = await storage.get(name);
    tell((done += 1), now.length);
    if (text === null || isMark(text)) return;
    if (isLine(text)) lines.set(name, text);
    else unreadable += 1;
  });
  return { lines, unreadable, more: names.length - now.length };
}

/**
 * Finishes these lines, as many as it can. `seen` has the text that was looked at, by name, and `before` the names of which
 * nobody knows since an earlier try.
 * `done` are the names whose line is gone, `unsure` those of which nobody knows, and `problems` say why others are still there.
 */
export async function finishAll(seen, storage, before = new Set()) {
  const done = [];
  const unsure = [];
  const problems = new Set();
  await each(seen, async ([name, text]) => {
    try {
      await finish(name, text, storage, before.has(name));
      done.push(name);
    } catch (error) {
      if (error instanceof Unsure) unsure.push(name);
      else problems.add(inWords(error));
    }
  });
  return { done, unsure, problems: [...problems] };
}

/** A few at a time. Stops at the first that throws. */
async function each(items, work) {
  const left = [...items];
  await Promise.all(Array.from({ length: 6 }, async () => {
    try {
      while (left.length) await work(left.shift());
    } catch (error) {
      left.length = 0;
      throw error;
    }
  }));
}
