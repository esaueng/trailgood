// What runs out. The list is the owner's own, and only in the site's private storage (../dates.js).
import { button, element, heading, text } from "../../share/review/page/parts.js";
import { get } from "./ask.js";
import { fill, load, sign, sure } from "./frame.js";
import { AHEAD } from "./waits.js";
import { day, dayOf, daysUntil } from "./words.js";

let dates;
let etag;

async function save(changed) {
  ({ dates, etag } = await get("/api/dates", { dates: changed, etag }));
}

const when = (left) => (left < 0 ? `It has run out` : left === 0 ? "Today" : left === 1 ? "Tomorrow" : `In ${left.toLocaleString("en-US")} days`);

function list() {
  fill(
    heading("Dates"),
    text("What runs out, such as keys and certificates. Today reminds you 30 days ahead. Write only what it is, and never a key itself."),
    dates.length ? element("ul", { className: "states" }, dates.map((one, index) => {
      const left = daysUntil(one.day);
      return element("li", {}, sign(left <= AHEAD, left <= AHEAD ? "!" : "–"),
        element("div", {}, element("h3", {}, one.what), text(`${day(dayOf(one.day))}. ${when(left)}.`), one.note && text(one.note, "soft")),
        element("div", { className: "row" }, button("Change", () => edit(index)),
          button("Remove", () => sure(`Remove “${one.what}”?`, "Today won't remind you of it any more.", "Remove it", async () => {
            await save(dates.toSpliced(index, 1));
            list();
          }), "stop")));
    })) : text("The list is empty."),
    element("div", { className: "row" }, button("Add a date", () => edit(dates.length), "main")),
  );
}

function edit(index) {
  const one = dates[index] ?? { what: "", day: "", note: "" };
  const field = (id, label, more = {}) => element("div", { className: "field" }, element("label", { htmlFor: id }, label), element("input", { id, value: one[id], autocomplete: "off", ...more }));
  const problem = element("p", { role: "alert" });
  const go = element("button", { type: "submit", className: "main" }, "Save");
  const form = element("form", {
    noValidate: true,
    on: {
      submit: async (event) => {
        event.preventDefault();
        go.disabled = true;
        problem.textContent = problem.className = "";
        const typed = Object.fromEntries(["what", "day", "note"].map((id) => [id, form.querySelector(`#${id}`).value]));
        try {
          await save(dates.toSpliced(index, 1, typed));
          list();
          toTop();
        } catch (error) {
          go.disabled = false;
          problem.className = "care";
          problem.textContent = error.message;
        }
      },
    },
  },
  field("what", "What runs out", { maxLength: 100 }), field("day", "On which day", { type: "date" }), field("note", "Note, such as where to renew it", { maxLength: 300 }), problem,
  element("div", { className: "row" }, go, button("Back", list)));
  fill(heading(dates[index] ? "Change a date" : "Add a date"), form);
  form.querySelector("input").focus();
}

const toTop = () => document.querySelector("#panel h1").focus();

await load("Dates", async () => {
  ({ dates, etag } = await get("/api/dates"));
  list();
});
