// What may never change by accident: the settings of the Worker, and what is in the repository.
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { unstable_readConfig as read } from "wrangler";

const here = (path) => fileURLToPath(new URL(path, import.meta.url));
const text = (path) => readFileSync(here(path), "utf8");

test("one address, no logs, and every file goes through the lock", () => {
  const config = read({ config: here("../wrangler.jsonc") });
  assert.equal(config.workers_dev, false);
  assert.equal(config.preview_urls, false);
  assert.deepEqual(config.routes, [{ pattern: "admin.trailgood.app", custom_domain: true }]);
  assert.equal(config.assets.run_worker_first, true);
  assert.deepEqual(config.observability, { enabled: false, logs: { enabled: false, invocation_logs: false }, traces: { enabled: false } });
  assert.equal(config.logpush, false);
  assert.deepEqual(config.r2_buckets.map(({ binding, bucket_name: name }) => [binding, name]), [["HIKES", "trailgood-shared-hikes"], ["OWN", "trailgood-admin"]]);
  assert.deepEqual(config.vars, {});
  assert.equal(config.account_id, undefined);
  assert.deepEqual(config.triggers?.crons ?? [], []);
});

const ours = (folder) => readdirSync(here(folder), { withFileTypes: true }).flatMap((one) =>
  one.isDirectory() ? (["node_modules", "build", ".wrangler"].includes(one.name) ? [] : ours(`${folder}${one.name}/`)) : /\.(js|jsonc|html|css)$/.test(one.name) ? [`${folder}${one.name}`] : []);

test("the Worker writes nothing down, deletes no line, and has no way around the lock", () => {
  const worker = ["worker", "lock", "answers", "lines", "drawings", "dates", "files", "servers", "app"].map((name) => [name, text(`../${name}.js`)]);
  for (const [name, code] of worker) {
    assert.doesNotMatch(code, /console\.|waitUntil|caches\.|process\.env/, name);
    assert.doesNotMatch(code, /localhost|127\.0\.0\.1|DEV|BYPASS|NODE_ENV/, name);
  }
  assert.doesNotMatch(text("../lines.js"), /\.delete\(/);
  assert.match(text("../worker.js"), /if \(!\(await isOwner\(request, env\)\)\) return say\(403\);\n {4}try/);
});

test("the pages keep nothing in the browser and take nothing as HTML", () => {
  for (const file of [...ours("../pages/"), ...ours("../../share/review/page/").filter((name) => !name.endsWith("/page.js"))]) {
    assert.doesNotMatch(text(file), /innerHTML|outerHTML|insertAdjacentHTML|document\.write|localStorage|sessionStorage|indexedDB|document\.cookie|serviceWorker/, file);
  }
});
