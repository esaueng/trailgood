// Pieces of base maps: through the Worker and its helper as they are deployed, and the helper alone.
import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { digits } from "../files.js";
import { lengthOf, PIECE, read } from "../maps/piece.js";
import { HELPER, newKey, ORIGIN, SECRETS, start, token } from "../try/world.js";

const key = newKey("one");
const asked = [];
const said = [];
let site;
let data;
let helper;
before(async () => {
  site = await start({
    said,
    outside: (request) => {
      if (request.url.startsWith(`https://${SECRETS.ACCESS_TEAM}/`)) return Response.json({ keys: [key.jwk] });
      asked.push(request.url);
      return new Response("", { status: 404 });
    },
  });
  data = await site.getR2Bucket("DATA", HELPER);
  helper = (await site.getBindings()).MAPS;
});
after(() => site.dispose());

const nameOf = (bytes) => `basemap-test-${bytes.toString(16).padStart(16, "0")}.pmtiles`;
async function mapOf(bytes) {
  const file = Buffer.alloc(bytes);
  for (let index = 0; index + 4 <= bytes; index += 4) file.writeUInt32LE((index * 2_654_435_761) >>> 0, index);
  await data.put(`app-files/${nameOf(bytes)}`, file);
  return file;
}
const post = (body) =>
  site.dispatchFetch(`${ORIGIN}/api/files/piece`, {
    method: "POST",
    body,
    headers: { "Cf-Access-Jwt-Assertion": token(key), "Sec-Fetch-Site": "same-origin", Origin: ORIGIN, "Content-Type": "application/json" },
  });

/** Maps that don't end with a whole piece, also where a number gets one digit more. */
const SIZES = [20 * PIECE + 12_345, 9_999_999, 10_000_000, 10_000_001, PIECE + 1];

test("every answer with a piece is the same but for what is in it, and none is asked for over the internet", async () => {
  const answers = new Set();
  for (const bytes of SIZES) {
    const file = await mapOf(bytes);
    const last = bytes - PIECE;
    const begins = Array.from({ length: Math.ceil(bytes / PIECE) }, (_, number) => Math.min(number * PIECE, last));
    // Also those that end or begin right where there is one digit more.
    begins.push(...[999_999, 1_000_000, 9_999_999 - PIECE, 10_000_000 - PIECE, 9_999_999, 10_000_000].filter((from) => from <= last));
    for (const from of begins) {
      const question = JSON.stringify({ name: nameOf(bytes), from: digits(from), bytes });
      const answer = await post(question);
      const body = Buffer.from(await answer.arrayBuffer());
      assert.ok(body.equals(file.subarray(from, from + PIECE)), `${from} of ${bytes}`);
      answers.add(JSON.stringify([answer.status, body.length, question.length - String(bytes).length, [...answer.headers].filter(([name]) => name !== "date").sort()]));
    }
  }
  assert.equal(answers.size, 1, [...answers].join("\n"));
  assert.deepEqual([asked, said], [[], []]);
});

test("the helper gives pieces of base maps and nothing else", async () => {
  const bytes = 2 * PIECE + 5;
  const [name, from] = [nameOf(bytes), 0];
  await mapOf(bytes);
  const secret = "app-files/index-1.json";
  await data.put(secret, Buffer.alloc(bytes));
  assert.equal((await helper.piece({ name, from, bytes })).length, PIECE);
  assert.equal((await helper.piece({ name, from: bytes - PIECE, bytes })).length, PIECE);
  const wrong = [
    undefined, null, {}, name, { name: "index-1.json", from, bytes }, { name: `../${secret}`, from, bytes }, { name: `${name}/../index-1.json`, from, bytes }, { name: [name], from, bytes },
    { name: name.replace("basemap", "trails"), from, bytes },
    // Not there, of another size, or not of the one size that a piece has.
    { name: nameOf(1), from, bytes }, { name, from, bytes: bytes + 1 }, { name, from, bytes: bytes - 1 }, { name, from, bytes: 5 },
    { name, from: bytes - PIECE + 1, bytes }, { name, from: -1, bytes }, { name, from: 0.5, bytes }, { name, from: "0", bytes }, { name, bytes }, { name, from }, { name, from: NaN, bytes },
  ];
  // Without the piece in the error, as printing one takes minutes.
  for (const one of wrong) assert.ok((await helper.piece(one)) === null, JSON.stringify(one));
  // No more can be asked for than that.
  for (const method of ["get", "put", "delete", "list", "read", "env"]) await assert.rejects(async () => await helper[method]("x"), undefined, method);
  const answer = await helper.fetch(`https://helper.example/${secret}`);
  assert.deepEqual([answer.status, await answer.text()], [404, ""]);
  assert.deepEqual(said, []);
});

test("the helper only ever reads one range of one base map from the storage", async () => {
  const calls = [];
  const bucket = new Proxy({}, {
    get: (_, method) => (...given) => {
      calls.push([method, ...given]);
      if (method !== "get") throw new Error(method);
      return { size: 3 * PIECE, arrayBuffer: () => new ArrayBuffer(given[1].range.length) };
    },
  });
  const one = { name: nameOf(1), from: PIECE, bytes: 3 * PIECE };
  assert.equal((await read(bucket, one)).length, PIECE);
  assert.deepEqual(calls, [["get", `app-files/${one.name}`, { range: { offset: PIECE, length: PIECE } }]]);
  for (const wrong of [{ ...one, name: "index-1.json" }, { ...one, from: 2 * PIECE + 1 }, null]) assert.ok((await read(bucket, wrong)) === null);
  assert.equal(calls.length, 1);
  // A part that came too short, and a storage that fails.
  assert.equal(await read({ get: () => ({ size: 3 * PIECE, arrayBuffer: () => new ArrayBuffer(5) }) }, one), null);
  assert.equal(await read({ get: () => Promise.reject(new Error("offset 1048576")) }, one), null);
  // Only a map smaller than a piece is shorter, and comes whole.
  assert.equal(lengthOf({ ...one, from: 0, bytes: 5000 }), 5000);
});
