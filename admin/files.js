// The public files of the app, for the page: the two signed indexes, trails, and base maps in pieces.
//
// Whole files come from data.trailgood.app, as for everybody. Pieces come from a helper without an address, as a request for one over the
// internet would leave behind which it was. This Worker has no binding to that storage, as a binding could also write there. What is asked
// for stands in the body, and never in the address (README.md, "Maps").
import { Problem, say } from "./answers.js";
import { lengthOf } from "./maps/piece.js";

const DATA = "https://data.trailgood.app/";
const SOURCE = "https://github.com/esaueng/trailgood-data/releases/download/";
const INDEXES = {
  index: `${DATA}app-files/index-1.json`,
  weather: `${DATA}weather/weather-1.json`,
  // Where the two are copied from, to see whether the copying runs.
  "index-source": `${SOURCE}app-files/index-1.json`,
  "weather-source": `${SOURCE}weather/weather-1.json`,
};
const WHOLE = /^(?:(?:catalog|closures|trails-[a-z0-9-]{1,60})-[0-9a-f]{16}\.json\.gz|attribution-[0-9a-f]{16}\.txt)$/;
const fail = (status, words) => {
  throw new Problem(status, words);
};

async function pass(address) {
  let answer;
  try {
    // Only GitHub leads on to where its files are.
    answer = await fetch(address, { redirect: address.startsWith(SOURCE) ? "follow" : "manual", signal: AbortSignal.timeout(60_000) });
  } catch {
    fail(502, "No answer from the server with the files.");
  }
  if (answer.status !== 200) {
    await answer.body?.cancel();
    fail(502, "The server with the files doesn't have it for us now.");
  }
  return say(200, answer.body, { "Content-Type": "application/octet-stream" });
}

export const index = (which) => pass(INDEXES[which]);

export const whole = ({ name }) => (typeof name === "string" && WHOLE.test(name) ? pass(`${DATA}app-files/${name}`) : fail(400, "There is no such file."));

/** With as many digits as any other, so that the size of a question says nothing either. */
export const digits = (from) => String(from).padStart(10, "0");

/** A piece of a map that begins at `from`, which is written with `digits`. `maps` is the helper (maps/worker.js). */
export async function piece(maps, { name, from: written, bytes }) {
  const from = typeof written === "string" && /^[0-9]{10}$/.test(written) ? Number(written) : NaN;
  const length = lengthOf({ name, from, bytes });
  if (length === null) fail(400, "There is no such file.");
  const data = await maps.piece({ name, from, bytes }).catch(() => null);
  if (data?.byteLength !== length) fail(502, "The server with the files doesn't have it for us now.");
  return say(200, data, { "Content-Type": "application/octet-stream" });
}
