// One alert: a photo that may be a picture of child abuse. It has to be settled, by deleting it or by reporting it. Its name stands behind the "#" of
// the address. No picture is asked for before somebody says so, and nothing of it stays: it is only ever on a canvas (picture.js), small and gray.
import { button, element, heading, text } from "../../share/review/page/parts.js";
import { exactly, facts, isOver, keptWords, led, stopping } from "./alert-words.js";
import { ask, get } from "./ask.js";
import { away, fill, load, panel, sure } from "./frame.js";
import { checked, Picture } from "./picture.js";
import { day, moment } from "./words.js";

/** px. */
const SMALL = 480;

const name = () => location.hash.slice(1);
/** Takes the picture away. */
let clear = () => {};
/** The same, when the page isn't seen any more. */
let gone = () => {};
/** When somebody comes back to the page. */
let here = () => {};
/** When one was seen clearly in this visit, by name. Also when that couldn't be noted: a report has to be true about it. */
const sawAt = new Map();
/** The alert as it is now, as somebody can have looked at it or settled it in another window. */
async function read(which) {
  const alert = await get("/api/held/read", { name: which });
  return { ...alert, looked: alert.looked ?? sawAt.get(which) ?? null };
}
const open = (alert) => (alert.state === "reported" ? reported : alert.report ? unfinished : waiting)(alert);
const isntThere = () => fill(back(), heading("This alert isn't there any more"), text("It was settled, or the address isn't right."));
const back = () => element("p", {}, element("a", { href: "/photos#alerts" }, "‹ Photos"));
const begin = () => panel.querySelector("h1").focus();

async function show() {
  clear();
  await load("Alert", async () => {
    let alert;
    try {
      alert = await read(name());
    } catch (error) {
      if (error.code !== "gone" && error.status !== 400) throw error;
      return isntThere();
    }
    open(alert);
  });
}

const about = ({ because, arrived, held }) => [
  element("h2", {}, "What led to it"),
  element("ul", {}, led(because).map((words) => element("li", {}, words))),
  text(`The photo came ${arrived ? moment(new Date(arrived)) : "at a time that isn't known"}, and was set aside ${moment(new Date(held))}.`),
];

// One that waits

function waiting(alert) {
  const hasPicture = alert.pictures.length > 0;
  /** Whether it was seen clearly, now or before, and that is noted. */
  let isNoted = Boolean(alert.looked) && !sawAt.has(alert.name);
  const place = element("div", { className: "held" });
  const nothing = button(hasPicture ? "Nothing of that kind. Delete it" : "Delete what is left of it", () =>
    sure(hasPicture ? "Delete this photo?" : "Delete this alert?", [hasPicture ? "Only if it shows no abuse of a child, and no child without clothes." : "There is no picture of it any more, so nobody can look at it. Only if nothing else says that it has to be reported.", "It is deleted for good. You can't undo this."], "Delete it", async () => {
      await get("/api/held/clear", { name: alert.name });
      settled("It is deleted", "The alert is settled.");
    }, "Back"), "stop");
  const hint = text("You can delete it once you have looked.", "soft");
  const problem = element("p", { role: "alert" });
  const mayDelete = () => {
    nothing.disabled = false;
    hint.hidden = true;
    problem.textContent = "";
  };
  nothing.disabled = true;
  if (isNoted || !hasPicture) mayDelete();
  /** It was there clearly, if only for a moment. That is noted now and not when the picture was asked for, as a report has to be true about it. */
  async function seen() {
    if (!sawAt.has(alert.name)) sawAt.set(alert.name, new Date().toISOString());
    alert.looked ??= sawAt.get(alert.name);
    if (isNoted) return;
    try {
      await get("/api/held/saw", { name: alert.name });
      isNoted = true;
      sawAt.delete(alert.name);
      mayDelete();
    } catch (error) {
      problem.textContent = `It isn't noted yet that you looked, so you can't delete it. Hold the button again. ${error.message ?? ""}`.trim();
    }
  }

  const start = (words = "Look once") => {
    clear();
    if (!hasPicture) return place.replaceChildren(text("No picture of it is kept here. You can delete this alert, or report it."));
    place.replaceChildren(
      element("div", { className: "alarm" },
        text("This may show abuse of a child. Look only to decide whether it has to be reported."),
        text("You may not save it, copy it, take a picture of the screen, or show it to anybody. When you are sure already, don't look, and report it.")),
      button(words, look, "stop"));
  };
  async function look() {
    const state = element("p", { role: "status" }, "Getting the picture");
    place.replaceChildren(state);
    const which = alert.pictures.includes("drawn") ? "drawn" : "came";
    const picture = new Picture({}, { longest: SMALL });
    let isGone = false;
    clear = () => {
      isGone = true;
      picture.remove();
      clear = () => {};
    };
    try {
      await picture.fill(await checked(await ask("/api/held/look", { name: alert.name, which }), alert.files?.[`${which}.jpg`]));
    } catch (error) {
      if (isGone) return;
      start("Try again");
      place.append(element("p", { role: "alert" }, error.message ?? "That didn't work."));
      return;
    }
    if (isGone) return;
    picture.canvas.setAttribute("aria-label", "The picture, blurred");
    picture.draw(true);
    const hold = button("Hold to see it clearly", () => {}, "hold stop");
    const sharp = (to) => {
      if (isGone) return;
      picture.draw(!to);
      if (to) seen();
    };
    hold.addEventListener("pointerdown", ({ button: which }) => which === 0 && sharp(true));
    for (const event of ["pointerup", "pointercancel", "pointerleave", "blur", "keyup"]) hold.addEventListener(event, () => sharp(false));
    hold.addEventListener("keydown", (event) => {
      if (event.key !== " " && event.key !== "Enter") return;
      event.preventDefault();
      if (!event.repeat) sharp(true);
    });
    place.replaceChildren(picture.canvas, hold, button("Take it away", () => start("Look again")));
    hold.focus();
  }
  // Whoever goes to another window or app leaves nothing of it behind.
  gone = () => {
    if (place.querySelector("canvas")) start("Look again");
  };

  fill(
    back(),
    heading("Alert: a photo that has to be settled"),
    element("div", { className: "alarm" },
      text(`It may be a picture of child abuse, or something harmless. It can't just lie here. ${hasPicture ? "Look at it once and delete it" : "Delete it"}, or report it.`),
      text(stopping(alert.held))),
    about(alert),
    element("h2", {}, "Look at it"),
    place,
    element("h2", {}, "Settle it"),
    element("div", { className: "steps measure" }, button("I have to report this", () => report(alert.name), "stop main"), nothing),
    hint,
    problem,
  );
  start(alert.looked ? "Look again" : "Look once");
  begin();
}

function settled(title, words) {
  clear();
  gone = () => {};
  fill(back(), heading(title), text(words));
  // After the question has closed.
  setTimeout(begin);
}

// Reporting

/** With the facts as they are now. */
async function report(which) {
  clear();
  gone = () => {};
  await load("Alert", async () => {
    let alert;
    try {
      // Once more, if it couldn't be noted before. The facts are true without it too.
      if (sawAt.has(which)) await get("/api/held/saw", { name: which }).then(() => sawAt.delete(which), () => {});
      alert = await read(which);
    } catch (error) {
      if (error.code !== "gone") throw error;
      return isntThere();
    }
    (alert.state === "waiting" && !alert.report ? form : open)(alert);
  });
}

function form(alert) {
  let all = facts(alert);
  const list = element("pre", { className: "facts", tabIndex: 0, ariaLabel: "The facts" }, all);
  /** Somebody can have looked at it in another window meanwhile. What was typed in stays. */
  const now = async () => {
    const fresh = await read(alert.name);
    // Answers can come in another order than they were asked for. Whoever has looked has looked, whatever an older one says.
    Object.assign(alert, fresh, { looked: fresh.looked ?? alert.looked });
    list.textContent = all = facts(alert);
  };
  const copied = element("p", { role: "status" });
  const problem = element("p", { role: "alert" });
  const input = element("input", { id: "number", autocomplete: "off", inputMode: "numeric", maxLength: 40 });
  const go = element("button", { type: "submit", className: "stop main" }, "It is reported");
  const li = (...children) => element("li", {}, ...children);
  fill(
    button("‹ The alert", () => waiting(alert), "back"),
    heading("Report it"),
    element("div", { className: "alarm" }, element("p", {}, "Is a child in danger right now? Call ", element("a", { href: "tel:911" }, "911"), " first.")),
    element("ol", { className: "measure" },
      li("Open ", away("https://report.cybertip.org/", "report.cybertip.org"), ". If TrailGood is registered there as a service, take ", away("https://esp.ncmec.org/", "esp.ncmec.org"), " instead. By phone it is ", element("a", { href: "tel:+18008435678" }, "1-800-843-5678"), "."),
      li("Put the facts below into the form."),
      li("Don't save or copy the picture for it. If they ask for it, ask them how they want to get it."),
      li("Come back with the number of the report, and type it in below.")),
    element("h2", {}, "The facts"),
    list,
    element("div", { className: "row" }, button("Copy the facts", async () => {
      copied.textContent = "";
      // Read once more for that. The browser gets the text as soon as it is here, as Safari only lets a page copy right after a tap.
      const fresh = now();
      const text = fresh.then(() => new Blob([all], { type: "text/plain" }));
      const isCopied = await navigator.clipboard.write([new ClipboardItem({ "text/plain": text })]).then(() => true, () => false);
      const isFresh = await fresh.then(() => true, () => false);
      if (list.isConnected) copied.textContent = !isFresh ? "We couldn't check whether these facts are still right, so nothing was copied. Try again." : isCopied ? "Copied." : "This browser doesn't let us. Select the text and copy it.";
    })),
    copied,
    element("h2", {}, "The number of the report"),
    element("form", {
      noValidate: true,
      on: {
        submit: async (event) => {
          event.preventDefault();
          go.disabled = true;
          problem.textContent = "";
          try {
            reported(await get("/api/held/report", { name: alert.name, number: input.value }));
          } catch (error) {
            go.disabled = false;
            problem.textContent = error.message;
          }
        },
      },
    },
    element("div", { className: "field" }, element("label", { htmlFor: "number" }, "Number"), input),
    text("Then everything about it is kept for a year, as the law asks, with the account and its other photos. The account is blocked, so nobody can use it to send anything.", "soft"),
    problem, go),
  );
  here = async () => {
    const before = all;
    await now().catch(() => {});
    if (all !== before) copied.textContent = "The facts have changed just now. Copy them again.";
  };
  begin();
}

/** Its number is noted, and then something broke off. It can only be finished, and not be looked at or deleted any more. */
function unfinished(alert) {
  clear();
  gone = () => {};
  const problem = element("p", { role: "alert" });
  const go = button("Finish it", async () => {
    go.disabled = true;
    problem.textContent = "";
    try {
      reported(await get("/api/held/report", { name: alert.name, number: alert.report }));
    } catch (error) {
      go.disabled = false;
      problem.textContent = error.message;
    }
  }, "stop main");
  fill(
    back(),
    heading("This report isn't finished"),
    element("div", { className: "alarm" },
      text(`Report ${alert.report} is noted, but then something broke off. Maybe not everything is kept yet, and the account may still be able to send.`),
      text(stopping(alert.held))),
    element("div", { className: "row" }, go),
    problem,
    about(alert),
    element("h2", {}, "The facts"),
    element("pre", { className: "facts", tabIndex: 0, ariaLabel: "The facts" }, facts(alert)),
  );
  begin();
}

/** One that was reported. There is no way to its picture any more. */
function reported(alert) {
  clear();
  gone = () => {};
  const isDone = isOver(alert);
  const problem = element("p", { role: "alert" });
  fill(
    back(),
    heading(isDone ? "This report was kept for its year" : "Reported"),
    text(isDone ? keptWords(alert) : `Kept until ${alert.until ? day(new Date(alert.until)) : "a year from now"}. Don't delete anything of it.`, isDone ? "" : "care"),
    text(`The number of the report is ${alert.report}. It was noted here ${exactly(alert.reportedAt)}. ${alert.isBlocked ? "The account is blocked." : alert.account ? "" : "It isn't known which account sent it, so none is blocked."}`.trim()),
    alert.destroyed && text(`The picture was destroyed ${exactly(alert.destroyed)}, as the police asked.`),
    alert.isBlocked === false && [
      text("The account isn't blocked any more. It was when the report was noted, so somebody has unblocked it since.", "care"),
      element("div", { className: "row" }, button("Block the account", async (event) => {
        event.target.disabled = true;
        try {
          await get("/api/photos/block", { account: alert.account });
          reported({ ...alert, isBlocked: true });
        } catch (error) {
          event.target.disabled = false;
          problem.textContent = error.message;
        }
      }, "stop")),
      problem,
    ],
    isDone && element("div", { className: "row" }, button("Delete now", () => sure("Delete what was kept with this report?", "It is deleted for good.", "Delete it", async () => {
      await get("/api/held/forget", { name: alert.name });
      settled("It is deleted", "Nothing of this alert is kept any more.");
    }, "Back"), "stop")),
    about(alert),
    element("h2", {}, "The facts"),
    element("pre", { className: "facts", tabIndex: 0, ariaLabel: "The facts" }, facts(alert)),
    !isDone && !alert.destroyed && [
      element("h2", {}, "If the police ask you to destroy the picture"),
      text("Only then, and best in writing. What is known about the photo stays until its year is over, and so do the other photos of the account."),
      element("div", { className: "row" }, button("Destroy the picture", () => sure("Did the police ask for this?", ["Each copy of this picture that we keep is deleted for good. You can't undo this.", "Without their request it has to be kept, as it is evidence."], "Yes, destroy it", async () => {
        await get("/api/held/destroy", { name: alert.name });
        const now = await read(alert.name);
        // `sure` closes the question first.
        setTimeout(() => reported(now));
      }, "Back"), "stop")),
    ],
  );
  begin();
}

// No menu to save it, no dragging, and nothing left behind.
for (const event of ["contextmenu", "dragstart"]) addEventListener(event, (one) => one.target.closest?.(".held") && one.preventDefault());
document.addEventListener("visibilitychange", () => document.hidden && gone());
addEventListener("pagehide", () => gone());
addEventListener("blur", () => gone());
addEventListener("focus", () => here());
document.addEventListener("visibilitychange", () => document.hidden || here());
addEventListener("hashchange", show);
await show();
