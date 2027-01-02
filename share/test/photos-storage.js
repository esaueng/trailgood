// Invented photos straight in the storage, for the tests that need no service. There is no picture in any of them (jpeg.js).
import { createHash, randomBytes } from "node:crypto";
import { AT, toStore } from "../photos/photo.js";
import { AT as ROUTES } from "../routes/route.js";
import { jpeg } from "./jpeg.js";
import { Storage } from "./routes-storage.js";

export const ACCOUNT = "a".repeat(64);
export const shaOf = (bytes) => createHash("sha256").update(bytes).digest("hex");
export const newStores = () => ({ photos: new Storage(), routes: new Storage(), held: new Storage() });
/** Before each step of any of them. */
export const beforeEach = (stores, before = async () => {}) => Object.values(stores).forEach((storage) => (storage.before = before));
export const ownOf = (stores, account = ACCOUNT) => JSON.parse(stores.routes.files.get(ROUTES.account(account))?.saved ?? "null");
/** Changes an account, or makes it. */
export const setOwn = (stores, change, account = ACCOUNT) => {
  const before = ownOf(stores, account) ?? { format: 1, sessions: [], routes: {}, gone: [], photos: {}, gonePhotos: [] };
  stores.routes.set(ROUTES.account(account), JSON.stringify({ ...before, ...change(before) }));
};

export const fields = (more = {}) => ({ id: randomBytes(16).toString("hex"), trail: "aspen-trail", at: [44.7601, -85.7402], month: "2026-12", asked: 1, ...more });

let drawings = 0;
/** Another drawing each time. */
export const drawing = () => jpeg({ width: 1000 + ((drawings += 1) % 250), height: 700 + (drawings % 40) });

/** A photo that the account lists, with what the check said about it. Gives its ID. */
export function add(stores, { account = ACCOUNT, outcome = "person", open = [], more = {}, age = 0, approved = false, ...given } = {}) {
  const photo = fields(given);
  const { id } = photo;
  const [came, drawn] = [drawing(), drawing()];
  setOwn(stores, ({ photos = {} }) => ({ photos: { ...photos, [id]: null } }), account);
  stores.photos.set(AT.photo(id), toStore({ ...photo, sha256: shaOf(came) }, account), { age, customMetadata: { account } });
  if (!outcome || outcome === "waits") stores.photos.set(AT.received(id), came, { age, customMetadata: { account, sha256: shaOf(came) } });
  if (!outcome) return id;
  const sha256 = shaOf(drawn);
  stores.photos.set(AT.picture(id), drawn);
  const said = outcome === "person" || outcome === "fine" ? { open, sha256, bytes: drawn.length, ...sizeIn(drawn) } : {};
  stores.photos.set(AT.check(id), JSON.stringify({ format: 1, outcome, ...said, ...more }), { customMetadata: { outcome } });
  if (approved) stores.photos.set(AT.approved(id), JSON.stringify({ format: 1, sha256 }));
  return id;
}
const sizeIn = (bytes) => {
  const at = bytes.findIndex((byte, index) => byte === 0xff && bytes[index + 1] === 0xc0);
  return { width: bytes[at + 7] * 256 + bytes[at + 8], height: bytes[at + 5] * 256 + bytes[at + 6] };
};
export const report = (stores, id, reason) => stores.photos.set(AT.report(id, reason), '{"format":1}');
