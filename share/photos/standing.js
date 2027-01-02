// How each photo of an account stands (../README.md, "How a photo stands").
import { Unreadable } from "../routes/gone.js";
import { each, namesIn } from "../routes/route.js";
import { isThere, openReports } from "./gone.js";
import { AT, photosOf, PUBLISHED, reasonIn, reportsIn } from "./photo.js";

/** Undefined while there are no photos, and then nothing of them is read. */
export async function standingOf(env, own) {
  if (!isThere(env)) return undefined;
  const storage = env.PHOTOS_STORE;
  const mine = photosOf(own)?.photos;
  // Not none: the app would take it for that.
  if (!mine) throw new Unreadable("The photos of an account can't be read");
  const found = new Map(Object.keys(mine).map((id) => [id, null]));
  if (!found.size) return [];
  // Few at any time, as the timer carries them out.
  const refused = await namesIn(storage, "refused");
  const handed = await namesIn(storage, "handed");
  const reports = reportsIn(await namesIn(storage, "reports"));
  await each(found.keys(), async (id) => {
    const so = mine[id];
    if (so !== null && so !== PUBLISHED) return found.set(id, { id, state: "refused", reason: so });
    // Just decided: the timer wasn't there yet.
    if (handed.has(id)) return found.set(id, { id, state: "refused", reason: "other" });
    const mark = refused.has(id) && (await storage.get(AT.refused(id)));
    if (mark) return found.set(id, { id, state: "refused", reason: reasonIn(await mark.text()) });
    if (so === PUBLISHED) return found.set(id, { id, state: (await openReports(storage, id, reports.get(id))).length ? "hidden" : "published" });
    // One that is listed here but never came, as the sending was cut off. The app sends it again.
    if (await storage.head(AT.photo(id))) found.set(id, { id, state: "waiting" });
  });
  return [...found.values()].filter(Boolean);
}
