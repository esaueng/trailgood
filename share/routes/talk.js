// The review as a talk in a terminal. What it says and asks goes through `tell` and `ask`, so that tests can answer.
import { compareRoute } from "./compare.js";
import { Problem } from "./problem.js";
import { approve, block, decline, noted, overview, readRoute, settle, signApproved, takeDown } from "./review.js";
import { REASONS } from "./route.js";

const km = (length) => `${(length / 1609.344).toFixed(2)} mi`;
const count = (number, one, many) => `${number} ${number === 1 ? one : many}`;

/** What a person should know about a route. */
export function about(route, found) {
  const stretches = (all, what) => all.map(({ length, places, trails }) => {
    const on = trails.length ? ` (${trails.map(({ name }) => name).join(", ")})` : "";
    return `  ✗ ${Math.round(length)} m ${what}${on}, from ${places[0].map((degrees) => degrees.toFixed(5)).join(", ")}`;
  });
  return [
    `"${route.name}"`,
    `  ${km(route.length)}, account ${route.account.slice(0, 8)}, ${route.state}`,
    ...found.along.map(({ name, length }) => `  ${km(length)} on ${name}`),
    ...stretches(found.off, "on no trail we have"), ...stretches(found.closed, "on a closed trail"), ...stretches(found.private, "on land that may be private"),
    ...(found.isGood ? ["  ✓ All of it is on our trails, and no closure is listed there"] : []),
  ].join("\n");
}

/**
 * @param {object} setup
 * @param {import("./compare.js").Trails} setup.trails
 * @param {{ key: string, privateKey: string } | null} setup.signer Null when there is no key here. Then it only approves.
 * @param {boolean} [setup.isOnlySigning]
 */
export async function talk({ storage, trails, signer, keys, tell, ask, isOnlySigning = false }) {
  const all = await overview(storage);
  tell(`${count(all.waiting.length, "route waits", "routes wait")}, ${all.approved.length} approved, ${all.published.length} published, ${all.reported.length} reported.`);
  if (all.unreadable) tell(`${count(all.unreadable, "file in the storage is", "files in the storage are")} damaged, as the service said when it last made the list (README.md, "Damaged files").`);
  if (all.wasDamaged) {
    tell("An account that couldn't be read was deleted, as its hiker had asked for that. Nothing is left to mend, but something has damaged it.");
    await noted(storage);
  }
  const seen = new Set();

  /** Shows a route, and does what the person answers, until it is something. */
  const decide = async (id, intro, answers) => {
    let route;
    try {
      route = await readRoute(storage, id);
    } catch (error) {
      if (error.code !== "unreadable") throw error;
      // It stays as it is, and the others have their turn.
      return tell(`\n${intro}${id}: ${error.message}`);
    }
    if (!route) return;
    const found = compareRoute(route, trails);
    tell(`\n${intro}${about(route, found)}`);
    for (;;) {
      const [word, reason] = (await ask(`${Object.keys(answers).join(", ")}, or nothing to leave it: `)).trim().split(/\s+/);
      if (!word) return;
      const known = Object.keys(answers).find((answer) => answer.split(" ")[0] === word);
      try {
        if (!known) tell("Not one of these.");
        else return await answers[known](route, found, reason);
      } catch (error) {
        if (!(error instanceof Problem)) throw error;
        tell(error.code === "reason" ? `With one of these reasons: ${REASONS.join(", ")}.` : error.message);
        if (["gone", "state", "changed", "unreadable"].includes(error.code)) return;
      }
    }
  };
  const blocking = async ({ account }) => {
    await block(storage, account);
    tell("Blocked. Its routes are deleted when the list is made the next time: in a moment, or in ten minutes. Only unblocking it before that keeps them.");
  };

  if (!isOnlySigning) {
    for (const { id, reasons } of all.reported) {
      await decide(id, `Reported for: ${reasons.join(", ")}\n`, {
        "keep": async () => (await settle(storage, id), tell("It stays.")),
        "down <reason>": async (_, __, reason) => (await takeDown(storage, id, reason), tell("It goes.")),
        "block": blocking,
      });
    }
    for (const id of all.waiting) {
      await decide(id, "", {
        "yes": async (route, found) => {
          if (!found.isGood) throw new Problem("trails", "It doesn't stay on trails where walking is allowed, so it can't be published.");
          await approve(storage, route);
          seen.add(id);
          tell("Approved.");
        },
        "no <reason>": async (_, __, reason) => (await decline(storage, id, reason), tell("It isn't used.")),
        "block": blocking,
      });
    }
  }

  if (!signer) return tell("\nThere is no key for the signatures here, so nothing is signed.");
  const { signed, left, unreadable } = await signApproved(storage, signer, async (route) => {
    const found = compareRoute(route, trails);
    // What is closed can have changed since somebody approved it.
    if (!found.isGood) return tell(`\nNot signed:\n${about(route, found)}`);
    if (seen.has(route.id)) return true;
    tell(`\n${about(route, found)}`);
    return (await ask("Sign it? yes, or nothing to leave it: ")).trim() === "yes";
  }, keys);
  tell(`\n${count(signed.length, "route", "routes")} signed${left.length ? `, ${left.length} left as they are` : ""}.${signed.length ? " On the list within 10 minutes." : ""}`);
  if (unreadable.length) tell(`${count(unreadable.length, "approved route", "approved routes")} can't be read, so not signed. To be mended or deleted in the storage:\n${unreadable.map((id) => `  ${id}`).join("\n")}`);
}
