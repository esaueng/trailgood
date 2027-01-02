// What the Worker does every five minutes (../README.md, "The timer"): it carries out what was decided, makes the list that phones get, and has the check
// look at what waits. Each part can be cut off anywhere. There is only ever one turn at a time, as what one has listed would be wrong once another one has
// freed an ID (`begin`). But what hikers and the review do goes on meanwhile.
import { finishAccounts, putList, sameAs, turned, Unreadable } from "../routes/gone.js";
import { AT as ROUTES, each, idOf, inFolder, jsonOf, linesOf, namesIn, numberOf, random, storedAccount } from "../routes/route.js";
import { QUESTIONS_AND_TRAIL } from "./form.js";
import { close, drop, editPhotos, finish, isThere, leaving, openReports, PHOTOS, putCheck, remove, without } from "./gone.js";
import { hold, isOverdue, tidyHeld } from "./held.js";
import { AT, entry, inOrder, isAsked, isBusy, isForPeople, OWN, PHOTO, photosOf, PUBLISHED, reasonIn, REASONS, reportsIn, storedCheck, storedPhoto } from "./photo.js";
import { faultOf, nameOf, sizeOf } from "./picture.js";

/** So many a turn. The rest comes the next time. */
const AT_ONCE = 100;
/** ms. What came without its photo is left over after so long. Sending takes seconds. */
const LATE = 3_600_000;

/** How the check is asked. */
const CHECKS = {
  // Photos in a turn, and at the same time.
  most: 20,
  atOnce: 3,
  // ms. None is begun after so long, and none takes longer than that. So a turn is over before the next one would begin, and that one isn't left out.
  latest: 150_000,
  patience: 120_000,
};
/** Then no other photo would fare better now: the check is switched off, or there is no money or no way in. */
const ENOUGH = ["off", "limit", "closed", "unanswered"];
/** The check was asked, and nobody knows what it would have said. */
class Unanswered extends Error {}
/** ms. R2 writes the same file once a second. */
const PAUSE = 1100;

/**
 * ms. For so long a turn belongs to whoever began it. Cloudflare stops one after 15 minutes
 * (https://developers.cloudflare.com/workers/platform/limits/, "Duration" of Cron Triggers), and the rest is for clocks that differ. So a turn that
 * still runs never loses it, and after one that was cut off the next one begins 20 minutes after that at the latest.
 */
export const LEASE = 18 * 60_000;
const wait = (pause) => new Promise((done) => setTimeout(done, pause));

/**
 * One turn, if there is no other. Whatever doesn't work now is there the next time too, and nobody hears of it. An ID is freed last: until then
 * nothing else can come under it, so all that the turn has listed is still about the same photo.
 */
export async function turn(env, { pause = PAUSE } = {}) {
  if (!isThere(env)) return;
  const storage = env.PHOTOS_STORE;
  const mine = await begin(storage).catch(() => null);
  if (!mine) return;
  let over;
  for (const work of [async () => (over = await renew(env)), () => look(env, pause), () => tidyHeld(env.HELD)]) await work().catch(() => {});
  if (over) await free(storage, over).catch(() => {});
  await end(storage, mine, pause);
}

/**
 * Takes the turn. R2 writes the file only if it is still as it was read, so only one can. Null when another one has it. One that can't be read counts as
 * taken, and how old it is says R2 and not the file. So that runs out too.
 */
async function begin(storage) {
  const there = await storage.get(AT.turn);
  if (there) {
    const said = jsonOf(await there.text());
    const isFree = said?.format === 1 && said.by === undefined;
    if (!isFree && Date.now() - there.uploaded.getTime() <= LEASE) return null;
  }
  return storage.put(AT.turn, JSON.stringify({ format: 1, by: random(8) }), { onlyIf: sameAs(there) });
}

/** Gives the turn back, if it is still the same one. A short one has to wait for that, as R2 writes the same file once a second. */
async function end(storage, mine, pause) {
  for (let tries = 0; tries < 3; tries += 1) {
    try {
      await storage.put(AT.turn, '{"format":1}', { onlyIf: sameAs(mine) });
      return;
    } catch {
      await wait(pause);
    }
  }
}

/**
 * Frees IDs whose photo is long gone. A request can be at one of them at this very moment. So it is only marked now, if nobody has closed it anew since,
 * and after that nobody touches it. Those that the turn found marked already go.
 */
async function free(storage, { ended, freed }) {
  await each(ended.slice(0, 5 * AT_ONCE), async (id) => {
    const there = await storage.get(AT.check(id));
    if (there && isLongAgo(there.uploaded)) await putCheck(storage, id, { outcome: "waits", closed: true, freed: true }, there).catch(() => {});
  });
  await remove(storage, freed.map(AT.check));
}
const isLongAgo = (uploaded) => Date.now() - uploaded.getTime() > OWN;

/** Makes the list, once everything is carried out that was decided. It is only written when something changed. Gives which IDs can be freed (`free`). */
async function renew(env) {
  const storage = env.PHOTOS_STORE;
  const isClosed = env.PHOTOS !== "on";
  const damaged = [...(await finishAccounts(env.ROUTES, leaving(env))), ...(await finish(env))];
  let over;
  for (let again = 0; again < 3; again += 1) {
    // Before anything else is looked at. So if somebody takes a photo off it meanwhile, it can't be written, and all is looked at again.
    const there = await storage.get(AT.list);
    if (!there) {
      // Nobody gets it before it is whole.
      await putList(storage, [], 0, { unfinished: "yes" }, null, PHOTOS);
      continue;
    }
    const [text, state] = [await there.text(), there.customMetadata ?? {}];
    const lines = linesOf(text);
    const { next, isAll, unreadable, ...rest } = await sweep(env, lines, isClosed);
    over = rest;
    const count = new Set([...damaged, ...unreadable]).size;
    const isWhole = !(state.unfinished || state.closed) || isAll;
    const after = { ...(isClosed ? { closed: "yes" } : !isWhole && { unfinished: "yes" }), ...(count && { unreadable: String(count) }) };
    const isSame = next.join() === lines.join() && ["closed", "unfinished", "unreadable"].every((word) => state[word] === after[word]);
    if (isSame || (await putList(storage, next, numberOf(text), after, there, PHOTOS))) break;
  }
  return over;
}

/** By something that several photos can have in common. */
function grouped(ids, by) {
  const groups = new Map();
  for (const id of ids) groups.set(by(id), [...(groups.get(by(id)) ?? []), id]);
  return groups;
}

/**
 * Carries out what was decided, and takes away what is left over. Gives the lines of the new list, whether that is all of them, and what can't be read.
 * That is left out and stays as it is: it may never keep the others from the hikers. And which IDs can be freed: those that have `ended`, and those that
 * are `freed` but for the file that says so.
 */
async function sweep(env, lines, isClosed) {
  const { ROUTES: routes, PHOTOS_STORE: storage } = env;
  const withMore = { include: ["customMetadata"] };
  // In this order: what is about a photo is made after it, and a photo after its account. Only the picture as it came is there before. So what isn't
  // there when its turn comes is gone.
  const [approved, refused, handed, kept] = [await namesIn(storage, "approved"), await namesIn(storage, "refused"), await namesIn(storage, "handed"), await namesIn(storage, "kept")];
  const reports = reportsIn(await namesIn(storage, "reports"));
  const received = new Map();
  for await (const [id, { uploaded }] of inFolder(storage, "received", {}, ".jpg")) received.set(id, uploaded);
  const pictures = await namesIn(storage, "pictures", ".jpg");
  const checks = new Map();
  for await (const [id, { customMetadata, uploaded }] of inFolder(storage, "checks", withMore)) checks.set(id, { ...customMetadata, uploaded });
  const photos = new Map();
  for await (const [id, { customMetadata, version, uploaded }] of inFolder(storage, "photos", withMore)) photos.set(id, { account: customMetadata?.account, version, uploaded });
  const there = new Set(photos.keys());
  const going = new Set();
  const marks = new Set();
  for await (const [id, { customMetadata }] of inFolder(storage, "going", withMore)) {
    marks.add(id);
    if (customMetadata?.version === photos.get(id)?.version) going.add(id);
  }
  const accounts = await namesIn(routes, "accounts");
  const blocked = await namesIn(routes, "blocked");

  const unreadable = new Set();
  // Whoever mends a file by hand may leave out the metadata. The same is in the file.
  await each([...checks].filter(([, { outcome }]) => !outcome), async ([id]) => {
    const text = await (await storage.get(AT.check(id)))?.text();
    const check = text === undefined ? undefined : storedCheck(text);
    checks.set(id, { outcome: text === undefined ? "waits" : (check?.outcome ?? "unreadable"), at: check?.at, closed: check?.closed, freed: check?.freed, uploaded: checks.get(id).uploaded });
    if (checks.get(id).outcome === "unreadable" && there.has(id)) unreadable.add(AT.check(id));
  });
  await each([...photos].filter(([, { account }]) => !account), async ([id, photo]) => {
    const text = await (await storage.get(AT.photo(id)))?.text();
    photo.account = text && storedPhoto(text, id)?.account;
    if (photo.account || text === undefined) return;
    unreadable.add(AT.photo(id));
    photos.delete(id);
  });
  const outcomeOf = (id) => checks.get(id)?.outcome ?? "waits";
  /** What has to do with an account that can't be read isn't done to it, and that is said. */
  const editIfReadable = async (account, change) => {
    try {
      return { mine: await editPhotos(env, account, change) };
    } catch (error) {
      if (!(error instanceof Unreadable)) throw error;
      unreadable.add(ROUTES.account(account));
      return { isUnreadable: true };
    }
  };

  // What isn't used: the account gets to know why, then the photo goes, and last what says so. Cut off in between, all of it is done again.
  const isLost = (id) => !received.has(id) && !pictures.has(id);
  const isOld = (id) => Date.now() - photos.get(id).uploaded.getTime() > PHOTO.patience;
  // Somebody had the check look at it, and nobody knows what it said. It isn't asked again, as it may have refused, and the photo is put away (`close` in gone.js).
  const wasCutOff = (id) => isAsked({ outcome: outcomeOf(id), at: checks.get(id)?.at });
  const ends = [...photos.keys()].filter((id) => {
    if (going.has(id)) return false;
    if (refused.has(id) || handed.has(id) || ["refused", "held"].includes(outcomeOf(id))) return true;
    if (outcomeOf(id) !== "waits" || isBusy(checks.get(id)?.at)) return false;
    return wasCutOff(id) || isOld(id) || isLost(id);
  });
  const reasons = new Map();
  await each(ends.slice(0, AT_ONCE), async (id) => {
    if (handed.has(id)) return reasons.set(id, "other");
    const mark = refused.has(id) && (await storage.get(AT.refused(id)));
    if (mark) return reasons.set(id, reasonIn(await mark.text()));
    if (outcomeOf(id) === "refused") return reasons.set(id, storedCheck((await (await storage.get(AT.check(id)))?.text()) ?? "")?.reason ?? "other");
    // It may just have come.
    if (outcomeOf(id) === "waits" && !isOld(id) && !wasCutOff(id) && ((await storage.head(AT.received(id))) || (await storage.head(AT.picture(id))))) return undefined;
    return reasons.set(id, "other");
  });
  await each(grouped(reasons.keys(), (id) => photos.get(id).account), ([account, ids]) =>
    editIfReadable(account, (mine) => {
      const own = ids.filter((id) => Object.hasOwn(mine.photos, id));
      return own.length ? { photos: { ...mine.photos, ...Object.fromEntries(own.map((id) => [id, reasons.get(id)])) } } : undefined;
    }));
  await drop(env, [...reasons.keys()]);
  for (const id of ends) photos.delete(id);

  const gone = new Set();
  const mine = [...photos.keys()].filter((id) => !going.has(id));
  const goes = [];
  for (const id of mine) {
    const { account } = photos.get(id);
    if (!accounts.has(account)) gone.add(id);
    else if (blocked.has(account) || checks.get(id)?.closed) goes.push(id);
  }
  // Blocked: first it is settled that they go, only while it is still blocked, and then the account forgets them. Also when that was cut off. It can have
  // been unblocked since, and have sent one again.
  const stays = new Set();
  await each([...grouped(goes, (id) => photos.get(id).account)].slice(0, AT_ONCE), async ([account, ids]) => {
    const closed = [];
    await each(ids, async (id) => {
      const isSettled = await close(storage, id, () => routes.head(ROUTES.blocked(account))).catch(() => null);
      if (isSettled) closed.push(id);
      else if (isSettled === undefined) stays.add(id);
    });
    // Nobody says to the hiker that one is there which goes. But why one was refused stays.
    await editIfReadable(account, ({ photos: own }) => {
      const over = closed.filter((id) => own[id] === null || own[id] === PUBLISHED);
      return over.length ? { photos: without(own, over) } : undefined;
    });
    for (const id of closed) gone.add(id);
  });
  for (const id of goes) if (!stays.has(id)) photos.delete(id);

  // What others may see: the check is done, a person has said yes or nobody has to, and nobody has reported it since.
  const hidden = new Set();
  await each([...reports].filter(([id]) => photos.has(id)), async ([id, reasons]) => {
    if (!(await openReports(storage, id, reasons)).length) return;
    hidden.add(id);
    const mark = kept.has(id) && (await storage.get(AT.kept(id)));
    if (mark && !Array.isArray(jsonOf(await mark.text())?.reasons)) unreadable.add(AT.kept(id));
  });
  const isShown = (id) => !isClosed && photos.has(id) && !gone.has(id) && !going.has(id) && !hidden.has(id) && (outcomeOf(id) === "fine" || (outcomeOf(id) === "person" && approved.has(id)));
  const have = new Set(lines.map(idOf));
  const missing = turned([...photos.keys()].filter((id) => isShown(id) && !have.has(id)));
  const added = missing.slice(0, AT_ONCE);

  // What its account doesn't list goes. First those that would come onto the list now, as none does without this look. Then as many others as there is
  // room for. When the account can't be read, the photo stays: one damaged file may not take away what was approved.
  const byAccount = grouped([...photos.keys()].filter((id) => !gone.has(id) && !going.has(id)), (id) => photos.get(id).account);
  const first = new Set(added.map((id) => photos.get(id).account));
  await each([...first, ...turned([...byAccount.keys()].filter((account) => !first.has(account)))].slice(0, AT_ONCE), async (account) => {
    const text = await (await routes.get(ROUTES.account(account)))?.text();
    const own = text === undefined ? {} : storedAccount(text);
    const listed = own && photosOf(own)?.photos;
    if (!listed) return unreadable.add(ROUTES.account(account));
    // Or the hiker was told that it isn't used.
    for (const id of byAccount.get(account) ?? []) if (!Object.hasOwn(listed, id) || (listed[id] !== null && listed[id] !== PUBLISHED)) gone.add(id);
  });
  await drop(env, [...gone].slice(0, 5 * AT_ONCE));

  // What is left over of photos that are gone, with what was reported or handed over at the last moment. What is being taken back is finished elsewhere
  // (gone.js). One can have been sent since under such an ID, and then it stays. The check keeps the ID until it is old enough.
  const isStray = (id) => !there.has(id) && !marks.has(id);
  const late = [...received].filter(([id, uploaded]) => checks.get(id)?.closed || Date.now() - uploaded.getTime() > LATE).map(([id]) => id);
  const open = [...checks].filter(([, { closed }]) => !closed).map(([id]) => id);
  const strays = new Set([...approved, ...refused, ...handed, ...kept, ...reports.keys(), ...pictures, ...late, ...open].filter(isStray));
  await drop(env, [...strays].slice(0, 5 * AT_ONCE), { isSo: async (id) => !(await storage.head(AT.photo(id))) });
  const ended = [...checks].filter(([id, { closed, freed, uploaded }]) => closed && !freed && isStray(id) && !strays.has(id) && isLongAgo(uploaded)).map(([id]) => id);
  const freed = [...checks].filter(([id, check]) => check.freed && !there.has(id)).map(([id]) => id);
  await remove(storage, [...received.keys()].filter((id) => there.has(id) && isForPeople(outcomeOf(id))).map(AT.received));

  const fresh = new Map();
  await each(added.filter(isShown), async (id) => {
    const line = await lineOf(storage, id, unreadable);
    if (line) fresh.set(id, line);
  });
  // The hiker hears that it is there. What the account has forgotten just now isn't shown, and nothing new from one that can't be read: nobody knows then.
  await each(grouped(fresh.keys(), (id) => photos.get(id).account), async ([account, ids]) => {
    const { isUnreadable, mine } = await editIfReadable(account, ({ photos: own }) => {
      const news = ids.filter((id) => own[id] === null);
      return news.length ? { photos: { ...own, ...Object.fromEntries(news.map((id) => [id, PUBLISHED])) } } : undefined;
    });
    for (const id of ids) if (isUnreadable || mine?.photos[id] !== PUBLISHED) fresh.delete(id);
  });
  return { next: inOrder([...lines.filter((line) => isShown(idOf(line))), ...fresh.values()]), isAll: missing.length <= AT_ONCE, unreadable, ended, freed };
}

/** The line of a photo for the list. Undefined when something of it can't be read, or a person has said yes to another picture. */
async function lineOf(storage, id, unreadable) {
  const files = [];
  for (const key of [AT.photo(id), AT.check(id), AT.picture(id), AT.approved(id)]) files.push(await storage.get(key));
  const [photoFile, checkFile, picture, yes] = files;
  const bytes = picture && new Uint8Array(await picture.arrayBuffer());
  const [photo, check, approved] = [photoFile && storedPhoto(await photoFile.text(), id), checkFile && storedCheck(await checkFile.text()), yes && jsonOf(await yes.text())];
  // It has just gone.
  if (!photoFile || !checkFile) return undefined;
  const no = (key) => void unreadable.add(key);
  if (!photo) return no(AT.photo(id));
  if (!check || !isForPeople(check.outcome)) return no(AT.check(id));
  if (check.outcome === "person") {
    if (!yes) return undefined;
    if (typeof approved?.sha256 !== "string") return no(AT.approved(id));
    // Such as from one that had the same ID. It waits again.
    if (approved.sha256 !== check.sha256) return void (await storage.delete(AT.approved(id)));
  }
  if (!bytes || (await nameOf(bytes)) !== check.sha256) return no(AT.picture(id));
  return entry(photo, check);
}

/** Has the check look at what waits. Those come first that nobody has looked at for the longest time. */
async function look(env, pause) {
  // Nothing is sent to anybody while it is closed, or while a held photo has waited too long for a person. Nor when nobody can tell: then this throws.
  if (env.PHOTOS !== "on" || !env.CHECK || (await isOverdue(env.HELD))) return;
  const begin = Date.now();
  const storage = env.PHOTOS_STORE;
  const checks = new Map();
  for await (const [id, { customMetadata, uploaded }] of inFolder(storage, "checks", { include: ["customMetadata"] })) checks.set(id, { ...customMetadata, uploaded });
  const waiting = [];
  // A picture is in there just as long as its photo waits for the check.
  for await (const [id, { uploaded }] of inFolder(storage, "received", {}, ".jpg")) {
    const check = checks.get(id);
    if ((check?.outcome ?? "waits") === "waits" && check?.at === undefined && !check?.closed) waiting.push({ id, since: (check?.uploaded ?? uploaded).getTime() });
  }
  waiting.sort((a, b) => a.since - b.since);
  let isEnough = false;
  await each(waiting.slice(0, CHECKS.most), async ({ id }) => {
    if (isEnough || Date.now() - begin > CHECKS.latest) return;
    // One that fails keeps no other from its turn.
    const why = await checkOne(env, id, pause).catch((error) => (error instanceof Unanswered ? "unanswered" : undefined));
    isEnough ||= ENOUGH.includes(why);
  }, CHECKS.atOnce);
}

/** Writes what became of a photo that is asked about. Gives whether that is there now, also when only the answer of the storage was lost. */
async function record(storage, id, check, claim, pause) {
  for (let tries = 0; tries < 2; tries += 1) {
    try {
      if (await putCheck(storage, id, check, claim)) return true;
      break;
    } catch {
      await wait(pause);
    }
  }
  const there = await storage.get(AT.check(id)).catch(() => null);
  return Boolean(there) && (await there.text()) === JSON.stringify({ format: 1, ...check });
}

/** Has one photo looked at, if nobody else is at it. Gives why it still waits, if it does. */
async function checkOne(env, id, pause) {
  const { ROUTES: routes, PHOTOS_STORE: storage } = env;
  const file = await storage.get(AT.photo(id));
  if (!file || (await storage.head(AT.going(id)))) return undefined;
  const photo = storedPhoto(await file.text(), id) ?? { id, account: file.customMetadata?.account };
  // Nobody gets to see one that may have been taken back, or that goes anyway. The list takes those away.
  const own = photo.account && (await routes.get(ROUTES.account(photo.account)));
  const listed = own && photosOf(storedAccount(await own.text()) ?? { photos: null })?.photos;
  if (!listed || !Object.hasOwn(listed, id) || (await routes.head(ROUTES.blocked(photo.account)))) return undefined;

  const mark = await storage.get(AT.check(id));
  const before = mark ? storedCheck(await mark.text()) : { outcome: "waits" };
  if (before?.outcome !== "waits" || isAsked(before) || before.closed) return undefined;
  const tries = (Number.isSafeInteger(before.tries) ? before.tries : 0) + 1;
  const [cameFile, drawnFile] = [await storage.get(AT.received(id)), await storage.get(AT.picture(id))];
  let came = cameFile && new Uint8Array(await cameFile.arrayBuffer());
  const drawn = drawnFile && new Uint8Array(await drawnFile.arrayBuffer());
  const drawnName = drawn && (await nameOf(drawn));
  // Not the one that was sent.
  if (came && photo.sha256 && (await nameOf(came)) !== photo.sha256) came = null;

  // Whoever writes this is the only one who asks, and nothing of the photo goes before the answer is there. If this breaks off before that, nobody asks
  // again, as the answer may have been the worst. So it is the last thing before asking, but for one look: it can be gone by now, or be on its way.
  const claim = await putCheck(storage, id, { outcome: "waits", tries, again: before.again, by: random(8), at: Date.now() }, mark);
  if (!claim) return undefined;
  if (!(await storage.head(AT.photo(id))) || (await storage.head(AT.going(id)))) {
    await record(storage, id, { outcome: "waits", tries: tries - 1, again: before.again }, claim, pause);
    return undefined;
  }
  // It is only drawn anew once. Each time would make it a little worse.
  const picture = drawn && drawnName === before.again?.name ? drawn : came;
  const said = picture ? answerIn(await asked(env.CHECK, picture, before.again), before.again) : { check: { outcome: "refused", reason: "other" } };

  const { outcome } = said.check;
  // Nobody decides about one of these any more, so it is closed at once.
  const isOver = outcome === "refused" || outcome === "held";
  let next = { tries, ...said.check, ...(isOver && { closed: true }) };
  const save = () => storage.put(AT.picture(id), said.photo);
  if (outcome === "held") {
    // What it said comes first. Then it is put away from here, whatever became of that, and else what is needed for it stays for the next turn.
    await record(storage, id, next, claim, pause);
    await hold(env.HELD, { ...photo, arrived: file.uploaded, because: next.because }, { came: came ?? undefined, drawn: said.photo }).catch(() => said.photo && save().catch(() => {}));
  } else {
    if (said.photo) {
      const sha256 = await nameOf(said.photo);
      if (isForPeople(outcome)) Object.assign(next, { sha256, bytes: said.photo.length, ...sizeOf(said.photo) });
      // Without the picture that isn't worth anything. It was no refusal, so it can be asked about again.
      if (sha256 !== drawnName) await save().catch(() => (next = { outcome: "waits", tries, again: before.again }));
    }
    if (!(await record(storage, id, next, claim, pause))) return undefined;
  }
  if (isForPeople(next.outcome)) await storage.delete(AT.received(id));
  if (isOver) {
    const reason = outcome === "held" ? "other" : next.reason;
    await editPhotos(env, photo.account, ({ photos }) => (Object.hasOwn(photos, id) ? { photos: { ...photos, [id]: reason } } : undefined)).catch((error) => {
      if (!(error instanceof Unreadable)) throw error;
    });
    await drop(env, [id]);
  }
  return said.why;
}

/**
 * What the check says. When the call fails or takes too long, a model may have refused all the same. So then this throws, what says that somebody is at
 * the photo stays, and it is put away without being asked about again.
 */
async function asked(check, picture, again) {
  let timer;
  const late = new Promise((_, fail) => (timer = setTimeout(() => fail(new Unanswered("Too late")), CHECKS.patience)));
  try {
    return await Promise.race([check.check(picture, again), late]);
  } catch {
    throw new Unanswered("No answer");
  } finally {
    clearTimeout(timer);
  }
}

/** What is stored of an answer of the check. Whatever isn't as it has to be is no answer, and the photo waits. */
function answerIn(said, before) {
  const { outcome, reasons, because, why } = said ?? {};
  const photo = said?.photo instanceof Uint8Array && !faultOf(said.photo) ? said.photo : undefined;
  if (outcome === "refused") return { check: { outcome, reason: REASONS.find((reason) => reasons?.includes?.(reason)) ?? "other" } };
  if (outcome === "held") return { check: { outcome, because }, photo };
  if (outcome === "fine" && photo) return { check: { outcome, open: [] }, photo };
  const isOpen = Array.isArray(reasons) && reasons.every((reason) => Object.hasOwn(QUESTIONS_AND_TRAIL, reason));
  if (outcome === "person" && photo && isOpen) return { check: { outcome, open: reasons }, photo };
  const isWaiting = outcome === "waits";
  const again = (isWaiting && said.again) || before;
  return { check: { outcome: "waits", ...(again && { again }) }, photo: isWaiting ? photo : undefined, why: isWaiting ? why : "failed" };
}
