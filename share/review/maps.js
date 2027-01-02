// Our trails and the base maps, from the app's own server or from the cache on this computer. Only whole files of a region are
// ever fetched: a tile or a part of a file would tell the server where a line is.
import { createHash, createPublicKey, verify } from "node:crypto";
import { mkdir, open, readdir, readFile, rename, rm, stat, writeFile } from "node:fs/promises";
import { promisify } from "node:util";
import { gunzip } from "node:zlib";
import { Plain } from "../plain.js";
import { contentOf, damaged, isFile, KEYS, RegionMaps } from "./regions.js";

export { isIn, KEYS } from "./regions.js";

const SERVER = "https://data.trailgood.app/app-files/";
const INDEX = "index-1.json";
/** Bytes. */
const LARGEST = { index: 2 << 20, trails: 300 << 20 };

/** What is in a signed index. Nothing in it is looked at before one of `keys` has signed for all of it. */
export function readIndex(signed, keys = KEYS) {
  let envelope;
  try {
    envelope = JSON.parse(signed);
  } catch {
    throw damaged();
  }
  const payload = Buffer.from(String(envelope?.payload), "base64");
  const isSigned = Array.isArray(envelope?.signatures) && envelope.signatures.some((one) => {
    if (typeof one?.key !== "string" || !Object.hasOwn(keys, one.key) || typeof one.ed25519 !== "string") return false;
    const x = Buffer.from(keys[one.key], "base64").toString("base64url");
    const key = createPublicKey({ key: { kty: "OKP", crv: "Ed25519", x }, format: "jwk" });
    return verify(null, payload, key, Buffer.from(one.ed25519, "base64"));
  });
  if (!isSigned) throw new Plain("The list of maps isn't signed by TrailGood, so nothing of it is used.");
  return contentOf(payload);
}

export class Maps extends RegionMaps {
  #folder;
  #server;
  #keys;

  /**
   * @param {object} setup
   * @param {string} setup.folder The cache.
   * @param {string} [setup.server] For tests, as `keys`.
   */
  constructor({ folder, server = SERVER, keys = KEYS }) {
    super();
    this.#folder = folder;
    this.#server = server;
    this.#keys = keys;
  }

  #path = (name) => `${this.#folder}/${name}`;

  /** Reads the newest index, or without a connection the one from last time. */
  async open() {
    await mkdir(this.#folder, { recursive: true });
    // What was left when a download was cut off long ago. Another one may be under way.
    for (const name of await readdir(this.#folder)) {
      if (name.endsWith(".part") && Date.now() - (await stat(this.#path(name))).mtimeMs > 3_600_000) await rm(this.#path(name), { force: true });
    }
    const kept = await readFile(this.#path(INDEX), "utf8").then((text) => readIndex(text, this.#keys)).catch(() => null);
    let text = null;
    try {
      const answer = await fetch(this.#server + INDEX, { redirect: "error", cache: "no-store", signal: AbortSignal.timeout(15_000) });
      if (answer.ok) text = await limited(answer, LARGEST.index);
    } catch {
      // No connection.
    }
    this.offline = text === null;
    if (text === null) {
      if (!kept) throw new Plain("The maps aren't on this computer yet, and the server doesn't answer.");
      this.index = kept;
      return;
    }
    const index = readIndex(text, this.#keys);
    // Never back to an older edition.
    this.index = kept && kept.edition > index.edition ? kept : index;
    if (this.index === index) await writeFile(this.#path(INDEX), text);
  }

  /** The path of a file of the index, once it is here and is what the index says. */
  async #file({ name, bytes, sha256 }, what) {
    const path = this.#path(name);
    if (await isRight(path, bytes, sha256)) return path;
    const part = `${path}.${process.pid}.part`;
    const hash = createHash("sha256");
    let size = 0;
    try {
      const answer = await fetch(this.#server + name, { redirect: "error", signal: AbortSignal.timeout(1_800_000) }).catch(() => null);
      if (!answer?.ok) throw new Plain(`${what} isn't on this computer, and the server doesn't have it for us now.`);
      const file = await open(part, "w");
      try {
        for await (const chunk of answer.body) {
          size += chunk.length;
          if (size > bytes) break;
          hash.update(chunk);
          await file.write(chunk);
          this.tell(`Getting ${what[0].toLowerCase()}${what.slice(1)}: ${Math.floor(size / 1e6)} of ${Math.ceil(bytes / 1e6)} MB`);
        }
      } catch {
        throw new Plain(`The connection was lost while getting ${what[0].toLowerCase()}${what.slice(1)}.`);
      } finally {
        await file.close();
      }
      if (size !== bytes || hash.digest("hex") !== sha256) throw new Plain(`${what} came damaged, so it isn't used.`);
      await rename(part, path);
    } finally {
      await rm(part, { force: true });
    }
    // The ones it replaces. Their names differ only in the hash.
    const kind = /^(.+)-[0-9a-f]{16}(\..+)$/.exec(name);
    for (const old of kind ? await readdir(this.#folder) : []) {
      if (old !== name && old.replace(/-[0-9a-f]{16}\./, "-.") === `${kind[1]}-${kind[2]}`) await rm(this.#path(old), { force: true });
    }
    return path;
  }

  async attribution() {
    return readFile(await this.#file(this.index.attribution, "The list of sources"), "utf8");
  }

  /** Of every region, so that nobody can tell from what is fetched where lines are. */
  async trailsOf(region) {
    return promisify(gunzip)(await readFile(await this.#file(region.trails, `The trails of ${region.name}`)), { maxOutputLength: LARGEST.trails });
  }

  async closuresFile() {
    if (!isFile(this.index.closures)) throw damaged();
    return promisify(gunzip)(await readFile(await this.#file(this.index.closures, "The list of closures")), { maxOutputLength: LARGEST.trails });
  }

  async source(region) {
    const file = await open(await this.#file(region.basemap, `The map of ${region.name}`));
    return {
      read: async (offset, length) => {
        const data = new Uint8Array(length);
        const { bytesRead } = await file.read(data, 0, length, offset);
        return data.buffer.slice(0, bytesRead);
      },
      close: () => file.close(),
    };
  }
}

async function isRight(path, bytes, sha256) {
  let file;
  try {
    file = await open(path);
    if ((await file.stat()).size !== bytes) return false;
    const hash = createHash("sha256");
    for await (const chunk of file.createReadStream({ autoClose: false })) hash.update(chunk);
    return hash.digest("hex") === sha256;
  } catch {
    return false;
  } finally {
    await file?.close();
  }
}

async function limited(answer, most) {
  const parts = [];
  let size = 0;
  for await (const part of answer.body) {
    size += part.length;
    if (size > most) throw damaged();
    parts.push(part);
  }
  return Buffer.concat(parts).toString("utf8");
}
