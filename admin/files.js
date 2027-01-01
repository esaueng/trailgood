// The public files of the app, for the page: the two signed indexes, trails, and base maps in pieces.
//
// They come from data.trailgood.app over the internet and not through a binding to its storage, as a binding could also write there. What is
// asked for stands in the body, and never in the address (README.md, "Maps").
import { Problem, say } from "./answers.js";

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
const MAP = /^basemap-[a-z0-9-]{1,60}-[0-9a-f]{16}\.pmtiles$/;
/** Bytes. Always the same, so that the size of an answer doesn't tell which piece of a map it was. */
export const PIECE = 1 << 20;
const fail = (status, words) => {
  throw new Problem(status, words);
};

async function pass(address, { headers = {}, wanted = 200 } = {}) {
  let answer;
  try {
    // Only GitHub leads on to where its files are.
    answer = await fetch(address, { headers, redirect: address.startsWith(SOURCE) ? "follow" : "manual", signal: AbortSignal.timeout(60_000) });
  } catch {
    fail(502, "No answer from the server with the files.");
  }
  if (answer.status !== wanted) {
    await answer.body?.cancel();
    fail(502, "The server with the files doesn't have it for us now.");
  }
  return say(200, answer.body, { "Content-Type": "application/octet-stream" });
}

export const index = (which) => pass(INDEXES[which]);

export const whole = ({ name }) => (typeof name === "string" && WHOLE.test(name) ? pass(`${DATA}app-files/${name}`) : fail(400, "There is no such file."));

export function piece({ name, piece: number }) {
  if (typeof name !== "string" || !MAP.test(name) || !Number.isInteger(number) || number < 0 || number > 1023) fail(400, "There is no such file.");
  const from = number * PIECE;
  return pass(`${DATA}app-files/${name}`, { headers: { Range: `bytes=${from}-${from + PIECE - 1}` }, wanted: 206 });
}
