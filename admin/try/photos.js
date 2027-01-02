// Invented photos in the storages, as the service keeps them, for the tests and for `pnpm try`.
import { createHash } from "node:crypto";
import { hold, reportHeld } from "../../share/photos/held.js";
import { PHOTOS } from "../../share/photos/gone.js";
import { AT, entry, inOrder, toStore } from "../../share/photos/photo.js";
import { putList } from "../../share/routes/gone.js";
import { AT as ROUTES } from "../../share/routes/route.js";
import { draw, square } from "./pictures.js";

export const idOf = (number) => createHash("sha256").update(`photo ${number}`).digest("hex").slice(0, 32);
export const accountOf = (number) => createHash("sha256").update(`account ${number}`).digest("hex");

/** An account lists its photos, so two at once would forget one. */
let last = Promise.resolve();
const inTurn = (work) => (last = last.then(work, work));

/** Puts a photo there. Without `open` the check isn't done with it. `reports` are reasons, and make it a published one. */
export async function put({ photos, routes }, { number, account = 1, trail = "north", at = [44.5, -84.7], month = "2026-12", open, reports = [], isPublished = reports.length > 0, picture }) {
  const [id, own] = [idOf(number), accountOf(account)];
  const write = (key, what, customMetadata) => photos.put(key, typeof what === "object" && !(what instanceof Uint8Array) ? JSON.stringify({ format: 1, ...what }) : what, { customMetadata });
  const { bytes, width, height } = picture ?? (await draw("path"));
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  await inTurn(async () => {
    const there = await routes.get(ROUTES.account(own));
    const before = there ? await there.json() : { format: 1, sessions: [], routes: {}, gone: [], photos: {}, gonePhotos: [] };
    await routes.put(ROUTES.account(own), JSON.stringify({ ...before, photos: { ...before.photos, [id]: null } }));
  });
  await write(AT.photo(id), toStore({ trail, at, month, asked: 1, sha256 }, own), { account: own });
  if (!open) return { id, bytes, sha256 };
  await write(AT.picture(id), bytes);
  await write(AT.check(id), { outcome: "person", open, sha256, bytes: bytes.length, width, height }, { outcome: "person" });
  if (isPublished) await write(AT.approved(id), { sha256 });
  for (const reason of reports) await write(AT.report(id, reason), {});
  return { id, bytes, sha256, line: entry({ id, trail, at, month }, { sha256, bytes: bytes.length, width, height }) };
}

/** The list that hikers get, of what `put` gave. */
export const list = ({ photos }, all) => putList(photos, inOrder(all.map(({ line }) => line)), 0, {}, null, PHOTOS);

/** Makes what the check said unreadable. */
export const damage = ({ photos }, id) => photos.put(AT.check(id), "{", { customMetadata: { outcome: "person" } });

/** Puts one away, as the service does. Gives its name. Its picture is a gray square. */
export async function alert({ held }, { number, account = 50 + number, trail = "north", at = [44.5, -84.7], month = "2026-12", hasPicture = true, ...more }) {
  const id = idOf(number);
  const drawn = hasPicture ? await square() : undefined;
  await hold(held, { id, account: accountOf(account), trail, at, month, asked: 1, sha256: createHash("sha256").update(`came ${number}`).digest("hex"), ...more }, { drawn });
  return `${id}-${createHash("sha256").update(`came ${number}`).digest("hex")}`;
}

/** Each on a trail of ours, `{ id, lines }`. */
const INVENTED = [
  { thing: "hiker", account: 2, open: [], reports: ["person", "other"] },
  { thing: "sign", account: 3, open: [], reports: ["violence"] },
  { thing: "path", account: 4, open: ["child"], reports: ["intimate"] },
  { thing: "sign", account: 1, open: [], month: "2026-10" },
  { thing: "car", account: 2, open: ["plate", "trail"], month: "2026-11" },
  { thing: "bridge", account: 1, open: [], size: { width: 960, height: 1280, sky: "#d8b48f", leaves: "#8a5a2b" }, month: "2026-10" },
  { thing: "hiker", account: 5, open: ["sexual", "person"], month: "2026-07" },
  { thing: "path", account: 6, open: ["sexual", "child"], month: "2026-08" },
  { thing: "tree", account: 2, open: ["elsewhere"], month: "2025-05" },
  { thing: "path", account: 7 },
  ...["2026-12", "2026-10", "2026-10", "2026-07", "2026-11", "2026-12"].map((month, number) => ({ thing: ["bridge", "tree", "sign", "path", "car", "hiker"][number], account: 1 + number, open: [], month, isPublished: true })),
];

export async function seedPhotos(stores, trails) {
  const good = trails.filter(({ lines }) => lines[0].length > 20);
  const published = [];
  for (const [number, { thing, size, ...about }] of INVENTED.entries()) {
    // A few trails, each with more than one photo.
    const { id: trail, lines: [line] } = good[((number % 4) * 97) % good.length];
    const [lon, lat] = line[Math.floor(line.length * (0.2 + (number % 5) * 0.14))];
    const one = await put(stores, { number, trail, at: [lat, lon].map((degrees) => Number(degrees.toFixed(4))), ...about, picture: await draw(thing, size) });
    if (about.isPublished) published.push(one);
  }
  await list(stores, published);
  // One whose check is damaged. Hikers had it, and somebody reported it.
  const { id: broken } = await put(stores, { number: 30, account: 8, trail: good[0].id, open: [], reports: ["private"] });
  await damage(stores, broken);
  const ago = (hours) => new Date(Date.now() - hours * 3_600_000);
  const [{ id: trail }] = good;
  await alert(stores, { number: 20, trail, arrived: ago(31), because: { child: "unsure", sexual: "unsure" } });
  await alert(stores, { number: 21, trail, arrived: ago(5), because: { refused: true } });
  await reportHeld(stores, await alert(stores, { number: 22, trail, arrived: ago(200), because: { refused: true } }), "100000001");
  await alert(stores, { number: 24, trail, arrived: ago(3), because: { refused: true }, hasPicture: false });
  // One whose year is over.
  const old = await alert(stores, { number: 23, trail, arrived: ago(9_000), because: { child: "yes", sexual: "unsure" } });
  await reportHeld(stores, old, "100000000");
  await stores.held.put(`v1/${old}/settled.json`, JSON.stringify({ format: 1, number: "100000000", at: ago(8_790), until: ago(6) }));
  // One that broke off after its number was noted, and one that hikers reported.
  const cut = await alert(stores, { number: 25, trail, arrived: ago(4), because: { unanswered: true } });
  await stores.held.put(`v1/${cut}/settled.json`, JSON.stringify({ format: 1, number: "100000002", at: ago(1), until: ago(-8_760) }));
  await alert(stores, { number: 26, trail, arrived: ago(2), because: { child: "reported", reports: ["child"] } });
}
