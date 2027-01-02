// Asks the site's own Worker. In the page and in its worker.
import { Plain } from "../../share/plain.js";

/** With the number that the answer had, and for photos the `code` of what is wrong. 0 is no answer. */
export class Problem extends Plain {
  constructor(status, words, code) {
    super(words);
    this.status = status;
    this.code = code;
  }
}

const SIGNED_OUT = "Your sign-in has run out. Load the page again.";

/** The answer as it is: GET without a body, else POST. Throws a `Problem`, except for a status in `accept`. */
export async function ask(path, body, accept = []) {
  let answer;
  try {
    answer = await fetch(path, {
      method: body ? "POST" : "GET",
      body: body && JSON.stringify(body),
      headers: body && { "Content-Type": "application/json" },
      cache: "no-store",
      // Access sends whoever is signed out to its own page. That isn't an answer for us.
      redirect: "manual",
    });
  } catch {
    throw new Problem(0, "No answer. Look at your connection and try again.");
  }
  if (answer.ok || accept.includes(answer.status)) return answer;
  if (answer.type === "opaqueredirect" || answer.status === 401 || answer.status === 403) throw new Problem(403, SIGNED_OUT);
  const said = await answer.json().catch(() => null);
  throw new Problem(answer.status, typeof said?.problem === "string" ? said.problem : "That didn't work. Try again.", said?.code);
}

export const get = async (path, body) => (await ask(path, body)).json();
