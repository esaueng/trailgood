// Where sent lines wait: Cloudflare's storage. There is no way to delete a line here, on purpose.
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { LIMITS } from "../hike.js";
import { Plain } from "../plain.js";

export { fetchLines, finishAll, InMemory, waiting } from "./lines.js";

const BUCKET = "trailgood-shared-hikes";

/** Cloudflare's REST API. The token goes into the header of these requests, and nowhere else. */
export class Api {
  #token;
  #account;
  #api;
  #bucket;
  #known;

  /**
   * @param {object} setup
   * @param {() => Promise<string>} setup.token Asked for once, and again when Cloudflare doesn't take it any more.
   * @param {string} [setup.account] Else the one that has the bucket.
   * @param {string} [setup.api] For tests.
   * @param {string} setup.bucket
   */
  constructor({ token, account, api = "https://api.cloudflare.com/client/v4", bucket }) {
    if (account && !/^[0-9a-f]{32}$/.test(account)) throw new Plain("CLOUDFLARE_ACCOUNT_ID isn't the ID of an account.");
    this.#token = token;
    this.#account = account;
    this.#api = api;
    this.#bucket = bucket;
  }

  /** The answer, or null for a 404. Never says which address it asked: the name of a line is in it. */
  async ask(path, { body, method = body === undefined ? "GET" : "PUT", accept = [] } = {}) {
    for (let turn = 0; ; turn += 1) {
      this.#known ??= await this.#token();
      let answer;
      try {
        answer = await fetch(this.#api + path, {
          method,
          // As bytes, or else a type would be stored with it.
          body: body === undefined ? undefined : new TextEncoder().encode(body),
          headers: { Authorization: `Bearer ${this.#known}` },
          redirect: "error",
          cache: "no-store",
          signal: AbortSignal.timeout(30_000),
        });
      } catch {
        throw new Plain("No answer from Cloudflare.");
      }
      if (answer.ok || accept.includes(answer.status)) return answer;
      await answer.body?.cancel();
      if (answer.status === 404) return null;
      if (answer.status === 401 && turn === 0) {
        this.#known = undefined;
        continue;
      }
      if (answer.status === 429 && turn < 2) {
        await new Promise((go) => setTimeout(go, Math.min(Number(answer.headers.get("Retry-After")) || 5, 60) * 1000));
        continue;
      }
      if (answer.status === 401 || answer.status === 403) {
        throw new Plain("Cloudflare doesn't let this sign-in at the storage.");
      }
      throw new Plain(`Cloudflare answered with an error (${answer.status}).`);
    }
  }

  async json(path, accept) {
    const answer = await this.ask(path, { accept });
    if (answer === null) return null;
    let said;
    try {
      said = await answer.json();
    } catch {
      throw new Plain("Cloudflare's answer can't be read.");
    }
    return said;
  }

  async objects() {
    this.#account ??= await this.#find();
    return `/accounts/${this.#account}/r2/buckets/${this.#bucket}/objects`;
  }

  async #find() {
    const accounts = (await this.json("/accounts?per_page=50"))?.result ?? [];
    const having = [];
    for (const { id } of accounts) {
      // An account without R2 answers with 403.
      const bucket = await this.json(`/accounts/${id}/r2/buckets/${this.#bucket}`, [403]);
      if (bucket?.success && bucket.result) having.push(id);
    }
    if (having.length === 1) return having[0];
    throw new Plain(`${having.length ? "More than one account" : "No account"} of this sign-in has the storage. Set CLOUDFLARE_ACCOUNT_ID.`);
  }
}

/** The storage of the lines, or another one with its `folder`: the drawings of the admin site. */
export class Cloudflare extends Api {
  #folder;

  constructor({ bucket = BUCKET, folder = "v1/", ...setup }) {
    super({ ...setup, bucket });
    this.#folder = folder;
  }

  /** Everything in the folder, a page at a time. The last page can come without `result_info`. */
  async list() {
    const objects = await this.objects();
    const all = [];
    const seen = new Set();
    for (let cursor = ""; ; ) {
      const query = new URLSearchParams({ prefix: this.#folder, per_page: "1000", ...(cursor && { cursor }) });
      const page = await this.json(`${objects}?${query}`);
      if (!page?.success || !Array.isArray(page.result)) throw new Plain("Cloudflare's list can't be read.");
      all.push(...page.result.map(({ key, size }) => ({ key, size })));
      cursor = page.result_info?.cursor;
      if (!cursor || page.result_info.is_truncated === false) return all;
      if (seen.has(cursor)) throw new Plain("Cloudflare's list doesn't end.");
      seen.add(cursor);
    }
  }

  async get(name) {
    const answer = await this.ask(`${await this.objects()}/${this.#folder}${name}.json`);
    if (answer === null) return null;
    if (Number(answer.headers.get("Content-Length")) > LIMITS.body) {
      await answer.body?.cancel();
      return "";
    }
    try {
      return await answer.text();
    } catch {
      throw new Plain("No answer from Cloudflare.");
    }
  }

  async put(name, text) {
    if ((await this.ask(`${await this.objects()}/${this.#folder}${name}.json`, { body: text })) === null) {
      throw new Plain("Cloudflare doesn't have the storage any more.");
    }
  }
}

/** From CLOUDFLARE_API_TOKEN, or the sign-in that wrangler has on this computer and renews by itself. */
export async function signIn(folder = new URL("..", import.meta.url)) {
  if (process.env.CLOUDFLARE_API_TOKEN) return process.env.CLOUDFLARE_API_TOKEN;
  const wrangler = fileURLToPath(new URL("node_modules/wrangler/bin/wrangler.js", folder));
  const child = spawn(process.execPath, [wrangler, "auth", "token", "--json"], {
    cwd: fileURLToPath(folder),
    // It writes whatever it says into a file, unless it is told not to. That would be the token.
    env: { ...process.env, WRANGLER_WRITE_LOGS: "false", WRANGLER_LOG: "log", WRANGLER_SEND_METRICS: "false" },
    stdio: ["ignore", "pipe", "ignore"],
  });
  let said = "";
  child.stdout.setEncoding("utf8").on("data", (text) => (said += text));
  await new Promise((end) => child.once("close", end).once("error", end));
  return tokenIn(said);
}

/** What `wrangler auth token --json` says: { type, token }. */
export function tokenIn(said) {
  try {
    const { token } = JSON.parse(said.slice(said.indexOf("{")));
    if (typeof token === "string" && /^[\x21-\x7e]+$/.test(token)) return token;
  } catch {
    // Its text could have the token.
  }
  throw new Plain("Not signed in at Cloudflare. Run: pnpm install --ignore-scripts && pnpm exec wrangler login");
}
