// Photos that hikers offer to others (../README.md, "Photos for other hikers"). Only there while PHOTOS is "on" or "closed". Nobody else gets one before
// the check and a person have looked at it: that is for the timer (timer.js) and the review (review.js). Here they come in, and go.
import { say } from "../request.js";
import { answer, JSON_TYPE, NOTHING_YET, sent, session, tell } from "../routes/answer.js";
import { putList, takeOff } from "../routes/gone.js";
import { AT as ROUTES, idOf, isID, jsonOf, linesOf, numberOf, Refused } from "../routes/route.js";
import { ACCOUNT } from "../routes/service.js";
import { drop, editPhotos, forget, isFrom, mark, openReports, PHOTOS, takenBack, wasSent, without } from "./gone.js";
import { isOverdue, wasHeld } from "./held.js";
import { AT, GRAVE, PHOTO, photoIn, PUBLISHED, REPORTS, toStore, witnessed } from "./photo.js";
import { nameOf } from "./picture.js";

const ADDRESSES = {
  "/v1/photos": { GET: list, POST: send },
  "/v1/photos/take-back": { POST: takeBack },
  "/v1/photos/report": { POST: report },
  // Also there when routes are switched off.
  ...ACCOUNT,
};
const PICTURE = /^\/v1\/photos\/picture\/([0-9a-f]{32})$/;

/** The answer, or undefined when the address isn't one of these. */
export function sharing(request, path, env, context) {
  const id = PICTURE.exec(path)?.[1];
  // Many at once, for all regions of a phone. So they have a limit of their own.
  if (id) return answer(request, { GET: () => picture(env, id) }, env, context, (who) => (env.PICTURES ?? env.LIMIT).limit({ key: `picture ${who}` }));
  if (!Object.hasOwn(ADDRESSES, path)) return undefined;
  const methods = ADDRESSES[path];
  return answer(request, methods, env, context, (who, method) => env.LIMIT.limit({ key: methods[method] === list ? `photos ${who}` : who }));
}

/** An empty list, for while it is closed. It says so, as it isn't the whole one once it is open again. */
async function emptied(storage) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(AT.list);
    if (there?.customMetadata?.closed) return there;
    const before = there ? numberOf(await there.text()) : 0;
    await putList(storage, [], before, { ...there?.customMetadata, closed: "yes" }, there, PHOTOS);
  }
  throw new Error("Too many at once");
}

async function list(_, env) {
  const isClosed = env.PHOTOS === "closed";
  const there = await (isClosed ? emptied(env.PHOTOS_STORE) : env.PHOTOS_STORE.get(AT.list));
  const { unfinished, closed } = there?.customMetadata ?? {};
  // Not an empty one, or one that lacks some: phones would take it for the newest, and throw away what they have.
  return there && (isClosed || !(unfinished || closed)) ? say(200, JSON_TYPE, there.body) : say(503);
}

/** Which photos are on the list, as of the version with this ETag. It is public, and the same for everybody, so it can stay in memory. */
let known = { etag: "", ids: new Set() };
/** Asks the storage each time, but reads the list only when it is another one. */
async function isOnList(storage, id) {
  const there = await storage.get(AT.list, { onlyIf: { etagDoesNotMatch: known.etag } });
  if (!there) return false;
  if (there.body && there.etag !== known.etag) {
    const ids = new Set(linesOf(await there.text()).map(idOf));
    known = { etag: there.etag, ids };
    return ids.has(id);
  }
  return known.ids.has(id);
}

async function picture(env, id) {
  const storage = env.PHOTOS_STORE;
  if (env.PHOTOS !== "on" || !(await isOnList(storage, id))) return say(404);
  // Just the picture that a person has said yes to. Being on the list isn't enough, should there ever be another one in its place.
  const [there, yes] = await Promise.all([storage.get(AT.picture(id)), storage.get(AT.approved(id))]);
  if (!there || !yes) return say(404);
  const bytes = new Uint8Array(await there.arrayBuffer());
  if (jsonOf(await yes.text())?.sha256 !== (await nameOf(bytes))) return say(404);
  return say(200, { "Content-Type": "image/jpeg", "Content-Length": String(bytes.length) }, bytes);
}

/**
 * The picture first, and then the photo. So where a photo is, its picture is or was. Whoever has the ID already keeps it, also from a try that was cut
 * off, and nobody ever writes over a picture: another one may just be coming under the same ID. The timer takes away what is left over.
 */
async function bring(storage, id, account, picture, sha) {
  if (await storage.put(AT.received(id), picture, { onlyIf: NOTHING_YET, customMetadata: { account, sha256: sha } })) return true;
  const there = (await storage.head(AT.received(id)))?.customMetadata;
  return there?.account === account && there.sha256 === sha;
}

async function send(request, env) {
  if (env.PHOTOS !== "on") throw new Refused(503);
  const { ROUTES: routes, PHOTOS_STORE: storage } = env;
  const { account, name } = await session(request, env);
  // Nobody has looked at a held photo for too long, or nobody can tell. Then no others come in. What is sent here isn't even read.
  if (await isOverdue(env.HELD)) throw new Refused(503);
  const { photo, picture } = await photoIn(await sent(request, PHOTO.body), Date.now());
  const { id } = photo;
  if (await routes.head(ROUTES.blocked(account))) throw new Refused(403, "blocked");
  const text = toStore(photo, account);
  const isSame = async () => {
    const there = await storage.get(AT.photo(id));
    return there && (await there.text()) === text;
  };
  const wasThere = await isSame();
  if (wasThere === false) throw new Refused(409, "taken");
  // It is just being deleted, as when the account was blocked a moment ago. What is left of it would count for this one, or take it along.
  const check = await storage.head(AT.check(id));
  const isGoing = check && (!wasThere || check.customMetadata?.closed === "yes");
  // One that had this ID was held. Nothing says whose it was, and what was settled about that one may not count for another.
  const isTaken = !wasThere && (await wasHeld(env.HELD, id));
  // First the account, as what it doesn't know of couldn't be taken back.
  let isDecided = false;
  let isListed = false;
  const signedOut = () => {
    throw new Refused(401, "signIn");
  };
  await editPhotos(env, account, ({ photos, gonePhotos }, { sessions }) => {
    if (!sessions.includes(name)) signedOut();
    if (gonePhotos.includes(id)) throw new Refused(410, "takenBack");
    const isKnown = Object.hasOwn(photos, id);
    isDecided = isKnown && photos[id] !== null;
    isListed = isKnown && (!isDecided || photos[id] === PUBLISHED);
    if (isKnown && !isListed) return undefined;
    if (isTaken) return isKnown ? { photos: without(photos, [id]) } : undefined;
    // A photo comes after its account. So one that is there and isn't listed was forgotten, and goes, whoever is at that now.
    if (isGoing || (wasThere && !isKnown)) throw new Refused(503);
    if (isKnown) return undefined;
    const waiting = Object.values(photos).filter((so) => so === null).length;
    if (Object.keys(photos).length >= PHOTO.photos || waiting >= PHOTO.waiting) throw new Refused(409, "tooMany");
    return { photos: { ...photos, [id]: null } };
  }, signedOut);
  // It stays, unless it was settled meanwhile that it goes. Whoever is about to settle that finds out that it was sent again, and looks once more.
  if (wasThere && isListed && !(await wasSent(storage, id))) throw new Refused(503);
  // Somebody has looked at it since. The app hears about that from the account.
  if (wasThere || isDecided) return tell(200);
  if (isTaken) throw new Refused(409, "taken");

  const isStored = (await bring(storage, id, account, picture, photo.sha256)) && (await storage.put(AT.photo(id), text, { onlyIf: NOTHING_YET, customMetadata: { account } }));
  if (!isStored) {
    if (await isSame()) {
      if (!(await wasSent(storage, id))) throw new Refused(503);
      return tell(200);
    }
    // Not when this account is sending it at the same time, with another picture. That one counts.
    const theirs = [await storage.head(AT.received(id)), await storage.head(AT.photo(id))];
    if (!theirs.some((there) => there?.customMetadata?.account === account)) await editPhotos(env, account, ({ photos }) => ({ photos: without(photos, [id]) }));
    throw new Refused(409, "taken");
  }
  // Left over from a try long ago, and the timer has just taken it away.
  await bring(storage, id, account, picture, photo.sha256);

  // Somebody can have settled just before it came that what was left under this ID goes. Then it goes too. From here on they see that it is there.
  const isKept = await wasSent(storage, id);
  // It was taken back, or the account deleted, while this was under way.
  const now = await routes.get(ROUTES.account(account));
  const own = now && JSON.parse(await now.text());
  if (!own || own.deleting || !Object.hasOwn(own.photos ?? {}, id)) {
    // Like any other, as the check may look at it already.
    await drop(env, [id], { isSo: isFrom(storage, account) });
    if (!own || own.deleting) throw new Refused(401, "signIn");
    // Else it was blocked meanwhile.
    throw own.gonePhotos?.includes(id) ? new Refused(410, "takenBack") : new Refused(503);
  }
  if (!isKept) {
    await drop(env, [id]);
    await editPhotos(env, account, ({ photos }) => (photos[id] === null ? { photos: without(photos, [id]) } : undefined));
    throw new Refused(503);
  }
  return tell(201);
}

async function takeBack(request, env) {
  const storage = env.PHOTOS_STORE;
  const { account, name } = await session(request, env);
  const { id } = await sent(request);
  if (!isID(id)) throw new Refused(400, "unreadable");
  const there = await storage.head(AT.photo(id));
  if (there && there.customMetadata?.account !== account) throw new Refused(403, "notYours");
  let isKnown = Boolean(there);
  // From here on it is taken back, whatever happens: once the account has forgotten it, nobody else would know.
  await mark(storage, id, account, there?.version);
  const signedOut = () => {
    throw new Refused(401, "signIn");
  };
  try {
    await editPhotos(env, account, (mine, { sessions }) => {
      // Not in a new account of the same person either.
      if (!sessions.includes(name)) signedOut();
      isKnown ||= Object.hasOwn(mine.photos, id) || mine.gonePhotos.includes(id);
      return takenBack(mine, [id]);
    }, signedOut);
  } catch (error) {
    // The account is being deleted, and its photos with it.
    if (error instanceof Refused) await storage.delete(AT.going(id));
    throw error;
  }
  // One that never came has left nothing. Else all of it again, also when an earlier try was cut off.
  await (isKnown ? forget(env, [id], account) : storage.delete(AT.going(id)));
  return say(204);
}

/** Whether others could have got it: a person has said yes. */
const wasShown = async (storage, id) => Boolean(await storage.head(AT.approved(id)));

async function report(request, { PHOTOS_STORE: storage }) {
  const { id, reason: word } = await sent(request);
  if (!isID(id) || typeof word !== "string") throw new Refused(400, "unreadable");
  const reason = REPORTS.includes(word) ? word : "other";
  // Nothing for what nobody else has, or anybody could fill the storage. And nothing when a person has looked at just that and left the photo.
  if (!(await wasShown(storage, id)) || !(await openReports(storage, id, [reason])).length) return say(204);
  let what = '{"format":1}';
  // Somebody may be about to delete it, and have looked for reports already. So this has the picture with it, if it can be evidence.
  if (GRAVE.includes(reason) && !(await storage.head(AT.report(id, reason)))) {
    const witness = await witnessed(storage, id);
    // It is gone, and with it all that could be reported.
    if (!witness) return say(204);
    what = witness.text;
  }
  const isNew = await storage.put(AT.report(id, reason), what, { onlyIf: NOTHING_YET });
  // Once more when an earlier try was cut off, but not for each that comes after it.
  if (isNew || (await isOnList(storage, id))) await takeOff(storage, new Set([id]), PHOTOS);
  return say(204);
}
