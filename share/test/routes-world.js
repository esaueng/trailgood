// The service with publishing switched on, in Cloudflare's own runtime on this computer, and a made-up Apple. Nothing reaches the internet.
import { createHash, generateKeyPairSync, randomBytes, sign, verify } from "node:crypto";
import { fileURLToPath } from "node:url";
import { convertV4MiniflareOptions, Miniflare, Response } from "miniflare";
import { encode } from "../routes/route.js";
import { MODULES } from "./service-files.js";

const folder = fileURLToPath(new URL("..", import.meta.url));
const hash = (text) => createHash("sha256").update(text).digest("hex");
const part = (what) => Buffer.from(JSON.stringify(what)).toString("base64url");
const rsa = () => generateKeyPairSync("rsa", { modulusLength: 2048 });

/** Signs tokens like Apple, trades codes, and ends sign-ins. `said` has what it was asked. */
export class Apple {
  key = rsa();
  team = generateKeyPairSync("ec", { namedCurve: "P-256" });
  said = [];
  isDown = false;
  #codes = new Map();
  ended = [];

  token(person, nonce, { claims = {}, head = {}, key = this.key.privateKey } = {}) {
    const now = Math.floor(Date.now() / 1000);
    const body = `${part({ kid: "one", alg: "RS256", ...head })}.${part({
      iss: "https://appleid.apple.com", aud: "app.trailgood", sub: person, iat: now, exp: now + 86_400, nonce: hash(nonce), nonce_supported: true, ...claims,
    })}`;
    return `${body}.${sign("sha256", Buffer.from(body), key).toString("base64url")}`;
  }
  code(person) {
    const code = `c${randomBytes(20).toString("hex")}.0.x`;
    this.#codes.set(code, person);
    return code;
  }
  /** Whatever the Worker asks of the internet comes here. */
  answer = async (request) => {
    const url = new URL(request.url);
    if (url.origin !== "https://appleid.apple.com") throw new Error(`Nobody may ask ${url.origin}`);
    this.said.push(url.pathname);
    if (this.isDown) return new Response("", { status: 500 });
    if (url.pathname === "/auth/keys") return Response.json({ keys: [{ ...this.key.publicKey.export({ format: "jwk" }), kid: "one", alg: "RS256", use: "sig" }] });
    const asked = new URLSearchParams(await request.text());
    const [head, claims, signature] = asked.get("client_secret").split(".");
    const isOurs = verify("sha256", Buffer.from(`${head}.${claims}`), { key: this.team.publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(signature, "base64url"));
    const { iss, sub, aud, exp } = JSON.parse(Buffer.from(claims, "base64url"));
    if (!isOurs || iss !== "TEAM123456" || sub !== "app.trailgood" || aud !== "https://appleid.apple.com" || exp < Date.now() / 1000 || asked.get("client_id") !== sub) {
      return Response.json({ error: "invalid_client" }, { status: 400 });
    }
    if (url.pathname === "/auth/token") {
      const person = this.#codes.get(asked.get("code"));
      this.#codes.delete(asked.get("code"));
      if (!person || asked.get("grant_type") !== "authorization_code") return Response.json({ error: "invalid_grant" }, { status: 400 });
      return Response.json({ access_token: "a", refresh_token: `refresh ${person}`, id_token: "i" });
    }
    if (url.pathname !== "/auth/revoke" || asked.get("token_type_hint") !== "refresh_token") return new Response("", { status: 400 });
    this.ended.push(asked.get("token").replace("refresh ", ""));
    return new Response("");
  };
}

export async function world({ isOn = "on" } = {}) {
  const apple = new Apple();
  const logged = [];
  const service = new Miniflare(convertV4MiniflareOptions({
    modulesRoot: folder,
    modules: MODULES.map((file) => ({ type: "ESModule", path: `${folder}${file}` })),
    compatibilityDate: "2026-12-01",
    r2Buckets: ["HIKES", "ROUTES"],
    ratelimits: { LIMIT: { namespace_id: "4101", simple: { limit: 20, period: 60 } } },
    bindings: {
      PUBLISHING: isOn, ACCOUNT_KEY: `${"5".repeat(64)}\n`, APPLE_TEAM: "TEAM123456\n", APPLE_KEY_ID: "KEY1234567\n",
      APPLE_KEY: apple.team.privateKey.export({ format: "pem", type: "pkcs8" }),
    },
    outboundService: apple.answer,
    stripCfConnectingIp: false,
    handleStructuredLogs: ({ message }) => logged.push(message),
  }));
  const storage = await service.getR2Bucket("ROUTES");
  let guests = 0;
  /** Each from another address, unless a test says from where. */
  const ask = async (method, path, body, { session, headers = {}, from = `2001:db8:${(guests += 1).toString(16)}::1` } = {}) => {
    const answer = await service.dispatchFetch(`https://share.trailgood.app/v1/${path}`, {
      method,
      body: body === undefined || typeof body === "string" ? body : JSON.stringify({ format: 1, ...body }),
      headers: { ...(body !== undefined && { "Content-Type": "application/json" }), ...(session && { Authorization: `Bearer ${session}` }), "CF-Connecting-IP": from, ...headers },
    });
    const text = await answer.text();
    return { status: answer.status, headers: answer.headers, text, body: text ? JSON.parse(text) : null, error: text ? JSON.parse(text).error : undefined };
  };
  const proof = (person, more) => {
    const nonce = randomBytes(32).toString("hex");
    return { token: apple.token(person, nonce, more), nonce };
  };
  const signIn = async (person) => (await ask("POST", "account/sign-in", proof(person))).body.session;
  const files = async () => (await storage.list()).objects.map(({ key }) => key).sort();
  return {
    apple, service, storage, ask, proof, signIn, files, logged,
    publish: (route, session) => ask("POST", "routes", route, { session }),
    takeBack: (id, session) => ask("POST", "routes/take-back", { id }, { session }),
    standing: async (session) => (await ask("GET", "account", undefined, { session })).body,
    /** The list as it is once the old one is old enough. */
    list: async () => {
      await storage.delete("v1/list.json");
      return (await ask("GET", "routes")).body.routes;
    },
    everything: async () => (await Promise.all((await files()).map(async (key) => `${key} ${await (await storage.get(key))?.text()}`))).join("\n"),
    close: () => service.dispose(),
  };
}

/** An invented walk of about 2 km somewhere in the woods, another one for each number. */
export function invented(number = 0, more = {}) {
  const places = Array.from({ length: 21 }, (_, step) => [Number((44.5 + number / 1000 + step * 0.0009).toFixed(5)), Number((-84.7 + (step % 2) * 0.0002).toFixed(5))]);
  return { id: randomBytes(16).toString("hex"), name: `Evening walk ${number}`, length: 2050, line: encode(places), ...more };
}
