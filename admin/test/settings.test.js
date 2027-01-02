// What may never change by accident: the settings of the Worker, and what is in the repository.
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { unstable_readConfig as read } from "wrangler";
import { PHOTO_BUCKETS } from "../try/world.js";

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
  // Nothing that could write to the public files: pieces of maps come from the helper.
  assert.deepEqual(config.services, [{ binding: "MAPS", service: "trailgood-maps" }]);
  assert.deepEqual(config.vars, {});
  assert.equal(config.account_id, undefined);
  assert.deepEqual(config.triggers?.crons ?? [], []);
});

test("the storages for photos are only comments, which are right once somebody takes the slashes away", () => {
  const written = text("../wrangler.jsonc");
  const without = (lines) => JSON.parse(lines.replace(/^\s*\/\/.*$/gm, "")).r2_buckets.map(({ binding, bucket_name: name }) => [binding, name]);
  const now = [["HIKES", "trailgood-shared-hikes"], ["OWN", "trailgood-admin"]];
  assert.deepEqual(without(written), now);
  assert.deepEqual(without(written.replace(/^( *)\/\/ (, \{ "binding")/gm, "$1$2")), [...now, ...Object.entries(PHOTO_BUCKETS)]);
});

test("the helper has no address and no logs, is bound to nothing but the public files, and only reads them", () => {
  const config = read({ config: here("../maps/wrangler.jsonc") });
  assert.equal(config.name, "trailgood-maps");
  assert.equal(config.workers_dev, false);
  assert.equal(config.preview_urls, false);
  assert.deepEqual([config.route, config.routes ?? []], [undefined, []]);
  assert.deepEqual(config.observability, { enabled: false, logs: { enabled: false, invocation_logs: false }, traces: { enabled: false } });
  assert.equal(config.logpush, false);
  // Whatever is written there, so that nothing is added unseen.
  const written = JSON.parse(text("../maps/wrangler.jsonc").replace(/^\s*\/\/.*$/gm, ""));
  assert.deepEqual(Object.keys(written).sort(), ["$schema", "compatibility_date", "logpush", "main", "name", "observability", "preview_urls", "r2_buckets", "workers_dev"]);
  assert.deepEqual(written.r2_buckets, [{ binding: "DATA", bucket_name: "trailgood-data" }]);
  // Wrangler leaves a folder of its own there.
  assert.deepEqual(readdirSync(here("../maps/")).filter((name) => name !== ".wrangler").sort(), ["piece.js", "worker.js", "wrangler.jsonc"]);
  const code = text("../maps/worker.js") + text("../maps/piece.js");
  assert.doesNotMatch(code, /\.(put|delete|list|head|createMultipartUpload|resumeMultipartUpload)\b|fetch\((?!\) \{)|console\.|waitUntil|caches\./);
  assert.equal(code.match(/env\./g).length, 1);
  assert.equal(code.match(/bucket\./g).length, 1);
});

const ours = (folder) => readdirSync(here(folder), { withFileTypes: true }).flatMap((one) =>
  one.isDirectory() ? (["node_modules", "build", ".wrangler"].includes(one.name) ? [] : ours(`${folder}${one.name}/`)) : /\.(js|jsonc|html|css)$/.test(one.name) ? [`${folder}${one.name}`] : []);

test("the Worker writes nothing down, deletes no line, and has no way around the lock", () => {
  const worker = ["worker", "lock", "answers", "lines", "photos", "held", "drawings", "dates", "files", "servers", "app"].map((name) => [name, text(`../${name}.js`)]);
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

test("a picture gets no address in the browser, and isn't written to a file", () => {
  for (const file of ["photos", "picture", "photo-rules", "photo-words", "alert", "alert-words"]) assert.doesNotMatch(text(`../pages/${file}.js`), /createObjectURL|toDataURL|toBlob|FileReader|download|console\.|\.src\b/, file);
});

test("the site is always dark, whatever the device is set to", () => {
  for (const name of readdirSync(here("../pages")).filter((one) => /\.(js|css|html)$/.test(one))) assert.doesNotMatch(text(`../pages/${name}`), /prefers-color-scheme|style-light/, name);
  assert.match(text("../pages/page.html"), /name="color-scheme" content="dark"/);
});
