// The servers outside, invented: Cloudflare Access, Cloudflare's totals, Apple, GitHub and our own addresses. Only the public maps and trails are
// the real ones. They come from share/.maps or from data.trailgood.app, as for everybody.
import { open, readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { SECRETS } from "./world.js";

const MAPS = fileURLToPath(new URL("../../share/.maps/", import.meta.url));
const DATA = "https://data.trailgood.app/";
const DAY = 86_400_000;
const ago = (ms) => new Date(Date.now() - ms).toISOString();
const json = (what, status = 200) => Response.json(what, { status });

/** A file of the app: from the folder of `pnpm review` if it is there, else from the real server. */
async function file(address, range) {
  const name = address.slice(`${DATA}app-files/`.length);
  if (address.startsWith(`${DATA}app-files/`) && /^[a-z0-9-]+\.(json\.gz|pmtiles|txt)$/.test(name)) {
    try {
      if (!range) return new Response(await readFile(MAPS + name));
      const [from, to] = /^bytes=(\d+)-(\d+)$/.exec(range).slice(1).map(Number);
      const there = await open(MAPS + name);
      try {
        const { bytesRead, buffer } = await there.read(Buffer.alloc(to - from + 1), 0, to - from + 1, from);
        return new Response(buffer.subarray(0, bytesRead), { status: 206, headers: { "Content-Range": `bytes ${from}-${from + bytesRead - 1}/${(await there.stat()).size}` } });
      } finally {
        await there.close();
      }
    } catch {
      // Not here yet.
    }
  }
  const answer = await fetch(address, { headers: range ? { Range: range } : {} });
  return new Response(answer.body, { status: answer.status, headers: range ? { "Content-Range": answer.headers.get("Content-Range") ?? "" } : {} });
}

const LONG = "The sign at the second junction points the wrong way, and the app told me that I had left the trail when I was standing right on it. After that it was fine again for about two miles, and then the map jumped back to the parking lot.\nGreat app otherwise. Thank you for making it work without a connection.";

function apple(url, state) {
  const path = url.pathname;
  const isQuiet = state === "nothing";
  const page = (data, more = {}) => json({ data, ...more });
  if (path === "/v1/apps") return page([{ id: "1", attributes: { bundleId: "app.trailgood" } }]);
  if (path === "/v1/builds") {
    return page([{ id: "b", attributes: { version: "412", uploadedDate: ago((isQuiet ? 5 : 81) * DAY), expirationDate: ago((isQuiet ? -85 : -9) * DAY), expired: false, processingState: "VALID" } }], {
      included: [
        { type: "preReleaseVersions", attributes: { version: "1.0" } },
        { type: "buildBetaDetails", attributes: { internalBuildState: "IN_BETA_TESTING", externalBuildState: "WAITING_FOR_BETA_REVIEW" } },
      ],
    });
  }
  if (path === "/v1/betaTesters") return page([{ attributes: { inviteType: "EMAIL" } }], { meta: { paging: { total: isQuiet ? 4 : 23 } } });
  if (path.endsWith("/appStoreVersions")) return page([{ attributes: { versionString: "1.0", appVersionState: "PREPARE_FOR_SUBMISSION" } }]);
  if (path.endsWith("/metrics/betaBuildUsages")) return page([{ dataPoints: [{ values: { installCount: 31, crashCount: 2, sessionCount: 204 } }] }]);
  const feedback = (days, comment, deviceModel) => ({ attributes: { createdDate: ago(days * DAY), comment, deviceModel, osVersion: "27.2", email: "tester@example.com" } });
  if (path.endsWith("/betaFeedbackScreenshotSubmissions")) return page([feedback(1, LONG, "iPhone18_1"), feedback(4, "<b>Nice</b> & quick", "Watch7_5")]);
  if (path.endsWith("/betaFeedbackCrashSubmissions")) return page([feedback(2, null, "iPhone16_2")]);
  return json({}, 404);
}

function totals(query) {
  const answer = {};
  for (const [, name] of query.matchAll(/(d\d+): r2OperationsAdaptiveGroups/g)) {
    const day = Number(name.slice(1));
    answer[name] = day === 14 ? [] : [{ sum: { requests: day === 13 ? 7 : Math.round(1900 + 1500 * Math.sin(day * 1.3) + day * 40) } }];
  }
  return {
    ...answer,
    data: [{ max: { payloadSize: 1_312_000_000, metadataSize: 90_000 } }],
    hikes: [{ max: { payloadSize: 412_000, metadataSize: 3000 } }],
    own: [],
  };
}

/** What the jobs at GitHub did. In the page's own code only the address of GitHub is another one (try.js). */
export function github(path, state) {
  if (state === "silent") return json({ message: "no" }, 503);
  const address = "https://github.com/esaueng/trailgood-data/actions/runs/1";
  const run = (hours, conclusion) => ({ run_started_at: ago(hours * 3_600_000), conclusion, status: conclusion ? "completed" : "in_progress", html_url: address });
  if (path.includes("/runs")) {
    const isDaily = path.includes("daily.yml");
    const good = run(state === "failing" ? (isDaily ? 31 : 5) : isDaily ? 3 : 0.4, "success");
    const failed = state === "nothing" ? null : run(state === "failing" ? (isDaily ? 2 : 0.3) : 90, "failure");
    const one = path.includes("status=success") ? good : path.includes("status=failure") ? failed : state === "failing" ? failed : good;
    return json({ workflow_runs: one ? [one] : [] });
  }
  const issue = (title, days, ...labels) => ({ title, created_at: ago(days * DAY), html_url: "https://github.com/esaueng/trailgood-data/issues/1", labels: labels.map((name) => ({ name })) });
  const news = Array.from({ length: 31 }, (_, index) => issue(`Trail data changed on day ${index}`, index / 2, "data-change"));
  return json([
    ...(state === "failing" ? [issue("The app gets no new weather", 0.2, "weather-failing"), issue("The daily check fails", 1.3, "check-failing")] : []),
    ...(state === "nothing" ? [] : [issue("Papers of timber sales to look at, 2026-12-30", 1, "timber-papers"), issue("Upgrade Pillow when the ImageMath fix is released", 4)]),
    ...news,
  ]);
}

/** Everything that the Worker asks, for a state of try.js. */
export const outside = (state, keys) => async (request) => {
  const url = new URL(request.url);
  if (url.host === SECRETS.ACCESS_TEAM) return json({ keys });
  if (url.host === "data.trailgood.app") {
    if (state === "silent") throw new Error("no answer");
    if (state === "failing" && url.pathname.startsWith("/weather/")) return new Response("", { status: 500 });
    return request.method === "HEAD" ? new Response(null) : file(request.url, request.headers.get("Range"));
  }
  // Where the files are copied from. The same ones, as both are signed with a key that we don't have here.
  if (url.host === "github.com") return state === "silent" ? new Response("", { status: 504 }) : file(`${DATA}${url.pathname.split("/").slice(-2).join("/")}`);
  if (url.host === "share.trailgood.app") {
    if (state === "silent") throw new Error("no answer");
    return new Response("", { status: state === "failing" ? 500 : 405 });
  }
  if (url.host === "trailgood.app") return new Response(null, { status: state === "silent" ? 503 : 200 });
  if (url.host === "api.cloudflare.com") {
    if (state === "silent") throw new Error("no answer");
    return state === "failing" ? json({ errors: [] }, 403) : json({ data: { viewer: { accounts: [totals((await request.json()).query)] } } });
  }
  if (url.host === "api.appstoreconnect.apple.com") return state === "silent" ? json({}, 500) : state === "failing" ? json({}, 403) : apple(url, state);
  return new Response("", { status: 404 });
};
