// The calls of lines-worker.js, for the pages that have a map. Each answers with a promise.
import { Problem } from "./ask.js";

const worker = new Worker("/lines-worker.js", { type: "module" });
const open = new Map();
let asked = 0;
worker.addEventListener("message", ({ data: { id, result, problem, status } }) => {
  const { done, fail } = open.get(id);
  open.delete(id);
  if (problem) fail(new Problem(status, problem));
  else done(result);
});
worker.addEventListener("error", () => {
  for (const { fail } of open.values()) fail(new Problem(500, "Something went wrong here. Load the page again."));
  open.clear();
});

/** Runs the call `name`. */
export const call = (name, ...given) =>
  new Promise((done, fail) => {
    asked += 1;
    open.set(asked, { done, fail });
    worker.postMessage({ id: asked, call: name, given });
  });
