// The service with photos switched on, as wrangler.jsonc says, in Cloudflare's own runtime on this computer. A made-up Apple, and a stand-in for the Worker
// that checks photos: it is called just like the real one, and a function of the test says what it answers. Nothing reaches the internet.
import { fileURLToPath } from "node:url";
import { convertV4MiniflareOptions, Miniflare, Response } from "miniflare";
import { drawing, fields, shaOf } from "./photos-storage.js";
import { Apple } from "./routes-world.js";
import { MODULES } from "./service-files.js";
import { setupOf, withPhotos } from "./setup.js";

const folder = fileURLToPath(new URL("..", import.meta.url));
const STAND_IN = `import { WorkerEntrypoint } from "cloudflare:workers";
export default class extends WorkerEntrypoint {
  async check(photo, again) {
    const said = await (await fetch("https://check.invalid/", { method: "POST", body: photo, headers: { again: JSON.stringify(again ?? null) } })).json();
    return { ...said, ...(said.photo && { photo: Uint8Array.fromBase64(said.photo) }) };
  }
}`;

export async function photosWorld({ word = "on", says } = {}) {
  const setup = setupOf(withPhotos(word));
  const apple = new Apple();
  const logged = [];
  const asked = [];
  const common = { compatibilityDate: setup.compatibility_date, handleStructuredLogs: ({ message }) => logged.push(message) };
  const service = new Miniflare(convertV4MiniflareOptions({
    handleStructuredLogs: common.handleStructuredLogs,
    workers: [{
      ...common,
      name: setup.name,
      modulesRoot: folder,
      modules: MODULES.map((file) => ({ type: "ESModule", path: `${folder}${file}` })),
      r2Buckets: Object.fromEntries(setup.r2_buckets.map(({ binding, bucket_name }) => [binding, bucket_name])),
      ratelimits: Object.fromEntries(setup.ratelimits.map(({ name, ...rest }) => [name, rest])),
      serviceBindings: Object.fromEntries(setup.services.map(({ binding, service }) => [binding, service])),
      bindings: {
        ...setup.vars, ACCOUNT_KEY: "5".repeat(64), APPLE_TEAM: "TEAM123456", APPLE_KEY_ID: "KEY1234567",
        APPLE_KEY: apple.team.privateKey.export({ format: "pem", type: "pkcs8" }),
      },
      outboundService: apple.answer,
      stripCfConnectingIp: false,
    }, {
      ...common,
      name: setup.services[0].service,
      modules: [{ type: "ESModule", path: "stand-in.js", contents: STAND_IN }],
      outboundService: async (request) => {
        const picture = new Uint8Array(await request.arrayBuffer());
        asked.push({ sha256: shaOf(picture), again: JSON.parse(request.headers.get("again")) });
        const { photo, ...said } = it.says(picture);
        return Response.json({ ...said, ...(photo && { photo: Buffer.from(photo).toString("base64") }) });
      },
    }],
  }));
  const [photos, routes, held] = await Promise.all(["PHOTOS_STORE", "ROUTES", "HELD"].map((name) => service.getR2Bucket(name, setup.name)));
  const worker = await service.getWorker(setup.name);
  let guests = 0;
  /** Each from another address, unless a test says from where. */
  const ask = async (method, path, body, { session, headers = {}, from = `2001:db8:${(guests += 1).toString(16)}::1` } = {}) => {
    const answer = await service.dispatchFetch(`https://share.trailgood.app/v1/${path}`, {
      method,
      body: body === undefined || typeof body === "string" ? body : JSON.stringify({ format: 1, ...body }),
      headers: { ...(body !== undefined && { "Content-Type": "application/json" }), ...(session && { Authorization: `Bearer ${session}` }), "CF-Connecting-IP": from, ...headers },
    });
    const bytes = new Uint8Array(await answer.arrayBuffer());
    const said = answer.headers.get("Content-Type") === "application/json" ? JSON.parse(Buffer.from(bytes)) : null;
    return { status: answer.status, headers: answer.headers, bytes, body: said, error: said?.error };
  };
  const proof = (person = "somebody") => {
    const nonce = Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("hex");
    return { token: apple.token(person, nonce), nonce };
  };
  const it = {
    service, stores: { photos, routes, held }, asked, logged, ask, proof, says: says ?? (() => ({ outcome: "person", reasons: ["trail"], photo: drawing() })), setup,
    signIn: async (person) => (await ask("POST", "account/sign-in", proof(person))).body.session,
    photo: ({ bytes = drawing(), ...more } = {}) => ({ ...fields(more), picture: Buffer.from(bytes).toString("base64") }),
    send: (photo, session) => ask("POST", "photos", photo, { session }),
    takeBack: (id, session) => ask("POST", "photos/take-back", { id }, { session }),
    report: (id, reason) => ask("POST", "photos/report", { id, reason }),
    standing: async (session) => (await ask("GET", "account", undefined, { session })).body,
    /** As Cloudflare does every five minutes. */
    turn: () => worker.scheduled({ cron: setup.triggers.crons[0] }),
    files: async (storage = photos) => (await storage.list()).objects.map(({ key }) => key).sort(),
    close: () => service.dispose(),
  };
  return it;
}
