// Whether the three addresses answer, and how much is stored and fetched: only totals for a whole day, which Cloudflare counts
// anyway. Nothing here asks for an address of anybody, a country, a device, a single request or the name of a file.
import { tell } from "./answers.js";

const SERVERS = [
  { id: "data", address: "https://data.trailgood.app/app-files/index-1.json", method: "HEAD", good: 200 },
  // Nobody can read there. That it says so means that it runs. The name is no line's.
  { id: "share", address: `https://share.trailgood.app/v1/hikes/${"0".repeat(64)}`, method: "GET", good: 405 },
  { id: "site", address: "https://trailgood.app/", method: "HEAD", good: 200 },
];

export async function check() {
  return tell(await Promise.all(SERVERS.map(async ({ id, address, method, good }) => {
    try {
      const answer = await fetch(address, { method, redirect: "manual", signal: AbortSignal.timeout(8000) });
      await answer.body?.cancel();
      return { id, state: answer.status === good ? "answers" : "wrong", status: answer.status };
    } catch {
      return { id, state: "silent" };
    }
  })));
}

const BUCKETS = { data: "trailgood-data", hikes: "trailgood-shared-hikes", own: "trailgood-admin" };
const DAYS = 14;
/** Fewer than this could be one person. */
const FEW = 10;

/** With CLOUDFLARE_ACCOUNT and CLOUDFLARE_ANALYTICS_TOKEN, which may only read the analytics of the account. */
export async function numbers({ CLOUDFLARE_ACCOUNT: account, CLOUDFLARE_ANALYTICS_TOKEN: token }, now = Date.now()) {
  if (!account || !token) return tell({ connected: false });
  const day = (ago) => new Date(now - ago * 86_400_000).toISOString().slice(0, 10);
  // The days that are over, one question for each, with only what Cloudflare describes in its documentation.
  const days = Array.from({ length: DAYS }, (_, index) => DAYS - index);
  const fetched = days.map((ago) => `d${ago}: r2OperationsAdaptiveGroups(limit: 1, filter: { bucketName: "${BUCKETS.data}", actionType: "GetObject",
    datetime_geq: "${day(ago)}T00:00:00Z", datetime_lt: "${day(ago - 1)}T00:00:00Z" }) { sum { requests } }`);
  // The newest measure. Cloudflare sorts only by what is asked for too, so its time comes along, and ends here.
  const stored = Object.entries(BUCKETS).map(([id, bucket]) => `${id}: r2StorageAdaptiveGroups(limit: 1, orderBy: [datetime_DESC], filter: { bucketName: "${bucket}",
    datetime_geq: "${day(3)}T00:00:00Z", datetime_leq: "${new Date(now).toISOString()}" }) { dimensions { datetime } max { payloadSize metadataSize } }`);
  const query = `query ($account: string!) { viewer { accounts(filter: { accountTag: $account }) { ${[...fetched, ...stored].join("\n")} } } }`;
  try {
    const answer = await fetch("https://api.cloudflare.com/client/v4/graphql", {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify({ query, variables: { account } }),
      redirect: "manual",
      signal: AbortSignal.timeout(15_000),
    });
    if (answer.status === 401 || answer.status === 403) return tell({ connected: true, problem: "refused" });
    const said = await answer.json();
    const all = said.data?.viewer?.accounts?.[0];
    if (!answer.ok || said.errors?.length || !all) return tell({ connected: true, problem: "unreadable" });
    return tell({
      connected: true,
      // The exact number of a day with few isn't even sent to the page.
      days: days.map((ago) => {
        const files = all[`d${ago}`][0]?.sum.requests ?? 0;
        return { day: day(ago), files: files > 0 && files < FEW ? "few" : files };
      }),
      stored: Object.fromEntries(Object.keys(BUCKETS).map((id) => [id, all[id][0] ? all[id][0].max.payloadSize + all[id][0].max.metadataSize : null])),
    });
  } catch {
    return tell({ connected: true, problem: "silent" });
  }
}
