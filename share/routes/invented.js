// Routes that nobody made, to try the review with and to test it: along our own public trails, good ones and others.
import { createHash, generateKeyPairSync } from "node:crypto";
import { Plain } from "../plain.js";
import { compareRoute } from "./compare.js";
import { MemoryStorage } from "./rest.js";
import { AT, encode, lengthOf, routeIn, toStore } from "./route.js";
import { signRoute } from "./sign.js";

const hash = (text) => createHash("sha256").update(text).digest("hex");

/** A storage with them, and a key for only this run. */
export async function invent(features, trails) {
  const pair = generateKeyPairSync("ed25519");
  const signer = { key: "invented", privateKey: pair.privateKey.export({ format: "der", type: "pkcs8" }).toString("base64") };
  const keys = { invented: Buffer.from(pair.publicKey.export({ format: "jwk" }).x, "base64url").toString("base64") };
  const storage = new MemoryStorage();
  const along = function* () {
    for (const { geometry } of features) {
      for (const line of geometry.type === "LineString" ? [geometry.coordinates] : geometry.coordinates) {
        const places = line.map(([lon, lat]) => [Number(lat.toFixed(5)), Number(lon.toFixed(5))]).filter((place, index, all) => !index || place.join() !== all[index - 1].join());
        const length = Math.round(lengthOf(places));
        if (length > 1500 && length < 12_000 && places.length < 2000) yield { places, length };
      }
    }
  };
  /** Each with the routes that it lists. */
  const accounts = {};
  const used = new Set();
  const find = (isWanted) => {
    for (const walk of along()) {
      const line = encode(walk.places);
      if (used.has(line) || !isWanted(compareRoute({ line }, trails))) continue;
      used.add(line);
      return walk;
    }
    return null;
  };
  const isGood = (found) => found.isGood;
  /** With a shortcut through the woods. */
  const cut = (walk) => walk && { places: [...walk.places.slice(0, 2), ...walk.places.slice(-2)] };
  const wanted = [
    ["Evening loop", "one", find(isGood)],
    ["CALL 555-0100 FOR CHEAP BOOTS", "two", find(isGood)],
    ["Shortcut I found", "two", cut(find(isGood))],
    ["My favorite", "three", find((found) => found.closed.length && !found.off.length)],
    ["Around the lake", "three", find((found) => found.private.length && !found.off.length && !found.closed.length)],
    ["Long walk, one way", "one", find(isGood), "published"],
  ];
  for (const [name, who, walk, state] of wanted) {
    if (!walk) continue;
    const id = hash(name).slice(0, 32);
    let route;
    try {
      route = routeIn({ id, name, length: Math.round(lengthOf(walk.places)), line: encode(walk.places) });
    } catch {
      continue;
    }
    accounts[who] = { ...accounts[who], [id]: null };
    await storage.put(AT.account(hash(who)), JSON.stringify({ format: 1, sessions: [], routes: accounts[who], gone: [] }));
    await storage.put(AT.route(id), toStore(route, hash(who)));
    if (state !== "published") continue;
    await storage.put(AT.published(id), JSON.stringify({ format: 1, ...(await signRoute(route, signer)) }));
    await storage.put(AT.report(id, "danger"), '{"format":1}');
  }
  if (!storage.files.size) throw new Plain("There are no trails to make up routes from.");
  return { storage, signer, keys };
}
