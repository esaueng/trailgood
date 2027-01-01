// Who may come in: one person, whom Cloudflare Access has let in, and only if its token proves it. Access stands before this
// address already. This checks again, as a wrong setting there would open everything.
//
// What is needed are secrets of the Worker: ACCESS_TEAM (`something.cloudflareaccess.com`), ACCESS_AUDIENCE and OWNER_EMAIL.
// When one is missing, nobody gets in. Nothing says why, and there is nothing that turns this off.

const TEAM = /^[a-z0-9-]{1,63}\.cloudflareaccess\.com$/;
const AUDIENCE = /^[0-9a-f]{64}$/;
/** s. So long keys are good without asking again, and so long when Cloudflare doesn't answer. */
const [FRESH, STALE] = [3600, 86_400];
/** s, between two times of asking, so that wrong tokens can't make us ask all the time. Less while there are no keys at all. */
const [PAUSE, FIRST] = [60, 5];
/** A page comes with a dozen files at once. Each of these requests asks by itself, as one can't wait for the answer of another one. */
const AT_ONCE = 20;
/** s. The clock of Access can be a little ahead. */
const AHEAD = 10;
const LONGEST = 16_384;

const text = new TextEncoder();
const bytes = (part) => Uint8Array.from(atob(part.replaceAll("-", "+").replaceAll("_", "/")), (letter) => letter.charCodeAt(0));
const read = (part) => JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes(part)));

/** The keys of the team by their `kid`. Kept as long as this Worker runs. */
const none = (team) => ({ team, keys: new Map(), read: -Infinity, asked: -Infinity, asking: 0 });
let known = none("");

async function keyOf(team, kid, now) {
  if (known.team !== team) known = none(team);
  const isDue = !known.keys.has(kid) || now - known.read > FRESH;
  if (isDue && known.asking < AT_ONCE && now - known.asked >= (known.keys.size ? PAUSE : FIRST)) {
    known.asking += 1;
    await ask(team, now).catch(() => {});
    known.asking -= 1;
    known.asked = now;
  }
  return now - known.read <= STALE ? known.keys.get(kid) : undefined;
}

async function ask(team, now) {
  // The address comes from our own secret, never from the token.
  const answer = await fetch(`https://${team}/cdn-cgi/access/certs`, { redirect: "manual", signal: AbortSignal.timeout(5000) });
  if (answer.status !== 200) return;
  const keys = new Map();
  for (const { kid, kty, alg, n, e } of (await answer.json()).keys) {
    if (typeof kid !== "string" || kty !== "RSA" || (alg ?? "RS256") !== "RS256") continue;
    keys.set(kid, await crypto.subtle.importKey("jwk", { kty, n, e, alg: "RS256" }, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]));
  }
  if (keys.size) [known.keys, known.read] = [keys, now];
}

/** Whether the request is from the owner. Never throws. */
export async function isOwner(request, { ACCESS_TEAM: team, ACCESS_AUDIENCE: audience, OWNER_EMAIL: owner }, now = Date.now() / 1000) {
  try {
    if (!TEAM.test(team) || !AUDIENCE.test(audience) || typeof owner !== "string" || !owner.includes("@")) return false;
    const token = request.headers.get("Cf-Access-Jwt-Assertion");
    if (!token || token.length > LONGEST) return false;
    const [head, body, signature, ...more] = token.split(".");
    if (!signature || more.length) return false;
    const { alg, kid, crit } = read(head);
    // Only this one, whatever the token would like.
    if (alg !== "RS256" || typeof kid !== "string" || crit !== undefined) return false;
    const key = await keyOf(team, kid, now);
    if (!key || !(await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, bytes(signature), text.encode(`${head}.${body}`)))) return false;
    const { iss, aud, exp, nbf, iat, email } = read(body);
    // The token of a person who signed in has both `nbf` and `iat`: developers.cloudflare.com/cloudflare-one/access-controls/applications/
    // http-apps/authorization-cookie/application-token/, "Identity-based authentication". That of a service has no `nbf` there.
    return (
      iss === `https://${team}` &&
      (Array.isArray(aud) ? aud : [aud]).includes(audience) &&
      Number.isFinite(exp) && exp > now &&
      [nbf, iat].every((from) => Number.isFinite(from) && from <= now + AHEAD) &&
      typeof email === "string" && email.toLowerCase() === owner.toLowerCase()
    );
  } catch {
    return false;
  }
}
