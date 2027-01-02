// The photos that hikers sent: one at a time, those that were reported first. What may be opened, and what can be done then, is in
// photo-rules.js. A picture is only on this page while it is its turn (picture.js).
import { isLocked } from "../../share/photos/review.js";
import { button, count, element, heading, text } from "../../share/review/page/parts.js";
import { get } from "./ask.js";
import { isOver, keptWords, led, waitingWords } from "./alert-words.js";
import { byTrail, monthsOf, SHOWN } from "./find-photo.js";
import { dialog, fill, load, numbers, panel, sign, sure, tried } from "./frame.js";
import { BEFORE_OPENING, can, LOCKED, showing } from "./photo-rules.js";
import { monthOf, reasons, reported, unsure, whyBlurred } from "./photo-words.js";
import { bytesOf, Picture } from "./picture.js";
import { moment, number } from "./words.js";

/** ms. So long a picture has to be there before "Show it" and "Keep it" can be tapped: a second tap, meant for the one before, does nothing. */
const LOOK = 700;
const DOWN = "You took that photo down. It is deleted soon.";

/** IDs, those to look at next first. */
let queue = [];
/** What was decided in this visit, and what was left for now. Until the service has carried it out, the list can still have it. */
const decided = new Set();
const left = new Set();
/** What can't be read or decided now. So it doesn't come again and again. The first view forgets them. */
const passed = new Set();
/** By account, what was decided about its photos in this visit. The name of an account is never shown. */
const accounts = new Map();
/** Which pictures were there clearly in this visit, if only for a moment: the SHA-256 by ID. A report has to say that. */
const seen = new Map();
const blocked = new Set();
/** Goes up with each view, so that what comes late for one that was left does nothing. */
let turn = 0;
/** The ID of the photo that is there. */
let current = null;
/** Takes away the picture and the map of the view that is there. */
let clear = () => {};
/** What each key does now. They can be switched off, as somebody may speak to the computer, or hit one by mistake. */
let keys = new Map();
let areKeysOn = true;
/** Whether a photo can be made an alert. */
let hasAlerts = false;
/** While somebody looks for a published photo: what they typed, and the IDs of those that they look at now. */
let search = null;
/** What was taken down or declined in this visit. The list of the hikers can still have it for a few minutes. */
const refused = new Set();
/** What was reported, by ID, with why. Hikers could get these, so one can be taken down even when it can't be read. */
let bad = new Map();

// The first view

async function first(note) {
  const mine = leave();
  search = null;
  passed.clear();
  document.body.classList.remove("reviewing");
  await load("Photos", async () => {
    const [all, held] = await Promise.all([get("/api/photos"), tried(get("/api/held"))]);
    if (mine !== turn) return;
    hasAlerts = held.value?.on === true;
    const alerts = alertsOf(held);
    if (!all.on) return notYet(alerts);
    line(all);
    const { waiting, published, checking, unreadable } = all;
    const some = bad.size + waiting.length;
    fill(
      heading("Photos"),
      note && noteOf(note),
      alerts,
      bad.size > 0 && text(`${count(bad.size, "photo was", "photos were")} reported. No hiker gets ${bad.size === 1 ? "it" : "them"} until you have looked.`, "care"),
      text(some ? "One comes after the other, those that were reported first. A picture comes only when you tap here." : "No photo waits for you."),
      queue.length > 0 && element("div", { className: "row" }, button("Look at the photos", () => next(), "main")),
      left.size > 0 && [
        text(`You left ${count(left.size, "photo")} for now.`),
        element("div", { className: "row" }, button("Look at those again", () => {
          left.clear();
          line(all);
          next();
        })),
      ],
      numbers([["Reported", number(bad.size)], ["Wait for you", number(waiting.length)], ["Still being checked", number(checking)], ["Approved", number(published)]]),
      // Also when none is counted: one can be on the list though its files are damaged.
      text("Does somebody ask you to take a photo down?"),
      element("div", { className: "row" }, button("Find a photo", () => find())),
      unreadable > 0 && text(`${count(unreadable, "file")} of the photos can't be read. ${unreadable === 1 ? "It was" : "They were"} left alone.`, "care"),
      blocked.size > 0 && [
        element("h2", {}, "Blocked just now"),
        element("ul", { className: "states" }, [...blocked].map((account) => element("li", { className: "plain" }, element("div", {}, text(`An account. ${soFar(account)}`)), element("div", { className: "row" }, unblockButton(account))))),
      ],
    );
    if (note) panel.querySelector("h1").focus();
  });
}

/** The reported ones first, then the others, each in the order in which the service gives them: the oldest first. */
function line({ waiting, reported: all }) {
  bad = new Map(all.map(({ id, reasons: why }) => [id, why]));
  queue = [...bad.keys(), ...waiting.filter((id) => !decided.has(id))].filter((id) => !left.has(id) && !passed.has(id));
}

const notYet = (alerts) =>
  fill(
    heading("Photos"),
    alerts,
    text("Photos aren't switched on yet, so there is nothing to look at."),
    element("h2", {}, "What comes before that"),
    element("ul", {}, [
      "A check of every photo before anyone sees it. Then you look at each one that is left. No hiker gets a photo without your yes.",
      "The part in the app. It blurs faces and number plates, and sends only the spot on the trail and the month.",
      "Terms and a privacy policy that say who checks the photos.",
      "The storages for photos and routes, and this site's way to them. The lines for that are in admin/wrangler.jsonc.",
    ].map((words) => element("li", {}, words))),
    text("Then the photos that wait for your yes are here, and those that somebody reported.", "soft"),
  );

/** What is held, before everything else: what waits to be settled, and the reports that are kept. Nothing of it is a picture. */
function alertsOf({ value, problem }) {
  if (problem) return text(`We couldn't check whether there are alerts. ${problem}`, "care");
  if (!value.on || !value.alerts.length) return null;
  const waits = value.alerts.filter(({ state }) => state === "waiting").sort((a, b) => new Date(a.held) - new Date(b.held));
  const kept = value.alerts.filter(({ state }) => state === "reported");
  const said = waitingWords({ waiting: waits.length, oldest: waits[0]?.held });
  return element("section", { id: "alerts" },
    said && element("div", { className: "alarm" }, element("h2", {}, said.title), text(said.words)),
    waits.length > 0 && element("ul", { className: "waits" }, waits.map((one) => element("li", { className: "alarm" }, element("a", { href: `/alert#${one.name}` }, sign(true, "!", true),
      element("span", {}, element("strong", {}, `Alert from ${moment(new Date(one.held))}`), element("small", {}, one.report ? `Report ${one.report} isn't finished. Open it to finish it.` : led(one.because)[0])))))),
    kept.length > 0 && [
      element("h2", {}, "Reports that are kept"),
      element("ul", { className: "states" }, kept.map((one) => element("li", {}, sign(isOver(one), isOver(one) ? "!" : "–"),
        element("div", {}, text(keptWords(one)), element("p", {}, element("a", { href: `/alert#${one.name}` }, "What was reported"))),
        isOver(one) && element("div", { className: "row" }, button("Delete now", () => sure("Delete what was kept with this report?", `${keptWords(one)} It is deleted for good.`, "Delete it", async () => {
          await get("/api/held/forget", { name: one.name });
          await first({ words: "It is deleted." });
        }), "stop"))))),
    ]);
}

/** What was said about the last one. The heading refers to it, so that a screen reader says both. */
const noteOf = ({ words, care, more }) => element("div", { className: care ? "note care" : "note" }, element("p", { id: "note" }, words), more);

function leave() {
  clear();
  clear = () => {};
  keys = new Map();
  current = null;
  return (turn += 1);
}

// Finding one that hikers get

/** For somebody who writes to us about a photo. What they can say is the trail, the month, and what is in it. */
async function find(note) {
  const mine = leave();
  search = { words: "", month: "", ...search, ids: new Set() };
  queue = [];
  document.body.classList.remove("reviewing");
  await load("Find a photo", async () => {
    const all = await get("/api/photos/published");
    if (mine !== turn) return;
    const photos = (all.photos ?? []).filter(({ id }) => !refused.has(id));
    const words = element("input", { id: "trail", type: "search", autocomplete: "off", value: search.words, on: { input: () => ((search.words = words.value), draw()) } });
    const month = element("select", { id: "month", on: { change: () => ((search.month = month.value), draw()) } },
      element("option", { value: "" }, "Any month"), monthsOf(photos).map((one) => element("option", { value: one, selected: one === search.month }, monthOf(one))));
    // That month can be gone from the list.
    search.month = month.value;
    const said = element("p", { role: "status" });
    const place = element("ul", { className: "states" });
    const trouble = element("p", { className: "care", hidden: true });
    let names = new Map();
    function draw() {
      const found = byTrail(photos, names, search);
      said.textContent = !found.length ? "No photo that hikers get fits this." : found.length > SHOWN ? `${number(found.length)} trails have photos that fit. These are the first ${SHOWN}. Type more of the name.` : `${count(found.length, "trail has", "trails have")} photos that fit.`;
      place.replaceChildren(...found.slice(0, SHOWN).map(({ name, photos: these }) => {
        const [newest, oldest] = [these[0].month, these.at(-1).month];
        return element("li", { className: "plain" },
          element("div", {}, element("strong", {}, name), text(`${count(these.length, "photo")}, ${newest === oldest ? monthOf(newest) : `${monthOf(oldest)} to ${monthOf(newest)}`}`, "soft")),
          element("div", { className: "row" }, button(these.length === 1 ? "Look at it" : "Look at them", () => {
            queue = these.map(({ id }) => id);
            search.ids = new Set(queue);
            next();
          })));
      }));
    }
    fill(
      button("‹ Photos", () => first(), "back"),
      heading("Find a photo"),
      note && noteOf(note),
      text("All that hikers get now. One that was reported isn't here, as no hiker gets it. You look at it first under Photos."),
      element("form", { on: { submit: (event) => event.preventDefault() } },
        element("div", { className: "field" }, element("label", { htmlFor: "trail" }, "Name of the trail"), words),
        element("div", { className: "field" }, element("label", { htmlFor: "month" }, "Month under the photo"), month)),
      trouble,
      said,
      place,
    );
    draw();
    if (note) panel.querySelector("h1").focus();
    else words.focus();
    try {
      const { call } = await import("./heavy.js");
      names = await call("names", [...new Map(photos.map(({ trail, at }) => [trail, at]))]);
    } catch {
      trouble.hidden = false;
      trouble.textContent = "The names of the trails can't be read now. These are their short names.";
    }
    if (mine === turn) draw();
  });
}

// One photo after the other

async function next(note) {
  const id = queue.shift();
  if (id) return look(id, { note });
  if (search) return find(note ?? { words: "That was the last one." });
  // What came meanwhile.
  const mine = leave();
  try {
    const all = await get("/api/photos");
    if (mine !== turn) return;
    if (all.on) line(all);
  } catch {
    // The first view says it.
  }
  return queue.length ? next(note) : first(note ?? { words: "That was the last one." });
}

/** `before` is the photo as it was, when it is shown again because something changed. */
async function look(id, { note, before } = {}) {
  const mine = leave();
  current = id;
  document.body.classList.add("reviewing");
  const top = search ? button("‹ Find a photo", () => find(), "back") : button("‹ Photos", () => first(), "back");
  fill(top, heading("Getting the photo"), note && noteOf(note));
  focus();
  let photo;
  try {
    photo = await get("/api/photos/read", { id });
  } catch (error) {
    if (mine !== turn) return;
    if (error.code === "unreadable" && (bad.has(id) || decided.has(id) || search?.ids.has(id))) return damaged(id, top, note, isLocked({ reports: bad.get(id) }));
    if (["gone", "blocked", "unreadable"].includes(error.code)) {
      passed.add(id);
      return next(note ?? { words: error.message, care: true });
    }
    return fill(top, heading("That didn't work"), element("p", { className: "care", role: "alert" }, error.status === undefined ? "Something went wrong here." : error.message),
      element("div", { className: "row" }, button("Try again", () => look(id, { note, before }), "main"), button("Leave it for now", () => later(id))));
  }
  if (mine !== turn) return;
  if (before) note = changed(before, photo);
  const how = showing(photo);
  const may = can(photo);
  // Blocked a moment ago, or somebody has decided in another window.
  if (blocked.has(photo.account) || (!may.length && how !== "locked")) {
    passed.add(id);
    return next(note);
  }

  const isReported = photo.reports.length > 0;
  const title = heading(`${isReported ? "Reported photo" : "Photo"} from ${monthOf(photo.month)}`);
  const trail = element("p", { className: "trail" }, "Getting the name of the trail");
  const place = element("div", { className: "spot-map", role: "region", ariaLabel: "Map with the spot" });
  const asked = photo.open.length > 0
    ? [element("h2", {}, "The check wasn't sure"), element("ul", {}, unsure(photo.open).map((words) => element("li", {}, words)))]
    : [element("h2", {}, "The check"), text("It found nothing. You look all the same, as it can miss something.")];
  const view = how === "locked" ? locked(photo) : deciding(photo, how, may, mine);
  fill(
    element("div", { className: "top" }, top, element("span", { className: "soft" }, queue.length ? `${number(queue.length)} more after this` : "The last one")),
    title,
    note && noteOf(note),
    element("div", { className: "photo" },
      element("div", { className: "seen" }, view.picture),
      element("div", { className: "about" },
        trail,
        isReported && element("div", { className: "care reports" }, element("h2", {}, "Somebody reported it"), element("ul", {}, reported(photo.reports).map((words) => element("li", {}, words)))),
        photo.settled?.length > 0 && [element("h2", {}, "Reported before, and you left it"), element("ul", {}, reported(photo.settled).map((words) => element("li", {}, words)))],
        asked,
        sameAs(photo.account),
        view.actions),
      element("div", { className: "where" }, element("h2", {}, "Where it is"), place, credit()),
      view.more && element("div", { className: "more" }, view.more)),
  );
  focus();
  const map = where(photo, trail, place, mine);
  clear = () => {
    view.remove?.();
    map.remove();
  };
  view.begin?.();
}

function focus() {
  const title = panel.querySelector("h1");
  if (document.getElementById("note")) title.setAttribute("aria-describedby", "note");
  scrollTo(0, 0);
  title.focus({ preventScroll: true });
}

/** Why the same photo is there once more. What the person chose wasn't done, and it is never done by itself. */
function changed(before, now) {
  const fresh = now.reports.filter((name) => !before.reports.includes(name));
  return {
    care: true,
    words: fresh.length
      ? `Somebody reported this photo while you looked at it: ${reported(fresh).join(". ")}. So what you chose wasn't done. Look again.`
      : "This photo has changed while you looked at it. So what you chose wasn't done. Look again.",
  };
}

function later(id) {
  if (search) return next({ words: "You left that photo as it is." });
  left.add(id);
  return next({ words: "You left that photo for now. It stays as it is." });
}

/** The one that was just shown or kept, as a tap can be wrong: it can be taken down. The one that is there now comes after it. */
function lookAgain(id) {
  if (current) queue.unshift(current);
  return look(id);
}

/** For one that may not be opened. Nothing of the picture is asked for. */
function locked(photo) {
  const { id } = photo;
  const go = button("Leave it for now", () => later(id), hasAlerts ? "" : "main");
  keys.set("n", go);
  const over = hasAlerts && can(photo).includes("handOver") && button("Make it an alert", () => handOver(photo), "stop main");
  return {
    picture: element("div", { className: "closed" }, element("h2", {}, LOCKED.title), LOCKED.words.map((words) => text(words))),
    actions: element("div", { className: "actions" }, over, marked(go, "N")),
  };
}

/** One that hikers could get, and that can't be read now. There is nothing of it to look at, but it can be taken down, or handed over when it may be evidence. */
function damaged(id, top, note, mayBeEvidence) {
  const mine = turn;
  const why = reported(bad.get(id) ?? []);
  const go = button("Leave it for now", () => later(id));
  const down = button("Take it down", () => askWhy("Take this photo down?", "Take it down", {
    send: (reason) => get("/api/photos/take-down", { id, reason }),
    again: (error) => {
      if (mine !== turn) return;
      if (error.code === "locked") return damaged(id, top, null, true);
      // It can be read again.
      if (error.code === "changed") return look(id);
      passed.add(id);
      next({ words: error.message, care: true });
    },
    done: () => {
      decided.add(id);
      refused.add(id);
      if (mine === turn) next({ words: DOWN });
    },
  }), "stop main");
  const over = hasAlerts && button(mayBeEvidence ? "Make it an alert" : "This has to be reported", () => handOver({ id, sha256: seen.get(id) }), mayBeEvidence ? "stop main" : "quiet");
  keys = new Map([["n", go], ...(mayBeEvidence ? [] : [["t", down]])]);
  fill(
    top,
    heading("A photo that can't be read"),
    note && noteOf(note),
    element("div", { className: "closed measure apart" },
      element("h2", {}, "There is nothing to see"),
      text("A file of this photo is damaged, so it can't be shown or kept. Hikers could get this photo before."),
      text(mayBeEvidence ? "It may show a child, and something sexual. So it can't just be taken down, as it may be evidence. Make it an alert. No hiker gets it then." : "To be sure that nobody does, take it down.")),
    why.length > 0 && element("div", { className: "care reports measure apart" }, element("h2", {}, "Somebody reported it"), element("ul", {}, why.map((words) => element("li", {}, words)))),
    element("div", { className: "actions measure" }, mayBeEvidence ? over : marked(down, "T"), marked(go, "N")),
    !mayBeEvidence && over,
    aboutKeys(),
  );
  focus();
}

/** From here on it is an alert, and nothing of the review. Without `sha256` it was never seen, and can't be read. */
function handOver({ id, sha256 }) {
  sure("Does this photo have to be reported?", [
    "For a photo that may show abuse of a child. It becomes an alert: no hiker gets it, and it is kept until you have settled it.",
    "The alert opens next. It has the steps for a report.",
  ], "Make it an alert", async () => {
    let name;
    try {
      ({ name } = await get("/api/held/take", { id, sha256, looked: seen.has(id) && seen.get(id) === sha256 }));
    } catch (error) {
      if (error.code !== "changed") throw error;
      // `sure` closes the question first.
      return setTimeout(() => look(id, { note: { words: "This photo has changed while you looked at it. So what you chose wasn't done. Look again.", care: true } }));
    }
    clear();
    location.assign(name ? `/alert#${name}` : "/photos#alerts");
  }, "Back");
}

// Deciding

function deciding(photo, how, may, mine) {
  const { id } = photo;
  const name = `Photo from ${monthOf(photo.month)}`;
  const picture = new Picture(photo);
  const { canvas } = picture;
  let isBlurred = how === "blurred";
  let isBusy = false;
  let canChoose = false;
  const problem = element("p", { role: "alert", hidden: true });
  const state = element("p", { className: "state", role: "status" }, "Getting the picture");
  const frame = element("div", { className: "frame" }, canvas, state);

  /** These two need a picture that was seen. */
  const yes = may.includes("approve") ? button("Show it to hikers", () => decide("/api/photos/approve", { photo }, "shown", "You said yes to that photo. It goes onto the next list for hikers."), "main")
    : may.includes("keep") ? button("Keep it", () => decide("/api/photos/keep", { photo }, "kept", "You kept that photo. It goes back onto the list for hikers."), "main") : null;
  const no = may.includes("decline") ? button("Don't use it", () => why("Don't use this photo?", "Don't use it", "/api/photos/decline"), "stop")
    : may.includes("takeDown") ? button("Take it down", () => why("Take this photo down?", "Take it down", "/api/photos/take-down"), "stop") : null;
  const wait = button(search ? "Leave it as it is" : "Leave it for now", () => later(id));
  const stop = may.includes("block") ? button("Block this account", block, "stop") : null;
  const report = hasAlerts && may.includes("handOver") ? button("This has to be reported", () => handOver(photo), "quiet") : null;
  const all = [yes, no, wait, stop, report].filter(Boolean);

  const open = button("Look at the picture", () => blur(false, true), "main");
  const shut = button("Blur it again", () => blur(true, true), "small");
  shut.hidden = true;
  const cover = element("div", { className: "cover", hidden: true },
    element("p", {}, `It may show ${whyBlurred(photo)}, so it is blurred.`), element("p", {}, BEFORE_OPENING), marked(open, "L"));

  function update() {
    for (const one of all) one.disabled = isBusy;
    if (yes) yes.disabled = isBusy || isBlurred || !canChoose;
  }
  function blur(to, isTapped) {
    isBlurred = to;
    if (!to) seen.set(id, photo.sha256);
    picture.draw(to);
    cover.hidden = !to;
    shut.hidden = to || how !== "blurred";
    canvas.setAttribute("aria-label", to ? "A blurred picture" : name);
    keys.set("l", to ? open : shut);
    canChoose = false;
    update();
    if (!to) setTimeout(() => {
      canChoose = true;
      update();
    }, LOOK);
    // The button that was tapped isn't there any more.
    if (isTapped) (to ? open : shut).focus({ preventScroll: true });
  }
  async function begin() {
    state.replaceChildren("Getting the picture");
    try {
      await picture.fill(await bytesOf(photo));
      if (mine !== turn) return;
      state.hidden = true;
      blur(isBlurred);
    } catch (error) {
      if (mine !== turn) return;
      if (error.code) return again(error);
      state.replaceChildren(error.message, button("Try again", begin));
    }
  }

  /** What to do when the service says no. Nothing is ever sent a second time by itself. */
  function again(error) {
    if (error.code === "gone" || error.code === "blocked") {
      passed.add(id);
      return next({ words: error.message, care: true });
    }
    return look(id, { before: photo });
  }
  async function send(path, body) {
    isBusy = true;
    problem.hidden = true;
    update();
    try {
      await get(path, body);
    } finally {
      isBusy = false;
      if (mine === turn) update();
    }
  }
  function done(what, words) {
    decided.add(id);
    if (what === "refused") refused.add(id);
    if (!accounts.has(photo.account)) accounts.set(photo.account, { used: 0, not: 0 });
    accounts.get(photo.account)[what === "refused" ? "not" : "used"] += 1;
    // Not when the person has gone back meanwhile.
    return mine === turn ? next({ words, more: what !== "refused" && button("Look at it again", () => lookAgain(id)) }) : undefined;
  }
  async function decide(path, body, what, words) {
    try {
      await send(path, body);
    } catch (error) {
      if (mine !== turn) return;
      if (error.code) return again(error);
      problem.hidden = false;
      problem.textContent = error.message;
      return;
    }
    await done(what, words);
  }

  /** Why not. What `path` does can't be undone. */
  const why = (title, go, path) => askWhy(title, go, {
    send: (reason) => send(path, { id, sha256: photo.sha256, reason }),
    again: (error) => mine === turn && again(error),
    done: () => done("refused", path.endsWith("decline") ? "That photo isn't used. It is deleted soon." : DOWN),
  });

  function block() {
    sure("Block the account of this photo?", [
      "All its photos and all its routes are deleted, and no hiker gets them any more. Photos go in about 5 minutes, and routes in about 10.",
      "It can't send photos or publish routes after that.",
      "You can unblock it right after this. What is deleted by then doesn't come back.",
    ], "Block it", async () => {
      await send("/api/photos/block", { account: photo.account });
      blocked.add(photo.account);
      decided.add(id);
      // `sure` closes the question first.
      setTimeout(() => next({ words: "The account is blocked. Its photos and routes go in a few minutes.", more: unblockButton(photo.account) }));
    }, "Back");
  }

  for (const [key, one] of [[may.includes("keep") ? "k" : "s", yes], [may.includes("takeDown") ? "t" : "d", no], ["n", wait], ["b", stop]]) if (one) keys.set(key, one);
  update();
  return {
    picture: [element("div", { className: "stack" }, frame, cover), marked(shut, "L")],
    actions: element("div", { className: "actions" }, problem, yes && marked(yes, may.includes("keep") ? "K" : "S"), no && marked(no, may.includes("takeDown") ? "T" : "D")),
    more: [element("div", { className: "row" }, marked(wait, "N"), stop && marked(stop, "B")), report, aboutKeys()],
    begin,
    remove: () => picture.remove(),
  };
}

/** Asks why not. It takes three taps, as it can't be undone: the button before, a reason, and the button here. `again` is for when the service says no. */
function askWhy(title, go, { send, again, done }) {
  const said = element("p", { role: "status" });
  const told = element("p", { className: "soft" }, "The app tells the hiker why.");
  const back = button("Back", () => dialog.close());
  const sending = element("button", { type: "submit", className: "stop main small" }, go);
  const form = element("form", {
    on: {
      change: ({ target }) => {
        const reason = reasons.find((one) => one.id === target.value);
        told.textContent = reason.told ? `The hiker reads: “${reason.told}”` : "The hiker reads that it can't be used.";
        said.textContent = said.className = "";
      },
      submit: async (event) => {
        event.preventDefault();
        const reason = new FormData(form).get("reason");
        if (!reason) {
          said.className = "care";
          said.textContent = "Choose why first.";
          return;
        }
        sending.disabled = back.disabled = true;
        try {
          await send(reason);
        } catch (error) {
          if (error.code && error.code !== "reason") {
            dialog.close();
            return again(error);
          }
          sending.disabled = back.disabled = false;
          said.className = "care";
          said.textContent = error.message;
          return;
        }
        dialog.close();
        await done();
      },
    },
  },
  element("fieldset", {}, element("legend", {}, "Why?"), reasons.map((one) => element("label", { className: "choice" }, element("input", { type: "radio", name: "reason", value: one.id }), one.words))),
  element("div", { className: "end" }, told, said, element("div", { className: "row" }, back, sending)));
  dialog.replaceChildren(element("h2", { id: "ask-title" }, title), text("The photo is deleted. You can't undo this."), form);
  dialog.showModal();
  dialog.scrollTop = 0;
  form.querySelector("input").focus();
}

function unblockButton(account) {
  const go = button("Unblock it", async () => {
    go.disabled = true;
    try {
      await get("/api/photos/unblock", { account });
      blocked.delete(account);
      go.replaceWith(element("p", { role: "status" }, "It is unblocked. What wasn't deleted yet stays."));
    } catch (error) {
      go.disabled = false;
      go.after(element("p", { role: "alert" }, error.message));
    }
  });
  return go;
}

// What is known besides the picture

function soFar(account) {
  const { used = 0, not = 0 } = accounts.get(account) ?? {};
  const all = used + not;
  return all ? `You have decided about ${count(all, "other photo")} of it in this visit: ${used} used, ${not} not used.` : "You have seen no other photo of it in this visit.";
}
const sameAs = (account) => {
  const { used = 0, not = 0 } = accounts.get(account) ?? {};
  return used + not > 0 && text(`From the same account as ${count(used + not, "photo")} that you decided about just now: ${used} used, ${not} not used.`, "soft");
};

/** The name of the trail and the map, each as soon as it is there. Without them one can decide all the same. */
function where({ trail: id, at }, trail, place, mine) {
  let remove = () => {};
  place.append(element("p", { role: "status" }, "Getting the map"));
  (async () => {
    const [{ call }, { showSpot }] = await Promise.all([import("./heavy.js"), import("./spot-map.js")]);
    const found = await call("spot", id, at);
    if (mine !== turn) return;
    trail.textContent = found?.trail?.name ?? "We have no trail with this name there";
    trail.classList.toggle("care", !found?.trail);
    if (!found) return place.replaceChildren(text("This spot is outside of our maps."));
    const region = await call("openMap", found.region);
    if (mine !== turn) return;
    place.replaceChildren();
    const off = await showSpot(place, { region, trail: found.trail, others: found.others, at }, (...which) => call("tile", ...which));
    if (mine === turn) remove = off;
    else off();
  })().catch((error) => {
    if (mine !== turn) return;
    if (trail.textContent.startsWith("Getting")) trail.textContent = "The name of the trail can't be read now";
    place.replaceChildren(text(error.status === undefined ? "The map can't be shown." : error.message));
  });
  return { remove: () => remove() };
}

const credit = () =>
  element("details", {
    on: {
      toggle: async ({ target }) => {
        if (!target.open || target.querySelector("pre")) return;
        const { call } = await import("./heavy.js");
        target.append(element("pre", {}, await call("attribution").catch(() => "Not known")));
      },
    },
  }, element("summary", {}, "Map data © OpenStreetMap contributors, and others"));

// Keys

/** The button with its key, which only shows where there is a keyboard for it. */
function marked(one, key) {
  one.append(element("kbd", { ariaHidden: "true" }, key));
  one.ariaKeyShortcuts = key;
  return one;
}

const aboutKeys = () =>
  element("label", { className: "choice keys" }, element("input", { type: "checkbox", checked: areKeysOn, on: { change: ({ target }) => (areKeysOn = target.checked) } }), "Use the keys that stand on the buttons");

addEventListener("keydown", (event) => {
  if (!areKeysOn || event.repeat || event.ctrlKey || event.metaKey || event.altKey || dialog.open || document.querySelector("#more:popover-open")) return;
  const one = keys.get(event.key.toLowerCase());
  if (!one || one.disabled || one.hidden || !one.isConnected) return;
  event.preventDefault();
  one.click();
});
dialog.addEventListener("cancel", (event) => {
  // Not while it is at it.
  if (dialog.querySelector("button:disabled")) event.preventDefault();
});
// Nothing stays in a page that the browser keeps for going back.
addEventListener("pagehide", () => clear());
addEventListener("pageshow", ({ persisted }) => persisted && first());

await first();
