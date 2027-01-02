// TestFlight and the App Store, through Apple's App Store Connect API. With APPLE_KEY_ID, APPLE_ISSUER and APPLE_KEY (the text of the .p8 file).
//
// Each question has a token of its own that is good for two minutes and for that question alone. Names and email addresses of testers are
// never asked for: every question names the fields it wants.
import { tell } from "./answers.js";
import { kindOf, nameOf } from "./devices.js";

const API = "https://api.appstoreconnect.apple.com";
const BUNDLE = "app.trailgood";

/** With fewer testers than this, a number of installs or the model of a phone can be about one person. */
const FEW = 10;

const text = new TextEncoder();
const base64url = (bytes) => btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
const written = (what) => base64url(text.encode(JSON.stringify(what)));

class Refused extends Error {}

async function asker({ APPLE_KEY_ID: kid, APPLE_ISSUER: iss, APPLE_KEY: pem }) {
  const raw = Uint8Array.from(atob(pem.replace(/-----[A-Z ]+-----|\s|\\n/g, "")), (letter) => letter.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", raw, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  return async (path, query = {}) => {
    const search = decodeURIComponent(new URLSearchParams(query).toString());
    const now = Math.floor(Date.now() / 1000);
    const claims = { iss, iat: now, exp: now + 120, aud: "appstoreconnect-v1", scope: [`GET ${path}${search && `?${search}`}`] };
    const unsigned = `${written({ alg: "ES256", kid, typ: "JWT" })}.${written(claims)}`;
    const signature = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, text.encode(unsigned)));
    const answer = await fetch(`${API}${path}${search && `?${new URLSearchParams(query)}`}`, {
      headers: { Authorization: `Bearer ${unsigned}.${base64url(signature)}` },
      redirect: "manual",
      signal: AbortSignal.timeout(15_000),
    });
    if (answer.status === 401 || answer.status === 403) throw new Refused();
    if (!answer.ok) throw new Error();
    return answer.json();
  };
}

const plain = (value, most = 4000) => (typeof value === "string" ? value.slice(0, most) : null);

/** Only these. An address that Apple would send all the same ends here, and with few testers the model too. */
const feedback = (kind, isFew) => ({ attributes: { createdDate, comment, deviceModel, osVersion } }) =>
  ({ kind, when: plain(createdDate, 40), words: plain(comment), device: (isFew ? kindOf : nameOf)(deviceModel), system: plain(osVersion, 30) });

export async function about(env) {
  if (!env.APPLE_KEY_ID || !env.APPLE_ISSUER || !env.APPLE_KEY) return tell({ connected: false });
  try {
    const ask = await asker(env);
    const app = (await ask("/v1/apps", { "filter[bundleId]": BUNDLE, "fields[apps]": "bundleId" })).data[0]?.id;
    if (!app) return tell({ connected: true, problem: "missing" });
    const fields = "createdDate,comment,deviceModel,osVersion";
    const [builds, testers, versions, screenshots, crashes] = await Promise.all([
      ask("/v1/builds", {
        "filter[app]": app, sort: "-uploadedDate", limit: 1, include: "preReleaseVersion,buildBetaDetail",
        "fields[builds]": "version,uploadedDate,expirationDate,expired,processingState,preReleaseVersion,buildBetaDetail",
        "fields[preReleaseVersions]": "version", "fields[buildBetaDetails]": "internalBuildState,externalBuildState",
      }),
      // How many, in `meta`. Of the one that comes along only how they were invited, which isn't passed on.
      ask("/v1/betaTesters", { "filter[apps]": app, limit: 1, "fields[betaTesters]": "inviteType" }),
      ask(`/v1/apps/${app}/appStoreVersions`, { limit: 1, "fields[appStoreVersions]": "versionString,appVersionState" }),
      ask(`/v1/apps/${app}/betaFeedbackScreenshotSubmissions`, { limit: 20, sort: "-createdDate", "fields[betaFeedbackScreenshotSubmissions]": fields }),
      ask(`/v1/apps/${app}/betaFeedbackCrashSubmissions`, { limit: 20, sort: "-createdDate", "fields[betaFeedbackCrashSubmissions]": fields }),
    ]);
    const total = testers.meta?.paging?.total;
    const count = Number.isInteger(total) ? total : null;
    const isFew = !(count >= FEW);
    const newest = builds.data[0];
    const usage = newest ? (await ask(`/v1/builds/${newest.id}/metrics/betaBuildUsages`)).data?.[0]?.dataPoints : [];
    const sum = (what) => (usage ?? []).reduce((all, { values }) => all + (values?.[what] ?? 0), 0);
    const included = (type) => builds.included?.find((one) => one.type === type)?.attributes ?? {};
    const { version, uploadedDate, expirationDate, expired, processingState } = newest?.attributes ?? {};
    return tell({
      connected: true,
      build: newest ? {
        version: plain(included("preReleaseVersions").version, 30), number: plain(version, 30), uploaded: plain(uploadedDate, 40), expires: plain(expirationDate, 40),
        expired: expired === true, processing: plain(processingState, 40),
        inside: plain(included("buildBetaDetails").internalBuildState, 60), outside: plain(included("buildBetaDetails").externalBuildState, 60),
        // Null when they are held back. Crashes are there to be fixed, so they always come. How often somebody opened the app is nobody's business.
        installs: isFew ? null : sum("installCount"), crashes: sum("crashCount"),
      } : null,
      testers: count,
      store: versions.data[0] ? { version: plain(versions.data[0].attributes.versionString, 30), state: plain(versions.data[0].attributes.appVersionState, 60) } : null,
      feedback: [...screenshots.data.map(feedback("feedback", isFew)), ...crashes.data.map(feedback("crash", isFew))].sort((a, b) => String(b.when).localeCompare(String(a.when))),
    });
  } catch (error) {
    return tell({ connected: true, problem: error instanceof Refused ? "refused" : "silent" });
  }
}
