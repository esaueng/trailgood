// What all pages have: where things go, the one question before something is done, and the small pieces that come again and again.
import { button, element, heading, text } from "../../share/review/page/parts.js";

export const panel = document.getElementById("panel");
export const dialog = document.getElementById("ask");

/** Puts this on the page. The focus stays where it is. */
export const fill = (...children) => panel.replaceChildren(...children.flat(Infinity).filter(Boolean));

/** "!" or a tick, for what stands next to it in words. */
export const sign = (isCare, mark = isCare ? "!" : "✓", isAlarm = false) => element("span", { className: isAlarm ? "sign alarm" : isCare ? "sign care" : "sign", ariaHidden: "true" }, mark);

/** Numbers, each with what it is. */
export const numbers = (all) => element("dl", { className: "numbers" }, all.map(([words, value]) => element("div", {}, element("dt", {}, words), element("dd", {}, String(value)))));

/** How things are: a sign, a title, and what there is to say about it. */
export const states = (all) =>
  element("ul", { className: "states" }, all.map(({ care, mark, title, words = [], more }) =>
    element("li", {}, sign(care, mark), element("div", {}, element("h3", {}, title), [words].flat().filter(Boolean).map((one) => text(one, "soft"))), more)));

/** A link to another website. It isn't told where it was clicked. */
export const away = (href, words) => element("a", { href, rel: "noreferrer", target: "_blank" }, words);

/** Runs `load` and shows what came of it. Until then the page says that it is loading, and when it fails, why. */
export async function load(title, work) {
  fill(heading(title), element("p", { role: "status" }, "Loading"));
  try {
    await work();
    // What the address asks for is only there now.
    if (location.hash) document.getElementById(location.hash.slice(1))?.scrollIntoView();
  } catch (error) {
    fill(heading(title), element("p", { className: "care", role: "alert" }, error.status === undefined ? "Something went wrong here." : error.message), button("Try again", () => load(title, work)));
  }
}

/** `{ value }`, or `{ problem }` in words when it throws. So one service that doesn't answer leaves the others alone. */
export const tried = (promise) => promise.then((value) => ({ value }), (error) => ({ problem: error.message || "No answer." }));

/** Asks once before something that can't be undone. `act` may throw, and then this says why. `stay` is for not doing it. */
export function sure(title, words, go, act, stay = "Keep it") {
  const problem = element("p", { role: "status" });
  const keep = button(stay, () => dialog.close());
  const yes = button(go, async () => {
    yes.disabled = keep.disabled = true;
    try {
      await act();
      dialog.close();
    } catch (error) {
      yes.disabled = keep.disabled = false;
      problem.textContent = error.message;
    }
  }, "stop main small");
  dialog.replaceChildren(element("h2", { id: "ask-title" }, title), ...[words].flat().map((one) => text(one)), problem, element("div", { className: "row" }, keep, yes));
  dialog.showModal();
  keep.focus();
}
